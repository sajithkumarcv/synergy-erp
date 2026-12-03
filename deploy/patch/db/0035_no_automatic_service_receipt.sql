/* 0035_no_automatic_service_receipt.sql
   A service line on a GRN no longer creates an automatic Service Receipt; the GRN is the one receipt document.
   Companies: India, UAE.  Source: 2026-12-03c_no_automatic_service_receipt.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0035 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 35)
BEGIN
    PRINT 'Patch 0035 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-03c  A service line on a GRN no longer creates an automatic Service Receipt.
--
-- Why:  the GRN and the automatic Service Receipt recorded the same receipt twice (decided 03 Dec).
--       The GRN is the one receipt document: goods lines add stock, service lines add no stock.
--       Job cost was never taken from service receipts (it comes from the PO), so no job figure changes.
-- Fix:  1 sp_ChangeGRNStatus: the call to sp_CreateSrvFromGrn is removed.
--       2 sp_GetJobOverview: the job's "service total" counts service lines received on a GRN plus
--         service receipts entered by hand (older automatic receipts are not counted twice).
-- Service receipts entered by hand (service POs without a GRN) work as before.
SET NOCOUNT ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_ChangeGRNStatus
    @GrnId     INT,
    @NewStatus NVARCHAR(30),
    @ChangedBy NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRANSACTION;
    BEGIN TRY

        DECLARE @CurrentStatus NVARCHAR(30), @GrnNumber NVARCHAR(50),
                @GrnDate DATE, @ReceivedDate DATE, @JobId NVARCHAR(50),
                @PoId INT, @SupplierId INT;

        SELECT @CurrentStatus = g.Status, @GrnNumber = g.GrnNumber,
               @GrnDate = g.GrnDate, @ReceivedDate = g.ReceivedDate,
               @JobId = g.JobId, @PoId = g.PoId, @SupplierId = g.SupplierId
        FROM   proj.TBL_GRN_HEADER g
        WHERE  g.GrnId = @GrnId AND g.IsActive = 1;

        IF @CurrentStatus IS NULL
        BEGIN
            ROLLBACK;
            RAISERROR('GRN not found.', 16, 1);
            RETURN;
        END

        DECLARE @IsInHouseJob BIT = 0;
        IF NULLIF(@JobId,'') IS NOT NULL
            SELECT @IsInHouseJob = ISNULL(jt.IsBudgetHeaderLinked, 0)
            FROM proj.TBL_JOB j
            JOIN proj.TBL_JOBTYPE jt ON jt.JobTypeId = j.JobTypeId
            WHERE j.JobId = @JobId;

        DECLARE @IsJobStock BIT = CASE
            WHEN NULLIF(@JobId,'') IS NOT NULL AND @IsInHouseJob = 0 THEN 1
            ELSE 0 END;

        IF @CurrentStatus = N'Draft' AND @NewStatus = N'Received'
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM proj.TBL_GRN_DETAIL WHERE GrnId=@GrnId AND IsActive=1)
            BEGIN ROLLBACK; RAISERROR('Cannot receive a GRN with no lines.', 16, 1); RETURN; END

            UPDATE pol
            SET    pol.ReceivedQty  = ISNULL(pol.ReceivedQty,0) + agg.Qty,
                   pol.ModifiedBy   = @ChangedBy, pol.ModifiedDate = GETDATE()
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   (SELECT d.PoLineId, SUM(d.ReceivedQty - ISNULL(d.RejectedQty,0)) AS Qty
                    FROM proj.TBL_GRN_DETAIL d
                    WHERE d.GrnId=@GrnId AND d.IsActive=1 AND d.PoLineId IS NOT NULL
                    GROUP BY d.PoLineId) agg ON agg.PoLineId = pol.PoLineId;

            UPDATE pol
            SET    pol.LineStatus = CASE
                       WHEN pol.ReceivedQty >= pol.OrderedQty THEN 'Received'
                       WHEN pol.ReceivedQty  > 0              THEN 'Partial'
                       ELSE 'Open' END,
                   pol.ModifiedBy = @ChangedBy, pol.ModifiedDate = GETDATE()
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   proj.TBL_GRN_DETAIL d ON d.PoLineId = pol.PoLineId
            WHERE  d.GrnId=@GrnId AND d.IsActive=1 AND d.PoLineId IS NOT NULL
              AND  pol.LineStatus NOT IN ('Closed','Cancelled');

            IF NULLIF(@PoId,0) IS NOT NULL
            BEGIN
                UPDATE po
                SET    po.Status = CASE
                           WHEN NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE
                               WHERE PoId=@PoId AND IsActive=1
                                 AND LineStatus NOT IN ('Received','Closed','Cancelled')) THEN 'Received'
                           WHEN EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE
                               WHERE PoId=@PoId AND IsActive=1 AND ReceivedQty > 0) THEN 'Partial'
                           ELSE po.Status END,
                       po.ModifiedBy=@ChangedBy, po.ModifiedDate=GETDATE()
                FROM   proj.TBL_PURCHASE_ORDER po
                WHERE  po.PoId=@PoId AND po.Status NOT IN ('Cancelled','Closed');
            END

            -- BOM received qty is derived by PROJ.sp_RecalcBomReceivedQtyForGrn at the end of this
            -- procedure (2026-09-27). The old one-to-many delta block here was redundant.

            -- Stock is valued in BASE currency: GRN line prices are in the PO currency, so convert
            -- with the PO's exchange rate (1 unit of PO currency = @PoRate base units).
            -- 2026-11-14f receive at the current PO line price
            UPDATE d
            SET    d.UnitPrice = pol.UnitPrice, d.ModifiedBy = @ChangedBy, d.ModifiedDate = GETDATE()
            FROM   proj.TBL_GRN_DETAIL d
            JOIN   proj.TBL_PURCHASE_ORDER_LINE pol ON pol.PoLineId = d.PoLineId AND pol.IsActive = 1
            WHERE  d.GrnId = @GrnId AND d.IsActive = 1 AND d.UnitPrice <> pol.UnitPrice;

            DECLARE @PoRate DECIMAL(18,6) = 1;
            SELECT @PoRate = ISNULL(NULLIF(po.ExchangeRate, 0), 1)
            FROM proj.TBL_PURCHASE_ORDER po WHERE po.PoId = @PoId;
            DECLARE @LineNum INT, @ItemId INT, @ItemDesc NVARCHAR(300),
                    @AcceptedQty DECIMAL(18,4), @UomId INT, @UnitPrice DECIMAL(18,4),
                    @BaseUomId INT, @ConvFactor DECIMAL(18,6),
                    @StockQty DECIMAL(18,4), @StockUnitCost DECIMAL(18,4),
                    @ConvErrMsg NVARCHAR(400);

            DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
                SELECT LineNum,ItemId,ItemDesc,(ReceivedQty-ISNULL(RejectedQty,0)),UomId,ROUND(UnitPrice * @PoRate, 4)
                FROM proj.TBL_GRN_DETAIL
                WHERE GrnId=@GrnId AND IsActive=1 AND ItemId IS NOT NULL
                  AND (ReceivedQty-ISNULL(RejectedQty,0)) > 0
                  AND proj.fn_ItemKeepsStock(ItemId) = 1;   -- 2026-12-01e service lines add no stock

            OPEN cur;
            FETCH NEXT FROM cur INTO @LineNum,@ItemId,@ItemDesc,@AcceptedQty,@UomId,@UnitPrice;
            WHILE @@FETCH_STATUS=0
            BEGIN
                SELECT @BaseUomId = BaseUomId FROM proj.TBL_ITEM WHERE ItemId = @ItemId;
                SET @ConvFactor = NULL;
                IF @UomId IS NOT NULL AND @BaseUomId IS NOT NULL AND @UomId <> @BaseUomId
                BEGIN
                    SELECT @ConvFactor = ConversionFactor
                    FROM proj.TBL_ITEM_UOM_CONVERSION
                    WHERE ItemId=@ItemId AND FromUomId=@UomId AND ToUomId=@BaseUomId AND IsActive=1;
                    IF @ConvFactor IS NULL OR @ConvFactor = 0
                    BEGIN
                        SET @ConvErrMsg = 'No UOM conversion defined for "' +
                            ISNULL(@ItemDesc, CAST(@ItemId AS NVARCHAR(20))) +
                            '". Set it up in Item master > UOM Conversions tab.';
                        RAISERROR(@ConvErrMsg, 16, 1);
                    END
                    SET @StockQty      = @AcceptedQty * @ConvFactor;
                    SET @StockUnitCost = @UnitPrice   / @ConvFactor;
                END
                ELSE
                BEGIN
                    SET @StockQty      = @AcceptedQty;
                    SET @StockUnitCost = @UnitPrice;
                END

                IF EXISTS (SELECT 1 FROM proj.TBL_STOCK_BALANCE WHERE ItemId=@ItemId)
                BEGIN
                    DECLARE @CurrQty DECIMAL(18,4), @CurrAvgCost DECIMAL(18,4), @NewAvgCost DECIMAL(18,4);
                    SELECT @CurrQty=ISNULL(QtyOnHand,0), @CurrAvgCost=ISNULL(AvgUnitCost,0)
                    FROM proj.TBL_STOCK_BALANCE WHERE ItemId=@ItemId;
                    SET @NewAvgCost = CASE WHEN (@CurrQty+@StockQty)=0 THEN @StockUnitCost
                                          ELSE (@CurrQty*@CurrAvgCost+@StockQty*@StockUnitCost)/(@CurrQty+@StockQty) END;
                    UPDATE proj.TBL_STOCK_BALANCE
                    SET QtyOnHand    = ISNULL(QtyOnHand,0) + @StockQty,
                        QtyJobStock  = ISNULL(QtyJobStock,0) + CASE WHEN @IsJobStock=1 THEN @StockQty ELSE 0 END,
                        AvgUnitCost  = @NewAvgCost,
                        LastReceiptDate = GETDATE(), UpdatedDate = GETDATE()
                    WHERE ItemId=@ItemId;
                END
                ELSE
                    INSERT INTO proj.TBL_STOCK_BALANCE(ItemId,QtyOnHand,QtyJobStock,AvgUnitCost,LastReceiptDate,UpdatedDate)
                    VALUES(@ItemId,@StockQty,CASE WHEN @IsJobStock=1 THEN @StockQty ELSE 0 END,@StockUnitCost,GETDATE(),GETDATE());

                INSERT INTO proj.TBL_STOCK_LEDGER(ItemId,TransDate,TransType,RefId,RefNo,QtyIn,QtyOut,UnitCost,IsJobStock,JobId,CreatedBy)
                VALUES(@ItemId,GETDATE(),'GRN',@GrnId,@GrnNumber,@StockQty,0,@StockUnitCost,@IsJobStock,NULLIF(@JobId,''),@ChangedBy);

                FETCH NEXT FROM cur INTO @LineNum,@ItemId,@ItemDesc,@AcceptedQty,@UomId,@UnitPrice;
            END
            CLOSE cur; DEALLOCATE cur;

            -- 2026-12-01e a stock receipt only for lines that keep stock
            IF EXISTS (SELECT 1 FROM proj.TBL_GRN_DETAIL x WHERE x.GrnId=@GrnId AND x.IsActive=1 AND x.ItemId IS NOT NULL
                       AND (x.ReceivedQty-ISNULL(x.RejectedQty,0))>0 AND proj.fn_ItemKeepsStock(x.ItemId)=1)
            BEGIN
            DECLARE @ReceiptNo NVARCHAR(50), @PoNumber NVARCHAR(50),
                    @SupplierName NVARCHAR(200), @ReceiptId INT;
            DECLARE @srResult TABLE (DocNumber NVARCHAR(50), NewSeries INT);
            INSERT INTO @srResult EXEC proj.sp_GetNextDocNumber 'SR';
            SELECT @ReceiptNo=DocNumber FROM @srResult;
            SELECT @PoNumber=PoNumber FROM proj.TBL_PURCHASE_ORDER WHERE PoId=@PoId;
            SELECT @SupplierName=SupplierName FROM proj.TBL_SUPPLIER WHERE SupplierId=@SupplierId;

            INSERT INTO proj.TBL_STOCK_RECEIPT(ReceiptNo,ReceiptDate,ReceiptType,JobId,PoId,PoNumber,SupplierName,Notes,Status,GrnId,IsActive,CreatedBy)
            VALUES(@ReceiptNo,ISNULL(@ReceivedDate,@GrnDate),'GRN',NULLIF(@JobId,''),@PoId,@PoNumber,@SupplierName,'Auto-created from GRN '+@GrnNumber,'Posted',@GrnId,1,@ChangedBy);
            SET @ReceiptId=SCOPE_IDENTITY();

            INSERT INTO proj.TBL_STOCK_RECEIPT_LINE(ReceiptId,LineNum,ItemId,ItemDesc,Qty,UomId,UnitCost,IsJobStock,JobId,IsActive,CreatedBy)
            SELECT @ReceiptId,d.LineNum,d.ItemId,d.ItemDesc,(d.ReceivedQty-ISNULL(d.RejectedQty,0)),d.UomId,ROUND(d.UnitPrice * @PoRate, 4),
                   @IsJobStock,NULLIF(@JobId,''),1,@ChangedBy
            FROM proj.TBL_GRN_DETAIL d
            WHERE d.GrnId=@GrnId AND d.IsActive=1 AND d.ItemId IS NOT NULL
              AND (d.ReceivedQty-ISNULL(d.RejectedQty,0))>0
              AND proj.fn_ItemKeepsStock(d.ItemId) = 1;
            END

            -- 2026-12-03c service lines are received on the GRN itself: no stock, no automatic service receipt
            --              (2026-12-01e created one; the GRN is the single receipt document)
        END

        ELSE IF @CurrentStatus=N'Received' AND @NewStatus=N'Cancelled'
        BEGIN
            UPDATE pol
            SET    pol.ReceivedQty = CASE WHEN ISNULL(pol.ReceivedQty,0)-agg.Qty<0 THEN 0
                       ELSE ISNULL(pol.ReceivedQty,0)-agg.Qty END,
                   pol.ModifiedBy=@ChangedBy, pol.ModifiedDate=GETDATE()
            FROM proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN (SELECT d.PoLineId, SUM(d.ReceivedQty-ISNULL(d.RejectedQty,0)) AS Qty
                  FROM proj.TBL_GRN_DETAIL d
                  WHERE d.GrnId=@GrnId AND d.IsActive=1 AND d.PoLineId IS NOT NULL
                  GROUP BY d.PoLineId) agg ON agg.PoLineId=pol.PoLineId;

            UPDATE pol
            SET    pol.LineStatus = CASE
                       WHEN pol.ReceivedQty >= pol.OrderedQty THEN 'Received'
                       WHEN pol.ReceivedQty  > 0              THEN 'Partial'
                       ELSE 'Open' END,
                   pol.ModifiedBy=@ChangedBy, pol.ModifiedDate=GETDATE()
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   proj.TBL_GRN_DETAIL d ON d.PoLineId=pol.PoLineId
            WHERE  d.GrnId=@GrnId AND d.IsActive=1 AND d.PoLineId IS NOT NULL
              AND  pol.LineStatus NOT IN ('Closed','Cancelled');

            IF NULLIF(@PoId,0) IS NOT NULL
            BEGIN
                UPDATE po
                SET    po.Status = CASE
                           WHEN EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE
                               WHERE PoId=@PoId AND IsActive=1 AND ReceivedQty>0) THEN 'Partial'
                           ELSE 'Approved' END,
                       po.ModifiedBy=@ChangedBy, po.ModifiedDate=GETDATE()
                FROM proj.TBL_PURCHASE_ORDER po
                WHERE po.PoId=@PoId AND po.Status NOT IN ('Cancelled','Closed','Draft');
            END

            -- BOM received qty is derived by PROJ.sp_RecalcBomReceivedQtyForGrn at the end of this
            -- procedure (2026-09-27). The old one-to-many delta block here was redundant.

            -- 2026-11-14g take this GRN's revaluation out of stock first
            EXEC proj.sp_ReverseGrnRevaluation @GrnId, @ChangedBy;

            DECLARE @RItemId INT, @RQtyIn DECIMAL(18,4), @RUnitCost DECIMAL(18,4),
                    @RIsJobStock BIT, @RJobId NVARCHAR(50);
            DECLARE cur2 CURSOR LOCAL FAST_FORWARD FOR
                SELECT ItemId,QtyIn,UnitCost,IsJobStock,JobId FROM proj.TBL_STOCK_LEDGER
                WHERE TransType='GRN' AND RefId=@GrnId AND QtyIn>0
                  AND ItemId NOT IN (SELECT c.ItemId FROM proj.TBL_STOCK_LEDGER c WHERE c.TransType='SVC-CORR');   -- 2026-12-01e already taken out
            OPEN cur2;
            FETCH NEXT FROM cur2 INTO @RItemId,@RQtyIn,@RUnitCost,@RIsJobStock,@RJobId;
            WHILE @@FETCH_STATUS=0
            BEGIN
                -- 2026-11-14a take the cancelled receipt out of the average cost
                UPDATE proj.TBL_STOCK_BALANCE
                SET    AvgUnitCost = CASE
                           WHEN ISNULL(QtyOnHand,0) - @RQtyIn > 0
                            AND ISNULL(QtyOnHand,0) * ISNULL(AvgUnitCost,0) - @RQtyIn * ISNULL(@RUnitCost,0) > 0
                           THEN ROUND((ISNULL(QtyOnHand,0) * ISNULL(AvgUnitCost,0) - @RQtyIn * ISNULL(@RUnitCost,0))
                                      / (ISNULL(QtyOnHand,0) - @RQtyIn), 4)
                           ELSE AvgUnitCost END
                WHERE  ItemId = @RItemId;

                UPDATE proj.TBL_STOCK_BALANCE
                SET QtyOnHand=CASE WHEN ISNULL(QtyOnHand,0)-@RQtyIn<0 THEN 0 ELSE ISNULL(QtyOnHand,0)-@RQtyIn END,
                    QtyJobStock=CASE WHEN @RIsJobStock=1 THEN CASE WHEN ISNULL(QtyJobStock,0)-@RQtyIn<0 THEN 0 ELSE ISNULL(QtyJobStock,0)-@RQtyIn END ELSE QtyJobStock END,
                    UpdatedDate=GETDATE()
                WHERE ItemId=@RItemId;

                INSERT INTO proj.TBL_STOCK_LEDGER(ItemId,TransDate,TransType,RefId,RefNo,QtyIn,QtyOut,UnitCost,IsJobStock,JobId,CreatedBy)
                VALUES(@RItemId,GETDATE(),'GRN-REV',@GrnId,@GrnNumber,0,@RQtyIn,@RUnitCost,@RIsJobStock,@RJobId,@ChangedBy);

                FETCH NEXT FROM cur2 INTO @RItemId,@RQtyIn,@RUnitCost,@RIsJobStock,@RJobId;
            END
            CLOSE cur2; DEALLOCATE cur2;

            -- 2026-12-01e the automatic service receipt goes with the GRN
            UPDATE proj.TBL_SRV_HEADER SET Status='Cancelled', ModifiedBy=@ChangedBy, ModifiedDate=GETDATE()
            WHERE GrnId=@GrnId AND Status<>'Cancelled';

            UPDATE proj.TBL_STOCK_RECEIPT
            SET IsActive=0, Status='Cancelled', ModifiedBy=@ChangedBy, ModifiedDate=GETDATE()
            WHERE GrnId=@GrnId AND IsActive=1;

            UPDATE rl SET rl.IsActive=0, rl.ModifiedBy=@ChangedBy, rl.ModifiedDate=GETDATE()
            FROM proj.TBL_STOCK_RECEIPT_LINE rl
            JOIN proj.TBL_STOCK_RECEIPT r ON r.ReceiptId=rl.ReceiptId
            WHERE r.GrnId=@GrnId;
        END

        UPDATE proj.TBL_GRN_HEADER
        SET Status=@NewStatus, ModifiedBy=@ChangedBy, ModifiedDate=GETDATE()
        WHERE GrnId=@GrnId AND IsActive=1;

        -- 2026-09-27: derive BomReceivedQty from ALL the GRN lines. The delta blocks
        -- above use a one-to-many UPDATE...FROM and credit only one matching row.
        EXEC PROJ.sp_RecalcBomReceivedQtyForGrn @GrnId, @ChangedBy;

        COMMIT;
        SELECT CAST(@GrnId AS NVARCHAR(20));
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        IF CURSOR_STATUS('local','cur')  >= 0 BEGIN CLOSE cur;  DEALLOCATE cur;  END
        IF CURSOR_STATUS('local','cur2') >= 0 BEGIN CLOSE cur2; DEALLOCATE cur2; END
        DECLARE @Msg NVARCHAR(2048) = ERROR_MESSAGE();
        RAISERROR(@Msg, 16, 1); RETURN;
    END CATCH
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_GetJobOverview
    @JobId NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @JobRate DECIMAL(18,6) = ISNULL((SELECT JobExcRate FROM proj.TBL_JOB WHERE JobId = @JobId), 1);
    DECLARE @Div     DECIMAL(18,6) = ISNULL(NULLIF(@JobRate, 0), 1);

    -- RS1: Job Header
    SELECT
        j.JobId, j.JobDescription, j.ProjectName, j.JobDate,
        j.LpoRef, j.LpoDate, j.ContractRef, j.ExternalRef,
        j.ParentJobId, j.ApprovalStatus,
        j.JobCreatedBy, j.JobCreatedDate, j.JobLastModifiedBy, j.JobLastUpdatedDate,
        jt.JobTypeId, jt.JobTypeName,
        js.JobStatusId, js.StatusName AS JobStatusName, js.IsClosed,
        jsg.JobStageId, jsg.JobStageName,
        c.CustomerId, c.CustomerCode, c.CustomerName,
        c.Phone AS CustomerPhone, c.Email AS CustomerEmail,
        cur.CurrencyId, cur.ShortName AS CurrencyCode, cur.Symbol AS CurrencySymbol,
        (SELECT ShortName FROM proj.TBL_CURRENCY WHERE IsBaseCurrency = 1) AS BaseCurrencyCode,
        j.JobExcRate AS ExchangeRate,
        jd.JobPlannedStartDate, jd.JobExpectedCompleteDate, jd.JobActualCompleteDate,
        jd.JobExpectedDeliveryDate, jd.JobActualDeliveryDate,
        jm.TotalUnits, bay.BayName,
        qual.QualityLevelName, cat.JobCategoryName,
        jtr.JobPaymentTerms, jtr.WarrantyTerms, jtr.JobDeliveryTerms,
        (SELECT STRING_AGG(e2.EngineerName, ', ')
         FROM proj.TBL_JOB_ENGINEER je2
         JOIN proj.TBL_ENGINEER e2 ON e2.EngineerId = je2.EngineerId
         WHERE je2.JobId = j.JobId) AS EngineerNames
    FROM proj.TBL_JOB j
    LEFT JOIN proj.TBL_JOBTYPE         jt   ON jt.JobTypeId       = j.JobTypeId
    LEFT JOIN proj.TBL_JOB_STATUS      js   ON js.JobStatusId     = j.JobStatusId
    LEFT JOIN proj.TBL_JOB_STAGE       jsg  ON jsg.JobStageId     = j.JobStageId
    LEFT JOIN proj.TBL_CUSTOMER        c    ON c.CustomerId        = j.CustomerId
    LEFT JOIN proj.TBL_CURRENCY        cur  ON cur.CurrencyId      = j.JobCurrencyId
    LEFT JOIN proj.TBL_JOB_DATES       jd   ON jd.JobId           = j.JobId
    LEFT JOIN proj.TBL_JOB_META        jm   ON jm.JobId           = j.JobId
    LEFT JOIN proj.TBL_JOB_BAY         bay  ON bay.BayId          = jm.BayId
    LEFT JOIN proj.TBL_JOB_QUALITY     qual ON qual.QualityLevelId = jm.QualityLevelId
    LEFT JOIN proj.TBL_JOB_CATEGORY    cat  ON cat.JobCategoryId   = jm.JobCategoryId
    LEFT JOIN proj.TBL_JOB_TERMS       jtr  ON jtr.JobId          = j.JobId
    WHERE j.JobId = @JobId;

    -- RS2: Financial Summary
    SELECT
        jf.OrderValue,
        jf.TotalInvoicing / @Div  AS TotalInvoicing,
        jf.TotalPayments  / @Div  AS TotalPayments,
        jf.TotalCredit    / @Div  AS TotalCredit,
        jf.BalanceAmount  / @Div  AS BalanceAmount,
        jf.JobAdvanceAmount,
        jf.IsLDApplicable, jf.LDAmount, jf.LDPercent, jf.ExchangeRate,
        ISNULL((SELECT SUM(ISNULL(AmountInBaseCurrency, proj.fn_ToBase(BudgetedAmount, ISNULL(ExchangeRate,1)))) FROM proj.TBL_JOB_BUDGET WHERE JobId = @JobId AND IsCurrent = 1), 0) / @Div AS TotalBudget,
        (ISNULL(vca.TotalActual, 0) + ISNULL(iss_t.IssueTotal, 0) - ISNULL(ret_t.ReturnTotal, 0)) / @Div AS TotalActual,
        ISNULL(po_t.PoTotal,      0) / @Div AS PoTotal,
        ISNULL(iss_t.IssueTotal,  0) / @Div AS IssueTotal,
        ISNULL(ret_t.ReturnTotal, 0) / @Div AS ReturnTotal,
        ISNULL(cout_t.CashOut,    0) / @Div AS CashOut,
        ISNULL(mh_t.ManhourTotal, 0) / @Div AS ManhourTotal,
        ISNULL(ex_t.ExpenseTotal, 0) / @Div AS ExpenseTotal,
        ISNULL(srv_t.ServiceTotal,0) / @Div AS ServiceTotal
    FROM proj.TBL_JOB_FINANCE jf
    OUTER APPLY (
        SELECT ISNULL(SUM(ActualAmount), 0) AS TotalActual
        FROM proj.VW_JOB_COST_ACTUAL WHERE JobId = @JobId
    ) vca
    OUTER APPLY (
        SELECT ISNULL(SUM(proj.fn_ToBase(pol.OrderedQty * pol.UnitPrice, po.ExchangeRate)), 0) AS PoTotal
        FROM proj.TBL_PURCHASE_ORDER po
        JOIN proj.TBL_PURCHASE_ORDER_LINE pol ON pol.PoId = po.PoId AND pol.IsActive = 1
        WHERE po.JobId = @JobId AND po.IsActive = 1
          AND po.Status NOT IN ('Draft','Cancelled','Rejected') AND po.ExpenseCategoryId IS NOT NULL
    ) po_t
    OUTER APPLY (
        SELECT ISNULL(SUM(il.Qty * il.UnitCost), 0) AS IssueTotal
        FROM proj.TBL_STOCK_ISSUE i
        JOIN proj.TBL_STOCK_ISSUE_LINE il ON il.IssueId = i.IssueId AND il.IsActive = 1
        WHERE i.JobId = @JobId AND i.IsActive = 1 AND i.Status = 'Confirmed' AND i.CostingType != 'EXC_COSTING'
    ) iss_t
    OUTER APPLY (
        SELECT ISNULL(SUM(rl.ReturnQty * rl.UnitCost), 0) AS ReturnTotal
        FROM   proj.TBL_STOCK_ISSUE_RETURN      r
        JOIN   proj.TBL_STOCK_ISSUE_RETURN_LINE rl ON rl.ReturnId = r.ReturnId
        JOIN   proj.TBL_STOCK_ISSUE             ri ON ri.IssueId  = r.IssueId
        WHERE  ri.JobId = @JobId AND r.IsActive = 1
          AND  r.Status IN ('Confirmed', 'Approved')
    ) ret_t
    OUTER APPLY (
        SELECT ISNULL(SUM(pva.AllocatedAmount * sh.JobShare), 0) AS CashOut
        FROM   proj.TBL_PAYMENT_VOUCHER_ALLOCATION pva
        JOIN   proj.TBL_PAYMENT_VOUCHER             pv ON pv.PvId = pva.PvId
        CROSS APPLY (
            SELECT CASE
                WHEN pva.PoId IS NOT NULL THEN
                    (SELECT CASE WHEN po3.JobId = @JobId THEN 1.0 ELSE 0 END
                     FROM proj.TBL_PURCHASE_ORDER po3
                     WHERE po3.PoId = pva.PoId)
                ELSE
                    (SELECT CASE WHEN totals.AllSum > 0
                                 THEN totals.JobSum * 1.0 / totals.AllSum
                                 ELSE 0 END
                     FROM (
                        SELECT
                            SUM(CASE WHEN po.JobId = @JobId THEN ISNULL(sil.LineTotal,0) ELSE 0 END) AS JobSum,
                            SUM(ISNULL(sil.LineTotal,0))                                              AS AllSum
                        FROM proj.TBL_SUPPLIER_INVOICE_LINE sil
                        LEFT JOIN proj.TBL_PURCHASE_ORDER_LINE pol ON pol.PoLineId = sil.PoLineId
                        LEFT JOIN proj.TBL_PURCHASE_ORDER       po ON po.PoId      = pol.PoId
                        WHERE sil.SupplierInvoiceId = pva.SupplierInvoiceId AND sil.IsActive = 1
                     ) totals)
            END AS JobShare
        ) sh
        WHERE  pva.IsActive = 1 AND pv.Status = 'Approved' AND pv.IsActive = 1
          AND  ISNULL(sh.JobShare, 0) > 0
    ) cout_t
    OUTER APPLY (
        SELECT ISNULL(SUM(Hours * NHRate + OvertimeHours * OTRate), 0) AS ManhourTotal
        FROM proj.TBL_MANHOUR WHERE JobId = @JobId AND Status = 'Approved' AND IsActive = 1
    ) mh_t
    OUTER APPLY (
        SELECT ISNULL(SUM(ISNULL(AmountInBaseCurrency, proj.fn_ToBase(ExpenseAmount, ExchangeRate))), 0) AS ExpenseTotal
        FROM proj.TBL_JOB_EXPENSE WHERE JobId = @JobId AND IsApproved = 1
    ) ex_t
    OUTER APPLY (
        -- 2026-12-03c service receipts entered by hand + service lines received on a GRN (no automatic receipt any more)
        SELECT ISNULL((SELECT SUM(l.TotalCost)
                       FROM proj.TBL_SRV_HEADER h
                       JOIN proj.TBL_SRV_LINE l ON l.SrvId = h.SrvId AND l.IsActive = 1
                       WHERE h.JobId = @JobId AND h.Status = 'Confirmed' AND h.IsActive = 1 AND h.GrnId IS NULL), 0)
             + ISNULL((SELECT SUM(proj.fn_ToBase((d.ReceivedQty - ISNULL(d.RejectedQty, 0)) * d.UnitPrice, ISNULL(g.ExchangeRate, 1)))
                       FROM proj.TBL_GRN_HEADER g
                       JOIN proj.TBL_GRN_DETAIL d ON d.GrnId = g.GrnId AND d.IsActive = 1 AND d.ItemId IS NOT NULL
                       WHERE g.JobId = @JobId AND g.IsActive = 1 AND g.Status = 'Received'
                         AND proj.fn_ItemKeepsStock(d.ItemId) = 0), 0) AS ServiceTotal
    ) srv_t
    WHERE jf.JobId = @JobId;

    -- RS3: Budget vs Actual
    SELECT
        b.JobBudgetId, b.CostCategoryId,
        ISNULL(cat.CategoryName, 'Category ' + CAST(b.CostCategoryId AS NVARCHAR)) AS CategoryName,
        b.Qty, b.UnitPrice,
        ISNULL(b.AmountInBaseCurrency, proj.fn_ToBase(b.BudgetedAmount, ISNULL(b.ExchangeRate,1))) / @Div AS BudgetedAmount,
        b.Notes, b.RvNo, b.IsApproved,
        ISNULL(a.ActualAmount, 0) / @Div AS ActualAmount,
        (ISNULL(b.AmountInBaseCurrency, proj.fn_ToBase(b.BudgetedAmount, ISNULL(b.ExchangeRate,1))) - ISNULL(a.ActualAmount, 0)) / @Div AS Variance
    FROM proj.TBL_JOB_BUDGET b
    LEFT JOIN proj.TBL_JOB_EXPENSE_CATEGORY cat ON cat.ExpenseCategoryId = b.CostCategoryId
    LEFT JOIN proj.VW_JOB_COST_ACTUAL a ON a.JobId = @JobId AND a.CostCategoryId = b.CostCategoryId
    WHERE b.JobId = @JobId AND b.IsCurrent = 1
    ORDER BY CategoryName;

    -- RS4: Engineers
    SELECT je.JobEngineerId, je.EngineerId, e.EngineerName,
           je.TeamId, t.TeamName, je.Role,
           je.AssignedDate, je.Completed, je.AssignedBy
    FROM proj.TBL_JOB_ENGINEER je
    LEFT JOIN proj.TBL_ENGINEER e ON e.EngineerId = je.EngineerId
    LEFT JOIN proj.TBL_TEAM     t ON t.TeamId     = je.TeamId
    WHERE je.JobId = @JobId
    ORDER BY je.AssignedDate;

    -- RS5: Manhour Summary
    SELECT
        SUM(Hours) AS TotalNHHours, SUM(OvertimeHours) AS TotalOTHours,
        SUM(Hours + OvertimeHours) AS TotalHours,
        SUM(Hours * NHRate + OvertimeHours * OTRate) AS TotalCost,
        SUM(CASE WHEN Site = 'Y' THEN Hours + OvertimeHours ELSE 0 END) AS SiteHours,
        SUM(CASE WHEN Site = 'Y' THEN Hours * NHRate + OvertimeHours * OTRate ELSE 0 END) AS SiteCost,
        SUM(CASE WHEN ISNULL(Site,'N') != 'Y' THEN Hours + OvertimeHours ELSE 0 END) AS NonSiteHours,
        SUM(CASE WHEN ISNULL(Site,'N') != 'Y' THEN Hours * NHRate + OvertimeHours * OTRate ELSE 0 END) AS NonSiteCost,
        SUM(CASE WHEN MType = 'M' THEN Hours + OvertimeHours ELSE 0 END) AS MechHours,
        SUM(CASE WHEN MType = 'M' THEN Hours * NHRate + OvertimeHours * OTRate ELSE 0 END) AS MechCost,
        SUM(CASE WHEN MType = 'E' THEN Hours + OvertimeHours ELSE 0 END) AS ElecHours,
        SUM(CASE WHEN MType = 'E' THEN Hours * NHRate + OvertimeHours * OTRate ELSE 0 END) AS ElecCost,
        MAX(ModifiedDate) AS LastUpdated
    FROM proj.TBL_MANHOUR
    WHERE JobId = @JobId AND Status = 'Approved' AND IsActive = 1;

    -- RS6: Manhour by Employee
    SELECT m.EmployeeId, emp.EmpCode, emp.EmployeeName,
           SUM(m.Hours) AS TotalNHHours, SUM(m.OvertimeHours) AS TotalOTHours,
           SUM(m.Hours + m.OvertimeHours) AS TotalHours,
           SUM(m.Hours * m.NHRate) AS NHCost, SUM(m.OvertimeHours * m.OTRate) AS OTCost,
           SUM(m.Hours * m.NHRate + m.OvertimeHours * m.OTRate) AS TotalCost
    FROM proj.TBL_MANHOUR m
    JOIN proj.TBL_EMPLOYEE emp ON emp.EmployeeId = m.EmployeeId
    WHERE m.JobId = @JobId AND m.Status = 'Approved' AND m.IsActive = 1
    GROUP BY m.EmployeeId, emp.EmpCode, emp.EmployeeName
    ORDER BY emp.EmployeeName;

    -- RS7: Purchase Orders
    SELECT po.PoId, po.PoNumber, po.PoDate, po.VendorName, po.Status,
           po.TotalAmount, cur.ShortName AS CurrencyCode, po.DeliveryDate,
           ISNULL(po.ExchangeRate, 1) AS ExchangeRate,
           po.ApprovedBy, po.ApprovedDate,
           po.ExpenseCategoryId,
           ISNULL(ec.CategoryName, 'Uncategorised') AS ExpenseCategoryName,
           ROUND(ISNULL(paid.PoPaid, 0) / NULLIF(ISNULL(po.ExchangeRate, 1), 0), 2) AS PaidAmount,
           po.TotalAmount - ROUND(ISNULL(paid.PoPaid, 0) / NULLIF(ISNULL(po.ExchangeRate, 1), 0), 2) AS BalanceAmount,
           proj.fn_ToBase(po.TotalAmount, po.ExchangeRate) / @Div                              AS TotalAmountBase,
           ISNULL(paid.PoPaid, 0) / @Div                                                       AS PaidAmountBase,
           (proj.fn_ToBase(po.TotalAmount, po.ExchangeRate) - ISNULL(paid.PoPaid, 0)) / @Div   AS BalanceAmountBase, ISNULL(lx.ExTax, 0) AS PoAmountExTax, proj.fn_ToBase(ISNULL(lx.ExTax, 0), po.ExchangeRate) / @Div AS PoAmountExTaxBase, ISNULL(ISNULL(lx.ExTax,0) / NULLIF(po.TotalAmount, 0), 1) AS ExTaxRatio, ROUND(ISNULL(paid.PoPaid, 0) / NULLIF(ISNULL(po.ExchangeRate, 1), 0), 2)   * ISNULL(ISNULL(lx.ExTax,0) / NULLIF(po.TotalAmount, 0), 1) AS PaidAmountExTax, ISNULL(lx.ExTax, 0) - ROUND(ISNULL(paid.PoPaid, 0) / NULLIF(ISNULL(po.ExchangeRate, 1), 0), 2)   * ISNULL(ISNULL(lx.ExTax,0) / NULLIF(po.TotalAmount, 0), 1) AS BalanceExTax, ISNULL(paid.PoPaid, 0) * ISNULL(ISNULL(lx.ExTax,0) / NULLIF(po.TotalAmount, 0), 1) / @Div AS PaidAmountExTaxBase, (proj.fn_ToBase(ISNULL(lx.ExTax, 0), po.ExchangeRate)    - ISNULL(paid.PoPaid, 0) * ISNULL(ISNULL(lx.ExTax,0) / NULLIF(po.TotalAmount, 0), 1)) / @Div AS BalanceExTaxBase
    FROM proj.TBL_PURCHASE_ORDER po
    LEFT JOIN proj.TBL_CURRENCY cur ON cur.CurrencyId = po.CurrencyId
    LEFT JOIN proj.TBL_JOB_EXPENSE_CATEGORY ec ON ec.ExpenseCategoryId = po.ExpenseCategoryId OUTER APPLY (SELECT SUM(pol.OrderedQty * pol.UnitPrice) AS ExTax FROM proj.TBL_PURCHASE_ORDER_LINE pol WHERE pol.PoId = po.PoId AND pol.IsActive = 1) lx
    OUTER APPLY (
        SELECT
            ISNULL((SELECT SUM(pva.AllocatedAmount)
                    FROM proj.TBL_PAYMENT_VOUCHER_ALLOCATION pva
                    JOIN proj.TBL_PAYMENT_VOUCHER pv ON pv.PvId = pva.PvId
                    WHERE pva.PoId = po.PoId AND pva.IsActive = 1
                      AND pv.Status = 'Approved' AND pv.IsActive = 1), 0)
          + ISNULL((SELECT SUM(sil.LineTotal / si_t.AllSum * pva.AllocatedAmount)
                    FROM proj.TBL_SUPPLIER_INVOICE_LINE       sil
                    JOIN proj.TBL_PURCHASE_ORDER_LINE         pol ON pol.PoLineId = sil.PoLineId AND pol.PoId = po.PoId
                    JOIN proj.TBL_PAYMENT_VOUCHER_ALLOCATION  pva ON pva.SupplierInvoiceId = sil.SupplierInvoiceId
                                                                  AND pva.IsActive = 1
                                                                  AND pva.PoId IS NULL
                    JOIN proj.TBL_PAYMENT_VOUCHER             pv  ON pv.PvId = pva.PvId AND pv.Status = 'Approved' AND pv.IsActive = 1
                    JOIN (
                        SELECT SupplierInvoiceId, SUM(ISNULL(LineTotal,0)) AS AllSum
                        FROM proj.TBL_SUPPLIER_INVOICE_LINE
                        WHERE IsActive = 1
                        GROUP BY SupplierInvoiceId
                    ) si_t ON si_t.SupplierInvoiceId = sil.SupplierInvoiceId
                    WHERE sil.IsActive = 1 AND si_t.AllSum > 0), 0) AS PoPaid
        FROM (SELECT 1 AS Dummy) d
    ) paid
    WHERE po.JobId = @JobId AND po.IsActive = 1
    ORDER BY ISNULL(ec.CategoryName, 'Uncategorised'), po.PoDate DESC;

    -- RS8: Stock Issues
    SELECT si.IssueId, si.IssueNo, si.IssueDate, si.Status, si.IssuedTo, si.Notes,
           si.CostingType, COUNT(sil.IssueLineId) AS LineCount,
           ISNULL(SUM(sil.Qty * sil.UnitCost), 0) AS TotalCost,
           (SELECT ShortName FROM proj.TBL_CURRENCY WHERE IsBaseCurrency = 1) AS CurrencyCode
    FROM proj.TBL_STOCK_ISSUE si
    LEFT JOIN proj.TBL_STOCK_ISSUE_LINE sil ON sil.IssueId = si.IssueId AND sil.IsActive = 1
    WHERE si.JobId = @JobId AND si.IsActive = 1
      AND ISNULL(si.CostingType, 'INC_COSTING') <> 'EXC_COSTING'
    GROUP BY si.IssueId, si.IssueNo, si.IssueDate, si.Status, si.IssuedTo, si.Notes, si.CostingType
    ORDER BY si.IssueDate DESC;

    -- RS8b: Issue Returns
    SELECT r.ReturnId, r.ReturnNo, r.ReturnDate, r.Status, r.ReturnedBy, r.Notes,
           i.IssueNo, i.IssueId, i.CostingType,
           COUNT(rl.ReturnLineId) AS LineCount,
           ISNULL(SUM(rl.ReturnQty * rl.UnitCost), 0) AS TotalCost,
           (SELECT ShortName FROM proj.TBL_CURRENCY WHERE IsBaseCurrency = 1) AS CurrencyCode
    FROM proj.TBL_STOCK_ISSUE_RETURN r
    JOIN proj.TBL_STOCK_ISSUE        i  ON i.IssueId = r.IssueId
    LEFT JOIN proj.TBL_STOCK_ISSUE_RETURN_LINE rl ON rl.ReturnId = r.ReturnId
    WHERE i.JobId = @JobId AND r.IsActive = 1
    GROUP BY r.ReturnId, r.ReturnNo, r.ReturnDate, r.Status, r.ReturnedBy, r.Notes,
             i.IssueNo, i.IssueId, i.CostingType
    ORDER BY r.ReturnDate DESC;

    -- RS9: Invoices (main job)
    SELECT inv.InvoiceId, inv.InvoiceNo, inv.InvoiceDate, inv.DueDate,
           inv.SubTotal, inv.TaxAmount, inv.TotalAmount, inv.Status, inv.LpoNo,
           ISNULL(inv.ExchangeRate, 1) AS ExchangeRate,
           proj.fn_ToBase(inv.TotalAmount, inv.ExchangeRate) AS AmountInBaseCurrency,
           cur.ShortName AS CurrencyCode,
           ISNULL((SELECT SUM(rva.AllocatedAmount) / NULLIF(inv.ExchangeRate, 0)
                   FROM proj.TBL_RECEIPT_VOUCHER_ALLOCATION rva
                   JOIN proj.TBL_RECEIPT_VOUCHER rv2 ON rv2.RvId = rva.RvId
                   WHERE rva.InvoiceId = inv.InvoiceId AND rva.IsActive = 1
                     AND rv2.Status = 'Approved' AND rv2.IsActive = 1), 0) AS ReceivedAmount,
           ISNULL((SELECT SUM(cna.AllocatedAmount) / NULLIF(inv.ExchangeRate, 0)
                   FROM proj.TBL_CREDIT_NOTE_ALLOCATION cna
                   JOIN proj.TBL_CREDIT_NOTE cn ON cn.CnId = cna.CnId
                   WHERE cna.InvoiceId = inv.InvoiceId AND cna.IsActive = 1
                     AND cn.Status = 'Approved' AND cn.IsActive = 1), 0) AS CnAmount
    FROM proj.TBL_INVOICE inv
    LEFT JOIN proj.TBL_CURRENCY cur ON cur.CurrencyId = inv.CurrencyId
    WHERE inv.JobId = @JobId AND inv.IsActive = 1
    ORDER BY inv.InvoiceDate DESC;

    -- RS9b: Child Job Invoices
    SELECT inv.InvoiceId, inv.InvoiceNo, inv.InvoiceDate, inv.DueDate,
           inv.SubTotal, inv.TaxAmount, inv.TotalAmount, inv.Status,
           ISNULL(inv.ExchangeRate, 1) AS ExchangeRate,
           proj.fn_ToBase(inv.TotalAmount, inv.ExchangeRate) AS AmountInBaseCurrency,
           inv.JobId AS ChildJobId,
           cj.ProjectName AS ChildProjectName,
           cur.ShortName AS CurrencyCode,
           ISNULL((SELECT SUM(rva.AllocatedAmount) / NULLIF(inv.ExchangeRate, 0)
                   FROM proj.TBL_RECEIPT_VOUCHER_ALLOCATION rva
                   JOIN proj.TBL_RECEIPT_VOUCHER rv2 ON rv2.RvId = rva.RvId
                   WHERE rva.InvoiceId = inv.InvoiceId AND rva.IsActive = 1
                     AND rv2.Status = 'Approved' AND rv2.IsActive = 1), 0) AS ReceivedAmount,
           ISNULL((SELECT SUM(cna.AllocatedAmount) / NULLIF(inv.ExchangeRate, 0)
                   FROM proj.TBL_CREDIT_NOTE_ALLOCATION cna
                   JOIN proj.TBL_CREDIT_NOTE cn ON cn.CnId = cna.CnId
                   WHERE cna.InvoiceId = inv.InvoiceId AND cna.IsActive = 1
                     AND cn.Status = 'Approved' AND cn.IsActive = 1), 0) AS CnAmount
    FROM proj.TBL_INVOICE inv
    JOIN proj.TBL_JOB cj ON cj.JobId = inv.JobId
    LEFT JOIN proj.TBL_CURRENCY cur ON cur.CurrencyId = inv.CurrencyId
    WHERE cj.ParentJobId = @JobId AND inv.IsActive = 1
    ORDER BY inv.InvoiceDate DESC;

    -- RS9c: Delivery Notes
    SELECT d.DeliveryId, d.DeliveryNo, d.DeliveryDate, d.Status,
           d.Consignee, d.ConsigneeLpoNo, d.ConsigneeLpoDate,
           d.VehicleNo, d.DeliveredBy, d.DeliveredByDate,
           d.InvoiceId, inv.InvoiceNo, d.Notes
    FROM proj.TBL_DELIVERY d
    LEFT JOIN proj.TBL_INVOICE inv ON inv.InvoiceId = d.InvoiceId
    WHERE d.JobId = @JobId AND d.IsActive = 1
    ORDER BY d.DeliveryDate DESC;

    -- RS10: Expenses
    SELECT ex.ExpenseId, ex.ExpenseCategoryId, ec.CategoryName AS ExpenseCategoryName,
           ex.ExpenseDescription, ex.ExpenseDate, ex.ExpenseAmount,
           cur.ShortName AS CurrencyCode, ex.ExchangeRate, ex.AmountInBaseCurrency,
           ex.ReferenceNo, ex.Remarks, ex.IsApproved, ex.ApprovedBy, ex.ApprovedDate, ex.CreatedBy
    FROM proj.TBL_JOB_EXPENSE ex
    LEFT JOIN proj.TBL_JOB_EXPENSE_CATEGORY ec ON ec.ExpenseCategoryId = ex.ExpenseCategoryId
    LEFT JOIN proj.TBL_CURRENCY cur ON cur.CurrencyId = ex.CurrencyId
    WHERE ex.JobId = @JobId
    ORDER BY ex.ExpenseDate DESC;

    -- RS11: Audit Trail
    SELECT au.AuditId, au.Action, au.Section, au.OldValue, au.NewValue,
           au.Remarks, au.CreatedBy, au.CreatedDate
    FROM proj.TBL_JOB_AUDIT au
    WHERE au.JobId = @JobId
    ORDER BY au.CreatedDate DESC;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 35)
    PRINT 'Patch 0035 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_ChangeGRNStatus')) NOT LIKE N'%EXEC proj.sp_CreateSrvFromGrn%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_GetJobOverview')) LIKE N'%2026-12-03c%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (35, N'0035_no_automatic_service_receipt.sql', N'A service line on a GRN no longer creates an automatic Service Receipt; the GRN is the one receipt document.');
    PRINT 'Patch 0035 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0035 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
