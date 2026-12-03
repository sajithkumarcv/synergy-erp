/* 0036_service_receipt_services_only.sql
   Service Receipt lines take service items only; a PO line cannot be received beyond its ordered quantity by GRN and Service Receipt together.
   Companies: India, UAE.  Source: 2026-12-03d_service_receipt_services_only.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0036 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 36)
BEGIN
    PRINT 'Patch 0036 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-03d  A Service Receipt line takes service items only; goods are received on a GRN.
--
-- Fault: the Service Receipt screen lists only the PO's service lines, but the database did not check the item type,
--        so an import or a direct call could put a goods item on a Service Receipt. A Service Receipt adds no stock,
--        so that item would never reach the store.
-- Fix:   1 a new or changed Service Receipt line whose item type is kept in stock (TBL_ITEM_TYPE.IsStockable = 1)
--          is refused. Lines without an item (free text) and existing lines are not touched.
--        2 found in the test of 03 Dec: a GRN could still receive a PO line already confirmed on a Service Receipt
--          (PO showed 2 received of 1 ordered). sp_SetGRNLine now counts Service Receipt quantities as received,
--          and sp_ChangeGRNStatus refuses to receive a line beyond its ordered quantity.
SET NOCOUNT ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_SrvLine_ServiceOnly ON proj.TBL_SRV_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is a ', t.TypeName,
                               N' item and is kept in stock, so it is received on a GRN (Procurement > GRN), not on a Service Receipt.')
    FROM inserted n
    LEFT JOIN deleted o ON o.SrvLineId = n.SrvLineId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND ISNULL(t.IsStockable, 0) = 1
    WHERE n.IsActive = 1
      AND (o.SrvLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0));
    IF @Msg IS NOT NULL THROW 51000, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_SetGRNLine
    @GrnDetailId     INT            = 0,
    @GrnId           INT,
    @PoLineId        INT            = NULL,
    @PrLineId        INT            = NULL,
    @ItemId          INT            = NULL,
    @ItemCode        NVARCHAR(50)   = NULL,
    @ItemDesc        NVARCHAR(300)  = NULL,
    @OrderedQty      DECIMAL(18,4)  = 0,
    @ReceivedQty     DECIMAL(18,4)  = 0,
    @RejectedQty     DECIMAL(18,4)  = 0,
    @UomId           INT            = NULL,
    @UomName         NVARCHAR(50)   = NULL,
    @UnitPrice       DECIMAL(18,4)  = 0,
    @TaxPct          DECIMAL(5,2)   = 0,
    @BatchNo         NVARCHAR(100)  = NULL,
    @SerialNo        NVARCHAR(100)  = NULL,
    @ExpiryDate      DATE           = NULL,
    @StorageLocation NVARCHAR(100)  = NULL,
    @BinLocation     NVARCHAR(50)   = NULL,
    @QcStatus        NVARCHAR(30)   = NULL,
    @QcRemarks       NVARCHAR(300)  = NULL,
    @Remarks         NVARCHAR(300)  = NULL,
    @CreatedBy       NVARCHAR(100)  = NULL,
    @ModifiedBy      NVARCHAR(100)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @ParentJobId NVARCHAR(50) = (SELECT JobId FROM proj.TBL_GRN_HEADER WHERE GrnId = @GrnId);
    IF @ParentJobId IS NOT NULL EXEC proj.sp_AssertJobOpen @ParentJobId;
    IF @ParentJobId IS NOT NULL EXEC proj.sp_AssertBudgetApproved @ParentJobId, N'GRN';

    IF NULLIF(@GrnId, 0) IS NULL BEGIN RAISERROR('GrnId is required.', 16, 1); RETURN; END

    DECLARE @GrnStatus NVARCHAR(30);
    SELECT @GrnStatus = Status FROM proj.TBL_GRN_HEADER WHERE GrnId = @GrnId AND IsActive = 1;
    IF @GrnStatus IS NULL BEGIN RAISERROR('GRN not found or is inactive.', 16, 1); RETURN; END
    IF @GrnStatus <> 'Draft'
    BEGIN
        DECLARE @GsMsg NVARCHAR(200) = 'GRN lines can only be added or edited when the GRN is in Draft status. Current status: ' + @GrnStatus;
        RAISERROR(@GsMsg, 16, 1); RETURN;
    END

    IF @GrnDetailId IS NULL OR @GrnDetailId <= 0
    BEGIN
        IF NULLIF(@CreatedBy, '') IS NULL BEGIN RAISERROR('CreatedBy is required.', 16, 1); RETURN; END
    END

    -- ── PO status guard (INSERT only) ────────────────────────────────────
    IF (@GrnDetailId IS NULL OR @GrnDetailId <= 0) AND NULLIF(@PoLineId, 0) IS NOT NULL
    BEGIN
        DECLARE @LinePoStatus NVARCHAR(30);
        SELECT @LinePoStatus = po.Status
        FROM proj.TBL_PURCHASE_ORDER_LINE pol
        JOIN proj.TBL_PURCHASE_ORDER      po ON po.PoId = pol.PoId
        WHERE pol.PoLineId = @PoLineId AND po.IsActive = 1;

        IF @LinePoStatus = 'Hold'
        BEGIN RAISERROR('Cannot add a GRN line — the linked Purchase Order is currently on hold. Release the hold first.', 16, 1); RETURN; END

        IF @LinePoStatus = 'Closed'
        BEGIN RAISERROR('Cannot add a GRN line — the linked Purchase Order is closed.', 16, 1); RETURN; END

        IF @LinePoStatus = 'Cancelled'
        BEGIN RAISERROR('Cannot add a GRN line — the linked Purchase Order is cancelled.', 16, 1); RETURN; END
    END

    IF NULLIF(@PoLineId, 0) IS NOT NULL
    BEGIN
        DECLARE @PoOrderedQty    DECIMAL(18,4);
        DECLARE @AlreadyReceived DECIMAL(18,4);

        SELECT @PoOrderedQty = OrderedQty
        FROM   proj.TBL_PURCHASE_ORDER_LINE WHERE PoLineId = @PoLineId;

        SELECT @AlreadyReceived = ISNULL(SUM(d.ReceivedQty), 0)
        FROM   proj.TBL_GRN_DETAIL d
        JOIN   proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId AND h.IsActive = 1
        WHERE  d.PoLineId    = @PoLineId
          AND  d.IsActive    = 1
          AND  h.Status      <> 'Cancelled'
          AND  d.GrnDetailId <> ISNULL(NULLIF(@GrnDetailId, 0), -1);
        -- 2026-12-03d quantity already confirmed on a Service Receipt counts as received too
        SET @AlreadyReceived = @AlreadyReceived + ISNULL((SELECT SUM(sl.CompletedQty)
                                   FROM proj.TBL_SRV_LINE sl JOIN proj.TBL_SRV_HEADER sh ON sh.SrvId = sl.SrvId
                                   WHERE sl.PoLineId = @PoLineId AND sl.IsActive = 1 AND sh.IsActive = 1
                                     AND sh.Status = 'Confirmed' AND sh.GrnId IS NULL), 0);

        IF @ReceivedQty > (@PoOrderedQty - @AlreadyReceived)
        BEGIN
            DECLARE @MaxAllowed NVARCHAR(30) = CAST((@PoOrderedQty - @AlreadyReceived) AS NVARCHAR(30));
            RAISERROR(N'Received qty exceeds the remaining ordered qty for this PO line. Maximum allowed: %s', 16, 1, @MaxAllowed);
            RETURN;
        END
    END

    -- 2026-11-14f GRN price always equals the PO line price
    DECLARE @PoLineForPrice INT = NULLIF(@PoLineId, 0), @PoLinePrice DECIMAL(18,4) = NULL;
    IF ISNULL(@GrnDetailId, 0) > 0
        SELECT @PoLineForPrice = ISNULL(PoLineId, @PoLineForPrice) FROM proj.TBL_GRN_DETAIL WHERE GrnDetailId = @GrnDetailId;
    IF @PoLineForPrice IS NOT NULL
        SELECT @PoLinePrice = UnitPrice FROM proj.TBL_PURCHASE_ORDER_LINE WHERE PoLineId = @PoLineForPrice AND IsActive = 1;
    IF @PoLinePrice IS NOT NULL SET @UnitPrice = @PoLinePrice;

    IF @GrnDetailId IS NULL OR @GrnDetailId <= 0
    BEGIN
        DECLARE @LineNum INT;
        SELECT @LineNum = ISNULL(MAX(LineNum), 0) + 1
        FROM   proj.TBL_GRN_DETAIL WHERE GrnId = @GrnId AND IsActive = 1;

        INSERT INTO proj.TBL_GRN_DETAIL (
            GrnId, LineNum, PoLineId, PrLineId, ItemId, ItemCode, ItemDesc,
            OrderedQty, ReceivedQty, RejectedQty, UomId, UomName,
            UnitPrice, TaxPct,
            BatchNo, SerialNo, ExpiryDate,
            StorageLocation, BinLocation,
            QcStatus, QcRemarks, Remarks, CreatedBy
        ) VALUES (
            @GrnId, @LineNum, NULLIF(@PoLineId,0), NULLIF(@PrLineId,0),
            NULLIF(@ItemId,0), @ItemCode, @ItemDesc,
            ISNULL(@OrderedQty,0), ISNULL(@ReceivedQty,0), ISNULL(@RejectedQty,0),
            NULLIF(@UomId,0), @UomName,
            ISNULL(@UnitPrice,0), ISNULL(@TaxPct,0),
            @BatchNo, @SerialNo, @ExpiryDate,
            @StorageLocation, @BinLocation,
            @QcStatus, @QcRemarks, @Remarks, @CreatedBy
        );

        SELECT CAST(SCOPE_IDENTITY() AS NVARCHAR(20));
    END
    ELSE
    BEGIN
        UPDATE proj.TBL_GRN_DETAIL SET
            OrderedQty      = ISNULL(@OrderedQty,      OrderedQty),
            ReceivedQty     = ISNULL(@ReceivedQty,     ReceivedQty),
            RejectedQty     = ISNULL(@RejectedQty,     RejectedQty),
            UomId           = NULLIF(@UomId, 0),
            UomName         = @UomName,
            UnitPrice       = ISNULL(@UnitPrice,       UnitPrice),
            TaxPct          = ISNULL(@TaxPct,          TaxPct),
            BatchNo         = @BatchNo,
            SerialNo        = @SerialNo,
            ExpiryDate      = @ExpiryDate,
            StorageLocation = @StorageLocation,
            BinLocation     = @BinLocation,
            QcStatus        = @QcStatus,
            QcRemarks       = @QcRemarks,
            Remarks         = @Remarks,
            ModifiedBy      = @ModifiedBy,
            ModifiedDate    = GETDATE()
        WHERE GrnDetailId = @GrnDetailId;

        SELECT CAST(@GrnDetailId AS NVARCHAR(20));
    END
END;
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

            -- 2026-12-03d a PO line cannot be received beyond its ordered quantity (other GRNs and Service Receipts count)
            DECLARE @OverMsg NVARCHAR(400);
            SELECT TOP 1 @OverMsg = CONCAT(N'Cannot receive: ', pol.ItemCode, N' would be received ', CAST(CAST(ISNULL(pol.ReceivedQty,0) + agg.Qty AS DECIMAL(18,2)) AS NVARCHAR(30)),
                                           N' of ', CAST(CAST(pol.OrderedQty AS DECIMAL(18,2)) AS NVARCHAR(30)), N' ordered. Already received ',
                                           CAST(CAST(ISNULL(pol.ReceivedQty,0) AS DECIMAL(18,2)) AS NVARCHAR(30)), N' (GRNs and Service Receipts). Reduce the quantity on this GRN.')
            FROM proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN (SELECT d.PoLineId, SUM(d.ReceivedQty - ISNULL(d.RejectedQty,0)) AS Qty
                  FROM proj.TBL_GRN_DETAIL d WHERE d.GrnId=@GrnId AND d.IsActive=1 AND d.PoLineId IS NOT NULL
                  GROUP BY d.PoLineId) agg ON agg.PoLineId = pol.PoLineId
            WHERE ISNULL(pol.ReceivedQty,0) + agg.Qty > pol.OrderedQty;
            IF @OverMsg IS NOT NULL BEGIN ROLLBACK; RAISERROR(@OverMsg, 16, 1); RETURN; END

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
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 36)
    PRINT 'Patch 0036 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.TR_SrvLine_ServiceOnly') IS NOT NULL AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_ChangeGRNStatus')) LIKE N'%2026-12-03d%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SetGRNLine')) LIKE N'%2026-12-03d%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (36, N'0036_service_receipt_services_only.sql', N'Service Receipt lines take service items only; a PO line cannot be received beyond its ordered quantity by GRN and Service Receipt together.');
    PRINT 'Patch 0036 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0036 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
