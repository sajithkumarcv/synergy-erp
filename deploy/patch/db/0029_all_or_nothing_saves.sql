/* 0029_all_or_nothing_saves.sql
   A save that fails half way leaves nothing behind (subcontract order, material out, BOM copy, BOM from budget).
   Companies: India, UAE.  Source: 2026-12-01l_all_or_nothing_saves.sql.
   Self-recording: the ledger row is written only if every batch ran without error and the check passes.
   Run the whole file (SSMS or sqlcmd -I). Safe to re-run. */
SET NOEXEC OFF;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
IF OBJECT_ID(N'tempdb..#patch_failed') IS NOT NULL DROP TABLE #patch_failed;
CREATE TABLE #patch_failed (x INT);
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NULL
BEGIN
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0029 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 29)
BEGIN
    PRINT 'Patch 0029 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-01l  A save that fails half way leaves nothing behind.
--
-- Fault: these routines saved a header and then its lines as separate steps. When the lines were refused
--        (a wrong unit, an inactive item) the header stayed: an empty draft subcontract order, a material out
--        without lines, a BOM without lines. Found in the screen test of 01 Dec.
-- Fix:   one transaction around header and lines in sp_SaveSubcontractOrder, sp_SaveMaterialOut,
--        sp_CopyBom and sp_GenerateBomFromBudget. Nothing else changes.
-- Order: any time. No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_SaveSubcontractOrder
    @SubcontractId      INT             = NULL,
    @SubcontractType    NVARCHAR(20)    = 'MATERIAL_OUT',
    @VendorId           INT,
    @JobId              NVARCHAR(50)    = NULL,
    @BudgetHeaderId     INT             = NULL,
    @OutputItemId       INT,
    @OutputQty          DECIMAL(18,4)   = 0,
    @OutputUomId        INT             = NULL,
    @ServiceDescription NVARCHAR(500)   = NULL,
    @ExpectedDate       DATE            = NULL,
    @Remarks            NVARCHAR(1000)  = NULL,
    @ComponentsJson     NVARCHAR(MAX)   = NULL,
    @PoId               INT             = NULL,
    @ActionBy           NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;   -- 2026-12-01l header and components are saved together or not at all
    BEGIN TRY
        BEGIN TRANSACTION;
        IF @SubcontractType NOT IN ('MATERIAL_OUT','SERVICE_ONLY')
            RAISERROR('SubcontractType must be MATERIAL_OUT or SERVICE_ONLY.', 16, 1);
        IF @OutputQty <= 0
            RAISERROR('Output quantity must be greater than zero.', 16, 1);
        IF @SubcontractId IS NULL AND @PoId IS NULL
            RAISERROR('A Purchase Order must be linked when creating a Subcontract Order.', 16, 1);

        -- On create: PO must be Approved
        IF @SubcontractId IS NULL AND @PoId IS NOT NULL
        BEGIN
            DECLARE @PoStatus NVARCHAR(20);
            SELECT @PoStatus = Status FROM proj.TBL_PURCHASE_ORDER WHERE PoId = @PoId AND IsActive = 1;
            IF @PoStatus IS NULL
                RAISERROR('Purchase Order not found.', 16, 1);
            IF @PoStatus <> 'Approved'
                RAISERROR('Only Approved Purchase Orders can be used to create a Subcontract Order.', 16, 1);
        END

        IF @SubcontractId IS NULL
        BEGIN
            DECLARE @SubcontractNo NVARCHAR(30);
            DECLARE @tSCO TABLE (DocNumber NVARCHAR(50), NewSeries INT);
            INSERT INTO @tSCO EXEC proj.sp_GetNextDocNumber 'SCO';
            SELECT @SubcontractNo = DocNumber FROM @tSCO;

            INSERT INTO proj.TBL_SUBCONTRACT_ORDER
                (SubcontractNo, SubcontractType, VendorId, JobId, BudgetHeaderId,
                 OutputItemId, OutputQty, OutputUomId, ServiceDescription,
                 ExpectedDate, Status, Remarks, PoId, CreatedBy)
            VALUES
                (@SubcontractNo, @SubcontractType, @VendorId, @JobId, @BudgetHeaderId,
                 @OutputItemId, @OutputQty, @OutputUomId, @ServiceDescription,
                 @ExpectedDate, 'Draft', @Remarks, @PoId, @ActionBy);
            SET @SubcontractId = SCOPE_IDENTITY();
        END
        ELSE
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM proj.TBL_SUBCONTRACT_ORDER WHERE SubcontractId = @SubcontractId AND IsActive = 1)
                RAISERROR('Subcontract order not found.', 16, 1);
            IF NOT EXISTS (SELECT 1 FROM proj.TBL_SUBCONTRACT_ORDER WHERE SubcontractId = @SubcontractId AND Status = 'Draft')
                RAISERROR('Only Draft orders can be edited.', 16, 1);
            
            -- 2026-10-28g job lock
            IF ISNULL((SELECT JobId FROM proj.TBL_SUBCONTRACT_ORDER WHERE SubcontractId = @SubcontractId), '') <> ISNULL(NULLIF(@JobId, ''), '')
               AND EXISTS (SELECT 1 FROM proj.TBL_SUBCONTRACT_COMPONENT WHERE SubcontractId = @SubcontractId AND IsActive = 1)
                RAISERROR('You cannot change the job number while this Subcontract Order has components. Remove all the components first, then change the job number.', 16, 1);

            UPDATE proj.TBL_SUBCONTRACT_ORDER SET
                SubcontractType     = @SubcontractType,
                VendorId            = @VendorId,
                JobId               = @JobId,
                BudgetHeaderId      = @BudgetHeaderId,
                OutputItemId        = @OutputItemId,
                OutputQty           = @OutputQty,
                OutputUomId         = @OutputUomId,
                ServiceDescription  = @ServiceDescription,
                ExpectedDate        = @ExpectedDate,
                Remarks             = @Remarks,
                PoId                = @PoId,
                ModifiedBy          = @ActionBy,
                ModifiedDate        = GETDATE()
            WHERE SubcontractId = @SubcontractId;
        END

        IF @ComponentsJson IS NOT NULL
        BEGIN
            UPDATE proj.TBL_SUBCONTRACT_COMPONENT SET IsActive = 0
            WHERE SubcontractId = @SubcontractId;

            INSERT INTO proj.TBL_SUBCONTRACT_COMPONENT
                (SubcontractId, ItemId, UomId, RequiredQty, IssuedQty, IsActive)
            SELECT
                @SubcontractId, c.ItemId, c.UomId, c.RequiredQty, 0, 1
            FROM OPENJSON(@ComponentsJson) WITH (
                ItemId      INT             '$.itemId',
                UomId       INT             '$.uomId',
                RequiredQty DECIMAL(18,4)   '$.requiredQty'
            ) c
            WHERE c.RequiredQty > 0;
        END

        COMMIT TRANSACTION;
        SELECT @SubcontractId AS SubcontractId;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        DECLARE @ErrMsg NVARCHAR(MAX) = ERROR_MESSAGE();
        EXEC proj.sp_WriteLog @Action='sp_SaveSubcontractOrder', @Message=@ErrMsg, @UserId=@ActionBy;
        THROW;
    END CATCH
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_SaveMaterialOut
    @MaterialOutId  INT             = NULL,
    @SubcontractId  INT,
    @OutDate        DATE            = NULL,
    @Notes          NVARCHAR(500)   = NULL,
    @LinesJson      NVARCHAR(MAX)   = NULL,
    @ActionBy       NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;   -- 2026-12-01l header and lines are saved together or not at all
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (
            SELECT 1 FROM proj.TBL_SUBCONTRACT_ORDER
            WHERE SubcontractId = @SubcontractId AND IsActive = 1
              AND Status IN ('Approved','InProgress')
        )
            RAISERROR('Subcontract order must be Approved or InProgress to create Material Out.', 16, 1);

        IF @OutDate IS NULL SET @OutDate = CAST(GETDATE() AS DATE);

        IF @MaterialOutId IS NULL
        BEGIN
            DECLARE @MaterialOutNo NVARCHAR(30);
            DECLARE @tMTO TABLE (DocNumber NVARCHAR(50), NewSeries INT);
            INSERT INTO @tMTO EXEC proj.sp_GetNextDocNumber 'MTO';
            SELECT @MaterialOutNo = DocNumber FROM @tMTO;

            DECLARE @VendorId INT;
            SELECT @VendorId = VendorId FROM proj.TBL_SUBCONTRACT_ORDER WHERE SubcontractId = @SubcontractId;

            INSERT INTO proj.TBL_MATERIAL_OUT
                (MaterialOutNo, SubcontractId, VendorId, OutDate, Status, Notes, CreatedBy)
            VALUES
                (@MaterialOutNo, @SubcontractId, @VendorId, @OutDate, 'Draft', @Notes, @ActionBy);

            SET @MaterialOutId = SCOPE_IDENTITY();
        END
        ELSE
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM proj.TBL_MATERIAL_OUT WHERE MaterialOutId = @MaterialOutId AND Status = 'Draft')
                RAISERROR('Only Draft Material Out documents can be edited.', 16, 1);

            UPDATE proj.TBL_MATERIAL_OUT SET
                OutDate      = @OutDate,
                Notes        = @Notes,
                ModifiedBy   = @ActionBy,
                ModifiedDate = GETDATE()
            WHERE MaterialOutId = @MaterialOutId;
        END

        IF @LinesJson IS NOT NULL
        BEGIN
            UPDATE proj.TBL_MATERIAL_OUT_LINE SET IsActive = 0
            WHERE MaterialOutId = @MaterialOutId;

            INSERT INTO proj.TBL_MATERIAL_OUT_LINE
                (MaterialOutId, ComponentId, ItemId, Qty, UomId, Remarks, IsActive)
            SELECT
                @MaterialOutId, l.ComponentId, l.ItemId, l.Qty, l.UomId, l.Remarks, 1
            FROM OPENJSON(@LinesJson) WITH (
                ComponentId INT             '$.componentId',
                ItemId      INT             '$.itemId',
                Qty         DECIMAL(18,4)   '$.qty',
                UomId       INT             '$.uomId',
                Remarks     NVARCHAR(300)   '$.remarks'
            ) l
            WHERE l.Qty > 0;
        END

        COMMIT TRANSACTION;
        SELECT @MaterialOutId AS MaterialOutId;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        DECLARE @ErrMsg NVARCHAR(MAX) = ERROR_MESSAGE();
        EXEC proj.sp_WriteLog @Action='sp_SaveMaterialOut', @Message=@ErrMsg, @UserId=@ActionBy;
        THROW;
    END CATCH
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER   PROCEDURE proj.sp_CopyBom
    @SourceBomHeaderId INT,
    @TargetJobId       NVARCHAR(50),
    @CreatedBy         NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;   -- 2026-12-01l the new header and its lines are saved together or not at all

    -- - 1. Validate source BOM -
    DECLARE @SrcJobId       NVARCHAR(50),
            @SrcJobTypeId   NVARCHAR(10),
            @SrcVersion     INT,
            @SrcStatus      NVARCHAR(20),
            @SrcDescription NVARCHAR(500);

    SELECT  @SrcJobId       = JobId,
            @SrcJobTypeId   = JobTypeId,
            @SrcVersion     = BomVersion,
            @SrcStatus      = BomStatus,
            @SrcDescription = BomDescription
    FROM    proj.TBL_BOM_HEADER
    WHERE   BomHeaderId = @SourceBomHeaderId
      AND   IsActive    = 1;

    IF @SrcJobId IS NULL
        THROW 50001, 'Source BOM not found or is inactive.', 1;

    IF @SrcStatus = 'Cancelled'
        THROW 50002, 'Cannot copy a Cancelled BOM.', 1;

    -- - 2. Validate target job -
    DECLARE @TargetJobTypeId NVARCHAR(10);

    SELECT  @TargetJobTypeId = JobTypeId
    FROM    proj.TBL_JOB
    WHERE   JobId = @TargetJobId;

    IF @TargetJobTypeId IS NULL
        THROW 50003, 'Target job not found.', 1;

    -- - 3. Check no existing active BOM for target job -
    IF EXISTS (
        SELECT 1 FROM proj.TBL_BOM_HEADER
        WHERE  JobId    = @TargetJobId
          AND  IsActive = 1
    )
        THROW 50004, 'Target job already has an existing BOM. Cannot create a duplicate BOM for the same job.', 1;

    -- - 4. Insert new BOM header -
    DECLARE @NewBomHeaderId INT;
    BEGIN TRANSACTION;

    INSERT INTO proj.TBL_BOM_HEADER
           (JobId, JobTypeId, BomDate, BomDescription,
            BomVersion, BomStatus, TotalBomValue,
            BomApprovedBy, BomApprovedDate,
            IsActive, CreatedBy, CreatedDate)
    VALUES (@TargetJobId, @TargetJobTypeId, GETDATE(), @SrcDescription,
            1, 'Draft', 0,
            NULL, NULL,
            1, @CreatedBy, GETDATE());

    SET @NewBomHeaderId = SCOPE_IDENTITY();

    -- - 5. Copy detail lines (reset procurement quantities) -
    INSERT INTO proj.TBL_BOM_DETAILS
           (BomHeaderId, JobId, BomSectionId,
            ItemId, ItemDetailId, SortOrder,
            BomRequestedQty, BomReceivedQty, PrCreatedQty, PoCreatedQty,
            UomId, BomPrice, CurrencyId, ExchangeRate,
            ItemReqDate, ExpectedDelivery, BomStatus,
            IsCritical, IsSubstituteAllowed, Remarks,
            IsActive, CreatedBy, CreatedDate)
    SELECT  @NewBomHeaderId, @TargetJobId, BomSectionId,
            ItemId, ItemDetailId, SortOrder,
            BomRequestedQty, 0, 0, 0,
            UomId, BomPrice, CurrencyId, ExchangeRate,
            NULL, NULL, 'Pending',
            IsCritical, IsSubstituteAllowed, Remarks,
            1, @CreatedBy, GETDATE()
    FROM    proj.TBL_BOM_DETAILS
    WHERE   BomHeaderId = @SourceBomHeaderId
      AND   IsActive    = 1;

    -- - 6. Recalculate TotalBomValue on new header -
    UPDATE  proj.TBL_BOM_HEADER
    SET     TotalBomValue = (
                SELECT ISNULL(SUM(BomRequestedQty * BomPrice * ExchangeRate), 0)
                FROM   proj.TBL_BOM_DETAILS
                WHERE  BomHeaderId = @NewBomHeaderId
                  AND  IsActive    = 1
            )
    WHERE   BomHeaderId = @NewBomHeaderId;

    -- - 7. Return new header ID -
    COMMIT TRANSACTION;
    SELECT @NewBomHeaderId AS NewBomHeaderId;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_GenerateBomFromBudget
    @JobId NVARCHAR(50),
    @RvNo  INT,
    @By    NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;   -- 2026-12-01l the BOM is generated completely or not at all

    IF NOT EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET_ITEM WHERE JobId=@JobId AND RvNo=@RvNo AND IsActive=1) RETURN;

    BEGIN TRANSACTION;

    DECLARE @JobTypeId NVARCHAR(50) = (SELECT JobTypeId FROM proj.TBL_JOB WHERE JobId=@JobId);
    DECLARE @JobCurrencyId INT = (SELECT JobCurrencyId FROM proj.TBL_JOB WHERE JobId=@JobId);
    DECLARE @HdrId INT = (SELECT TOP 1 BomHeaderId FROM proj.TBL_BOM_HEADER WHERE JobId=@JobId AND IsActive=1);

    DECLARE @Agg TABLE (CostCategoryId INT, ItemId INT, Qty DECIMAL(18,4), UnitPrice DECIMAL(18,4), UomId INT);
    INSERT INTO @Agg
    SELECT bi.CostCategoryId, bi.ItemId, SUM(bi.Qty),
           CASE WHEN SUM(bi.Qty) > 0 THEN SUM(bi.Qty * bi.UnitPrice) / SUM(bi.Qty) ELSE 0 END,
           MAX(ISNULL(bi.UomId, i.BaseUomId))
    FROM proj.TBL_JOB_BUDGET_ITEM bi
    JOIN proj.TBL_ITEM i ON i.ItemId = bi.ItemId
    WHERE bi.JobId=@JobId AND bi.RvNo=@RvNo AND bi.IsActive=1 AND bi.Qty > 0
    GROUP BY bi.CostCategoryId, bi.ItemId;

    IF @HdrId IS NULL
    BEGIN
        INSERT INTO proj.TBL_BOM_HEADER (JobId, JobTypeId, BomDate, BomDescription, BomVersion, BomStatus, TotalBomValue, CreatedBy, CreatedDate)
        VALUES (@JobId, @JobTypeId, CAST(GETDATE() AS DATE),
                'Generated from budget Rev ' + CAST(@RvNo AS NVARCHAR(10)), 1, 'Draft', 0, @By, GETDATE());
        SET @HdrId = SCOPE_IDENTITY();
    END
    ELSE
        UPDATE proj.TBL_BOM_HEADER
        SET BomVersion = BomVersion + 1,
            BomDescription = 'Synced from budget Rev ' + CAST(@RvNo AS NVARCHAR(10)),
            ModifiedBy = @By, ModifiedDate = GETDATE()
        WHERE BomHeaderId = @HdrId;

    DECLARE @cat INT, @itm INT, @qty DECIMAL(18,4), @price DECIMAL(18,4), @uom INT,
            @catName NVARCHAR(100), @catCode NVARCHAR(20), @sortOrder INT, @secId INT, @detId INT;

    DECLARE c CURSOR LOCAL FAST_FORWARD FOR
        SELECT a.CostCategoryId, a.ItemId, a.Qty, a.UnitPrice, a.UomId,
               ec.CategoryName, ec.CategoryCode, ISNULL(ec.SortOrder,0)
        FROM @Agg a JOIN proj.TBL_JOB_EXPENSE_CATEGORY ec ON ec.ExpenseCategoryId = a.CostCategoryId;
    OPEN c;
    FETCH NEXT FROM c INTO @cat, @itm, @qty, @price, @uom, @catName, @catCode, @sortOrder;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @secId = (SELECT TOP 1 BomSectionId FROM proj.TBL_BOM_SECTION
                      WHERE JobTypeId=@JobTypeId AND IsActive=1 AND (SectionCode=@catCode OR SectionName=@catName));
        IF @secId IS NULL
        BEGIN
            INSERT INTO proj.TBL_BOM_SECTION (JobTypeId, SectionCode, SectionName, Description, SortOrder, IsActive, CreatedBy, CreatedDate)
            VALUES (@JobTypeId, @catCode, @catName, 'From budget header', @sortOrder, 1, ISNULL(@By,'SYSTEM'), GETDATE());
            SET @secId = SCOPE_IDENTITY();
        END

        SET @detId = (SELECT TOP 1 BomId FROM proj.TBL_BOM_DETAILS
                      WHERE BomHeaderId=@HdrId AND BomSectionId=@secId AND ItemId=@itm AND IsActive=1);

        IF @detId IS NULL
            INSERT INTO proj.TBL_BOM_DETAILS
                (BomHeaderId, JobId, BomSectionId, ItemId, SortOrder, BomRequestedQty, BomReceivedQty, PrCreatedQty, PoCreatedQty,
                 UomId, BomPrice, CurrencyId, ExchangeRate, BomStatus, IsActive, CreatedBy, CreatedDate)
            VALUES (@HdrId, @JobId, @secId, @itm,
                    (SELECT ISNULL(MAX(SortOrder),0)+10 FROM proj.TBL_BOM_DETAILS WHERE BomHeaderId=@HdrId AND BomSectionId=@secId),
                    @qty, 0, 0, 0, @uom, @price, @JobCurrencyId, 1, 'Pending', 1, ISNULL(@By,'SYSTEM'), GETDATE());
        ELSE
            UPDATE proj.TBL_BOM_DETAILS
            SET BomRequestedQty = @qty, BomPrice = @price, UomId = @uom,
                BomStatus = CASE
                    WHEN BomReceivedQty >= @qty THEN 'FullyReceived'
                    WHEN BomReceivedQty  > 0    THEN 'PartialReceived'
                    WHEN PoCreatedQty   >= @qty THEN 'PORaised'
                    WHEN PoCreatedQty    > 0    THEN 'POPartial'
                    WHEN PrCreatedQty   >= @qty THEN 'PRRaised'
                    WHEN PrCreatedQty    > 0    THEN 'PRPartial'
                    ELSE 'Pending' END,
                ModifiedBy = @By, ModifiedDate = GETDATE()
            WHERE BomId = @detId;

        FETCH NEXT FROM c INTO @cat, @itm, @qty, @price, @uom, @catName, @catCode, @sortOrder;
    END
    CLOSE c; DEALLOCATE c;

    UPDATE bd SET IsActive = 0, ModifiedBy = @By, ModifiedDate = GETDATE()
    FROM proj.TBL_BOM_DETAILS bd
    WHERE bd.BomHeaderId = @HdrId AND bd.IsActive = 1
      AND ISNULL(bd.PrCreatedQty,0) = 0
      AND NOT EXISTS (SELECT 1 FROM @Agg a WHERE a.ItemId = bd.ItemId);

    UPDATE proj.TBL_BOM_HEADER
    SET TotalBomValue = (SELECT ISNULL(SUM(BomRequestedQty * BomPrice * ExchangeRate),0)
                         FROM proj.TBL_BOM_DETAILS WHERE BomHeaderId=@HdrId AND IsActive=1)
    WHERE BomHeaderId=@HdrId;

    COMMIT TRANSACTION;
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 29)
    PRINT 'Patch 0029 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SaveSubcontractOrder')) LIKE N'%2026-12-01l%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SaveMaterialOut')) LIKE N'%2026-12-01l%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_CopyBom')) LIKE N'%2026-12-01l%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_GenerateBomFromBudget')) LIKE N'%2026-12-01l%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (29, N'0029_all_or_nothing_saves.sql', N'A save that fails half way leaves nothing behind (subcontract order, material out, BOM copy, BOM from budget).');
    PRINT 'Patch 0029 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0029 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
