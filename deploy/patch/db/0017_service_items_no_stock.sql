/* 0017_service_items_no_stock.sql
   Service items are received without stock; the GRN creates their service receipt.
   Companies: India, UAE.  Source: 2026-12-01e_service_items_no_stock.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0017 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 17)
BEGIN
    PRINT 'Patch 0017 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-01e  Service items are received without stock; the GRN creates their service receipt.
--
-- Fault: GRN added every received item to stock, whatever its type, so service and subcontract work sat in inventory.
-- Fix:   an item whose type does not keep stock (Service, Subcontract, Labour, Hire, Overhead, Commission):
--        - GRN receive: PO quantity updated, no stock; a confirmed Service Receipt is created and linked to the GRN
--        - GRN cancel / unregister: the linked Service Receipt is cancelled with it
--        - return to vendor and price change: no stock movement for such lines
--        - the linked receipt cannot be cancelled by itself and is not offered again for supplier invoicing
--        - a manual Service Receipt cannot receive more than is left on the PO
--        - any other way of adding such an item to stock is refused
--        Item type may be corrected from service to goods at any time; goods to service only without stock.
-- Existing service stock is not changed here (see the data correction patch).
-- Order: SYNERP first, then each company database. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
IF COL_LENGTH('proj.TBL_SRV_HEADER', 'GrnId') IS NULL
    ALTER TABLE proj.TBL_SRV_HEADER ADD GrnId INT NULL;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER FUNCTION proj.fn_ItemKeepsStock (@ItemId INT)
RETURNS BIT
AS
BEGIN
    -- 0 only when the item's type says it keeps no stock
    RETURN CASE WHEN EXISTS (SELECT 1 FROM proj.TBL_ITEM i JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId
                             WHERE i.ItemId = @ItemId AND ISNULL(t.IsStockable, 0) = 0) THEN 0 ELSE 1 END;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER FUNCTION proj.fn_GrnLineStocked (@GrnId INT, @ItemId INT)
RETURNS BIT
AS
BEGIN
    -- 1 when this GRN put the item into stock and that stock has not been taken out as service stock
    RETURN CASE WHEN EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER WHERE TransType = 'GRN' AND RefId = @GrnId AND ItemId = @ItemId)
                 AND NOT EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER WHERE ItemId = @ItemId AND TransType = 'SVC-CORR')
                THEN 1 ELSE 0 END;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_CreateSrvFromGrn
    @GrnId INT,
    @By    NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM proj.TBL_SRV_HEADER WHERE GrnId = @GrnId AND IsActive = 1 AND Status <> 'Cancelled') RETURN;

    -- service lines of this GRN that did not go into stock
    DECLARE @L TABLE (LineNum INT IDENTITY(1,1), PoLineId INT, ItemId INT, ItemCode NVARCHAR(50), ItemDesc NVARCHAR(300),
                      Qty DECIMAL(18,4), UomId INT, UomName NVARCHAR(50), UnitCost DECIMAL(18,4));
    INSERT INTO @L (PoLineId, ItemId, ItemCode, ItemDesc, Qty, UomId, UomName, UnitCost)
    SELECT d.PoLineId, d.ItemId, d.ItemCode, ISNULL(NULLIF(d.ItemDesc, ''), d.ItemCode),
           d.ReceivedQty - ISNULL(d.RejectedQty, 0), d.UomId, d.UomName, d.UnitPrice
    FROM proj.TBL_GRN_DETAIL d
    WHERE d.GrnId = @GrnId AND d.IsActive = 1 AND d.ItemId IS NOT NULL
      AND d.ReceivedQty - ISNULL(d.RejectedQty, 0) > 0
      AND proj.fn_ItemKeepsStock(d.ItemId) = 0
      AND proj.fn_GrnLineStocked(d.GrnId, d.ItemId) = 0
    ORDER BY d.LineNum;
    IF NOT EXISTS (SELECT 1 FROM @L) RETURN;

    DECLARE @No TABLE (DocNumber NVARCHAR(50), NewSeries INT);
    INSERT INTO @No EXEC proj.sp_GetNextDocNumber 'SRV';

    INSERT INTO proj.TBL_SRV_HEADER (SrvNo, SrvDate, PoId, PoNumber, JobId, SupplierName, Notes, Status, CreatedBy, GrnId)
    SELECT (SELECT TOP 1 DocNumber FROM @No), ISNULL(g.ReceivedDate, g.GrnDate), g.PoId, p.PoNumber, NULLIF(g.JobId, ''),
           s.SupplierName, CONCAT(N'Created from GRN ', g.GrnNumber), 'Confirmed', @By, g.GrnId
    FROM proj.TBL_GRN_HEADER g
    LEFT JOIN proj.TBL_PURCHASE_ORDER p ON p.PoId = g.PoId
    LEFT JOIN proj.TBL_SUPPLIER s ON s.SupplierId = g.SupplierId
    WHERE g.GrnId = @GrnId;
    DECLARE @SrvId INT = SCOPE_IDENTITY();

    INSERT INTO proj.TBL_SRV_LINE (SrvId, LineNum, PoLineId, ItemId, ItemCode, ItemDesc, CompletedQty, UomId, UomName, UnitCost, CreatedBy)
    SELECT @SrvId, LineNum, PoLineId, ItemId, ItemCode, ItemDesc, Qty, UomId, UomName, UnitCost, @By FROM @L;
END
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

            -- 2026-12-01e service lines: automatic service receipt (the PO quantity is already counted above)
            EXEC proj.sp_CreateSrvFromGrn @GrnId, @ChangedBy;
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
CREATE OR ALTER PROCEDURE proj.sp_CancelGRN
    @GrnId        INT,
    @CancelledBy  NVARCHAR(100),
    @Reason       NVARCHAR(1000),
    @PasswordHash NVARCHAR(500)
AS
BEGIN
    SET NOCOUNT ON;

    IF LTRIM(RTRIM(ISNULL(@Reason, ''))) = ''
        BEGIN RAISERROR('A cancellation reason is required.', 16, 1); RETURN; END

    IF NOT EXISTS (
        SELECT 1 FROM proj.TBL_USERS
        WHERE UserName = @CancelledBy AND PasswordHash = @PasswordHash AND IsActive = 1
    )
        BEGIN RAISERROR('Incorrect password. Cancellation not authorised.', 16, 1); RETURN; END

    DECLARE @CurrentStatus NVARCHAR(30), @GrnNumber NVARCHAR(50),
            @GrnDate DATE, @ReceivedDate DATE, @JobId NVARCHAR(50),
            @PoId INT, @SupplierId INT;

    SELECT @CurrentStatus = g.Status,  @GrnNumber   = g.GrnNumber,
           @GrnDate       = g.GrnDate, @ReceivedDate = g.ReceivedDate,
           @JobId         = g.JobId,   @PoId         = g.PoId,
           @SupplierId    = g.SupplierId
    FROM   proj.TBL_GRN_HEADER g
    WHERE  g.GrnId = @GrnId AND g.IsActive = 1;

    IF @CurrentStatus IS NULL  BEGIN RAISERROR('GRN not found.', 16, 1); RETURN; END
    IF @CurrentStatus = 'Cancelled' BEGIN RAISERROR('This GRN is already cancelled.', 16, 1); RETURN; END
    IF @CurrentStatus NOT IN ('Draft', 'Received')
        BEGIN RAISERROR('Only Draft or Received GRNs can be cancelled.', 16, 1); RETURN; END

    BEGIN TRANSACTION;
    BEGIN TRY

        IF @CurrentStatus = 'Received'
        BEGIN
            -- Reverse PO line ReceivedQty
            UPDATE pol
            SET    pol.ReceivedQty  = CASE WHEN ISNULL(pol.ReceivedQty,0) - agg.Qty < 0 THEN 0
                       ELSE ISNULL(pol.ReceivedQty,0) - agg.Qty END,
                   pol.ModifiedBy   = @CancelledBy,
                   pol.ModifiedDate = GETDATE()
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   (SELECT d.PoLineId, SUM(d.ReceivedQty - ISNULL(d.RejectedQty,0)) AS Qty
                    FROM proj.TBL_GRN_DETAIL d
                    WHERE d.GrnId = @GrnId AND d.IsActive = 1 AND d.PoLineId IS NOT NULL
                    GROUP BY d.PoLineId) agg ON agg.PoLineId = pol.PoLineId;

            -- Revert PO line LineStatus
            UPDATE pol
            SET    pol.LineStatus = CASE
                       WHEN pol.ReceivedQty >= pol.OrderedQty THEN 'Received'
                       WHEN pol.ReceivedQty  > 0              THEN 'Partial'
                       ELSE 'Open'
                   END,
                   pol.ModifiedBy   = @CancelledBy,
                   pol.ModifiedDate = GETDATE()
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   proj.TBL_GRN_DETAIL d ON d.PoLineId = pol.PoLineId
            WHERE  d.GrnId = @GrnId AND d.IsActive = 1 AND d.PoLineId IS NOT NULL
              AND  pol.LineStatus NOT IN ('Closed', 'Cancelled');

            -- Revert PO header status
            IF NULLIF(@PoId, 0) IS NOT NULL
            BEGIN
                UPDATE po
                SET    po.Status = CASE
                           WHEN EXISTS (
                               SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE
                               WHERE PoId = @PoId AND IsActive = 1 AND ReceivedQty > 0
                           ) THEN 'Partial'
                           ELSE 'Approved'
                       END,
                       po.ModifiedBy   = @CancelledBy,
                       po.ModifiedDate = GETDATE()
                FROM   proj.TBL_PURCHASE_ORDER po
                WHERE  po.PoId = @PoId AND po.Status NOT IN ('Cancelled', 'Closed', 'Draft');
            END

            -- Reverse BOM received qty + recalculate BomStatus
            -- BOM received qty is derived by PROJ.sp_RecalcBomReceivedQtyForGrn at the end of this
            -- procedure (2026-09-27). The old one-to-many delta block here was redundant.

            -- Reverse stock balance & create reversal ledger entries
            -- 2026-11-14g take this GRN's revaluation out of stock first
            EXEC proj.sp_ReverseGrnRevaluation @GrnId, @CancelledBy;

            DECLARE @RItemId INT, @RQtyIn DECIMAL(18,4), @RUnitCost DECIMAL(18,4),
                    @RIsJobStock BIT, @RJobId NVARCHAR(50);

            DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
                SELECT ItemId, QtyIn, UnitCost, IsJobStock, JobId
                FROM   proj.TBL_STOCK_LEDGER
                WHERE  TransType = 'GRN' AND RefId = @GrnId AND QtyIn > 0
                  AND  ItemId NOT IN (SELECT c.ItemId FROM proj.TBL_STOCK_LEDGER c WHERE c.TransType = 'SVC-CORR');   -- 2026-12-01e already taken out

            OPEN cur;
            FETCH NEXT FROM cur INTO @RItemId, @RQtyIn, @RUnitCost, @RIsJobStock, @RJobId;
            WHILE @@FETCH_STATUS = 0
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
                SET    QtyOnHand   = CASE WHEN ISNULL(QtyOnHand,0) - @RQtyIn < 0 THEN 0 ELSE ISNULL(QtyOnHand,0) - @RQtyIn END,
                       QtyJobStock = CASE WHEN @RIsJobStock = 1
                                          THEN CASE WHEN ISNULL(QtyJobStock,0) - @RQtyIn < 0 THEN 0 ELSE ISNULL(QtyJobStock,0) - @RQtyIn END
                                          ELSE QtyJobStock END,
                       UpdatedDate = GETDATE()
                WHERE  ItemId = @RItemId;

                INSERT INTO proj.TBL_STOCK_LEDGER
                    (ItemId, TransDate, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, IsJobStock, JobId, CreatedBy)
                VALUES
                    (@RItemId, GETDATE(), 'GRN-REV', @GrnId, @GrnNumber, 0, @RQtyIn, @RUnitCost, @RIsJobStock, @RJobId, @CancelledBy);

                FETCH NEXT FROM cur INTO @RItemId, @RQtyIn, @RUnitCost, @RIsJobStock, @RJobId;
            END
            CLOSE cur; DEALLOCATE cur;

            -- 2026-12-01e the automatic service receipt goes with the GRN
            UPDATE proj.TBL_SRV_HEADER SET Status = 'Cancelled', ModifiedBy = @CancelledBy, ModifiedDate = GETDATE()
            WHERE  GrnId = @GrnId AND Status <> 'Cancelled';

            UPDATE proj.TBL_STOCK_RECEIPT
            SET    IsActive = 0, Status = 'Cancelled',
                   ModifiedBy = @CancelledBy, ModifiedDate = GETDATE()
            WHERE  GrnId = @GrnId AND IsActive = 1;

            UPDATE rl
            SET    rl.IsActive = 0, rl.ModifiedBy = @CancelledBy, rl.ModifiedDate = GETDATE()
            FROM   proj.TBL_STOCK_RECEIPT_LINE rl
            JOIN   proj.TBL_STOCK_RECEIPT r ON r.ReceiptId = rl.ReceiptId
            WHERE  r.GrnId = @GrnId;
        END

        UPDATE proj.TBL_GRN_HEADER
        SET    Status       = 'Cancelled',
               Remarks      = CASE
                                  WHEN NULLIF(LTRIM(RTRIM(Remarks)), '') IS NULL
                                  THEN 'Cancelled: ' + @Reason
                                  ELSE Remarks + ' | Cancelled: ' + @Reason
                              END,
               ModifiedBy   = @CancelledBy,
               ModifiedDate = GETDATE()
        WHERE  GrnId = @GrnId AND IsActive = 1;

        -- 2026-09-27: see sp_ChangeGRNStatus - recompute instead of trusting the delta.
        EXEC PROJ.sp_RecalcBomReceivedQtyForGrn @GrnId, @CancelledBy;

        COMMIT;
        SELECT CAST(@GrnId AS NVARCHAR(20));
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_UnregisterGRN
    @GrnId        INT,
    @CancelledBy  NVARCHAR(100),
    @CancelReason NVARCHAR(500)
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRANSACTION;

    BEGIN TRY
        DECLARE @Status       NVARCHAR(30),
                @InvoiceNo    NVARCHAR(100),
                @GrnNumber    NVARCHAR(50),
                @PoId         INT,
                @GrnDate      DATE,
                @ReceivedDate DATE;

        SELECT @Status       = Status,
               @InvoiceNo    = InvoiceNo,
               @GrnNumber    = GrnNumber,
               @PoId         = PoId,
               @GrnDate      = GrnDate,
               @ReceivedDate = ReceivedDate
        FROM   proj.TBL_GRN_HEADER
        WHERE  GrnId = @GrnId AND IsActive = 1;

        IF @Status IS NULL
            RAISERROR('GRN not found.', 16, 1);
        IF @Status = 'Cancelled'
            RAISERROR('This GRN has already been cancelled.', 16, 1);
        IF @Status <> 'Received'
            RAISERROR('Only GRNs in Received status can be unregistered.', 16, 1);
        IF @InvoiceNo IS NOT NULL AND @InvoiceNo <> ''
            RAISERROR('Cannot unregister: an invoice has been recorded against this GRN.', 16, 1);

        DECLARE @RefDate DATE = ISNULL(@ReceivedDate, @GrnDate);

        -- Guard 1: reversal must not cause negative stock.
        -- Reverse qty is in GRN UOM; stock balance is in base UOM, so convert.
        DECLARE @NegItems NVARCHAR(500) = '';
        SELECT @NegItems = @NegItems +
               ISNULL(d.ItemCode, 'Item#' + CAST(d.ItemId AS NVARCHAR)) +
               ' (balance=' + CAST(ISNULL(sb.QtyOnHand,0) AS NVARCHAR) +
               ', reverse=' + CAST((d.ReceivedQty - ISNULL(d.RejectedQty,0)) * ISNULL(uc.ConversionFactor,1) AS NVARCHAR) + ') '
        FROM   proj.TBL_GRN_DETAIL   d
        JOIN   proj.TBL_STOCK_BALANCE sb ON sb.ItemId = d.ItemId
        LEFT  JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId
        LEFT  JOIN proj.TBL_ITEM_UOM_CONVERSION uc
               ON uc.ItemId    = d.ItemId
              AND uc.FromUomId = d.UomId
              AND uc.ToUomId   = i.BaseUomId
              AND uc.IsActive  = 1
        WHERE  d.GrnId    = @GrnId AND d.IsActive = 1 AND d.ItemId IS NOT NULL
          AND proj.fn_GrnLineStocked(d.GrnId, d.ItemId) = 1   -- 2026-12-01e
          AND (sb.QtyOnHand - (d.ReceivedQty - ISNULL(d.RejectedQty, 0)) * ISNULL(uc.ConversionFactor,1)) < 0;

        IF LEN(@NegItems) > 0
        BEGIN
            DECLARE @NegMsg NVARCHAR(1000) =
                'Unregistration blocked: stock would go negative — items from this GRN have already been consumed. '
                + 'Use a Stock Adjustment Entry to record the correction. Affected: ' + @NegItems;
            RAISERROR(@NegMsg, 16, 1);
        END

        -- Guard 2: no stock OUT transactions after GRN receipt date
        DECLARE @IssuedItems NVARCHAR(500) = '';
        SELECT @IssuedItems = @IssuedItems +
               ISNULL(d.ItemCode, 'Item#' + CAST(d.ItemId AS NVARCHAR)) +
               ' (first issue ' + CONVERT(NVARCHAR(12), CAST(MIN(sl.TransDate) AS DATE), 106) + ') '
        FROM   proj.TBL_STOCK_LEDGER sl
        JOIN   proj.TBL_GRN_DETAIL   d ON d.ItemId = sl.ItemId
        WHERE  d.GrnId    = @GrnId AND d.IsActive = 1 AND d.ItemId IS NOT NULL
          AND proj.fn_GrnLineStocked(d.GrnId, d.ItemId) = 1   -- 2026-12-01e
          AND sl.QtyOut > 0
          AND  CAST(sl.TransDate AS DATE) > @RefDate
        GROUP BY d.ItemCode, d.ItemId;

        IF LEN(@IssuedItems) > 0
        BEGIN
            DECLARE @IssueMsg NVARCHAR(1000) =
                'Unregistration blocked: stock has been issued for items in this GRN after the receipt date. '
                + 'Physically removing this receipt corrupts the audit trail and invalidates average costing. '
                + 'Use a Return to Vendor (RTV) or Stock Adjustment instead. Affected: ' + @IssuedItems;
            RAISERROR(@IssueMsg, 16, 1);
        END

        -- All guards passed — no downstream movement, safe to reverse physically
        EXEC proj.sp_ChangeGRNStatus @GrnId, 'Cancelled', @CancelledBy;

        UPDATE proj.TBL_GRN_HEADER
        SET    CancelledBy   = @CancelledBy,
               CancelledDate = GETDATE(),
               CancelReason  = @CancelReason,
               ModifiedBy    = @CancelledBy,
               ModifiedDate  = GETDATE()
        WHERE  GrnId = @GrnId;

        -- Re-sum BomReceivedQty from remaining active Received GRNs
        UPDATE bd
        SET    bd.BomReceivedQty = (
                   SELECT ISNULL(SUM(gd.ReceivedQty - ISNULL(gd.RejectedQty, 0)), 0)
                   FROM   proj.TBL_GRN_DETAIL           gd
                   JOIN   proj.TBL_GRN_HEADER            gh  ON gh.GrnId    = gd.GrnId
                   JOIN   proj.TBL_PURCHASE_ORDER_LINE   pol ON pol.PoLineId = gd.PoLineId
                   JOIN   proj.TBL_PURCHASE_REQUEST_LINE prl ON prl.PrLineId = pol.PrLineId AND prl.IsActive = 1
                   WHERE  prl.BomDetailId = bd.BomId AND gd.IsActive = 1 AND gh.Status = 'Received'
               ),
               bd.BomStatus    = CASE
                   WHEN (SELECT ISNULL(SUM(gd2.ReceivedQty - ISNULL(gd2.RejectedQty,0)),0)
                         FROM proj.TBL_GRN_DETAIL gd2
                         JOIN proj.TBL_GRN_HEADER gh2 ON gh2.GrnId = gd2.GrnId
                         JOIN proj.TBL_PURCHASE_ORDER_LINE pol2 ON pol2.PoLineId = gd2.PoLineId
                         JOIN proj.TBL_PURCHASE_REQUEST_LINE prl2 ON prl2.PrLineId = pol2.PrLineId AND prl2.IsActive = 1
                         WHERE prl2.BomDetailId = bd.BomId AND gd2.IsActive = 1 AND gh2.Status = 'Received'
                        ) >= bd.BomRequestedQty THEN 'FullyReceived'
                   WHEN (SELECT ISNULL(SUM(gd3.ReceivedQty - ISNULL(gd3.RejectedQty,0)),0)
                         FROM proj.TBL_GRN_DETAIL gd3
                         JOIN proj.TBL_GRN_HEADER gh3 ON gh3.GrnId = gd3.GrnId
                         JOIN proj.TBL_PURCHASE_ORDER_LINE pol3 ON pol3.PoLineId = gd3.PoLineId
                         JOIN proj.TBL_PURCHASE_REQUEST_LINE prl3 ON prl3.PrLineId = pol3.PrLineId AND prl3.IsActive = 1
                         WHERE prl3.BomDetailId = bd.BomId AND gd3.IsActive = 1 AND gh3.Status = 'Received'
                        ) > 0 THEN 'PartialReceived'
                   WHEN bd.PoCreatedQty >= bd.BomRequestedQty THEN 'PORaised'
                   WHEN bd.PoCreatedQty  > 0                  THEN 'POPartial'
                   WHEN bd.PrCreatedQty >= bd.BomRequestedQty THEN 'PRRaised'
                   WHEN bd.PrCreatedQty  > 0                  THEN 'PRPartial'
                   ELSE 'Pending'
               END,
               bd.ModifiedBy   = @CancelledBy,
               bd.ModifiedDate = GETDATE()
        FROM   proj.TBL_BOM_DETAILS bd
        WHERE  bd.BomId IN (
                   SELECT DISTINCT prl2.BomDetailId
                   FROM   proj.TBL_GRN_DETAIL gd2
                   JOIN   proj.TBL_PURCHASE_ORDER_LINE pol2   ON pol2.PoLineId  = gd2.PoLineId
                   JOIN   proj.TBL_PURCHASE_REQUEST_LINE prl2 ON prl2.PrLineId  = pol2.PrLineId AND prl2.IsActive = 1
                   WHERE  gd2.GrnId = @GrnId AND prl2.BomDetailId IS NOT NULL
               );

        DECLARE @TotalOrdered DECIMAL(18,4), @TotalReceived DECIMAL(18,4), @NewPoStatus NVARCHAR(30);
        SELECT @TotalOrdered  = ISNULL(SUM(OrderedQty),  0),
               @TotalReceived = ISNULL(SUM(ReceivedQty), 0)
        FROM   proj.TBL_PURCHASE_ORDER_LINE WHERE PoId = @PoId AND IsActive = 1;

        SET @NewPoStatus = CASE
            WHEN @TotalReceived <= 0             THEN 'Approved'
            WHEN @TotalReceived >= @TotalOrdered THEN 'Received'
            ELSE 'Partial'
        END;

        COMMIT TRANSACTION;
        SELECT @GrnId AS GrnId, @NewPoStatus AS NewPoStatus;

    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        DECLARE @Msg NVARCHAR(2048) = ERROR_MESSAGE();
        RAISERROR(@Msg, 16, 1);
    END CATCH
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_PostRTV
    @RtvId        INT,
    @PostedBy     NVARCHAR(100),
    @Reason       NVARCHAR(500),
    @PasswordHash NVARCHAR(500)
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRANSACTION;
    BEGIN TRY

        IF NULLIF(@PostedBy, '') IS NULL
            RAISERROR('PostedBy is required.', 16, 1);

        IF NOT EXISTS (
            SELECT 1 FROM proj.TBL_USERS
            WHERE UserName = @PostedBy AND PasswordHash = @PasswordHash AND IsActive = 1)
            RAISERROR('Incorrect password.', 16, 1);

        IF LTRIM(RTRIM(ISNULL(@Reason, ''))) = ''
            RAISERROR('A reason is required to post the RTV.', 16, 1);

        DECLARE @Status    NVARCHAR(30),
                @RtvNumber NVARCHAR(50),
                @GrnId     INT,
                @JobId     NVARCHAR(50);

        SELECT @Status    = Status,
               @RtvNumber = RtvNumber,
               @GrnId     = GrnId,
               @JobId     = JobId
        FROM   proj.TBL_RETURN_TO_VENDOR
        WHERE  RtvId = @RtvId AND IsActive = 1;

        IF @Status IS NULL    RAISERROR('RTV not found.', 16, 1);
        IF @Status <> 'Draft' RAISERROR('Only Draft RTVs can be posted.', 16, 1);

        IF NOT EXISTS (
            SELECT 1 FROM proj.TBL_RETURN_TO_VENDOR_LINE
            WHERE RtvId = @RtvId AND IsActive = 1 AND ReturnQty > 0)
            RAISERROR('RTV has no lines with return quantity. Add lines before posting.', 16, 1);

        IF NOT EXISTS (
            SELECT 1 FROM proj.TBL_RETURN_TO_VENDOR_LINE
            WHERE RtvId = @RtvId AND IsActive = 1 AND ReturnQty > 0 AND ItemId IS NOT NULL)
            RAISERROR('No lines are linked to a catalog item. Select items from the item master so stock movements can be recorded.', 16, 1);

        -- In-house jobs (IsBudgetHeaderLinked=1) → store stock (IsJobStock=0).
        -- All other jobs → job stock (IsJobStock=1).
        DECLARE @IsInHouseJob BIT = 0;
        IF NULLIF(@JobId,'') IS NOT NULL
            SELECT @IsInHouseJob = ISNULL(jt.IsBudgetHeaderLinked, 0)
            FROM   proj.TBL_JOB j
            JOIN   proj.TBL_JOBTYPE jt ON jt.JobTypeId = j.JobTypeId
            WHERE  j.JobId = @JobId;

        DECLARE @IsJobStockBit BIT = CASE WHEN NULLIF(@JobId,'') IS NOT NULL AND @IsInHouseJob = 0 THEN 1 ELSE 0 END;

        DECLARE @NegItems NVARCHAR(500) = '';
        SELECT @NegItems = @NegItems +
               ISNULL(l.ItemCode, 'ItemId:'+CAST(l.ItemId AS NVARCHAR)) +
               ' (balance=' + CAST(ISNULL(sb.QtyOnHand,0) AS NVARCHAR) +
               ', return='  + CAST(l.ReturnQty * ISNULL(uc.ConversionFactor,1) AS NVARCHAR) + ') '
        FROM   proj.TBL_RETURN_TO_VENDOR_LINE l
        LEFT  JOIN proj.TBL_STOCK_BALANCE sb ON sb.ItemId = l.ItemId
        LEFT  JOIN proj.TBL_ITEM i ON i.ItemId = l.ItemId
        LEFT  JOIN proj.TBL_ITEM_UOM_CONVERSION uc
               ON uc.ItemId    = l.ItemId
              AND uc.FromUomId = l.UomId
              AND uc.ToUomId   = i.BaseUomId
              AND uc.IsActive  = 1
        WHERE  l.RtvId = @RtvId AND l.IsActive = 1 AND l.ItemId IS NOT NULL AND l.ReturnQty > 0
          AND proj.fn_GrnLineStocked(@GrnId, l.ItemId) = 1   -- 2026-12-01e
      AND (ISNULL(sb.QtyOnHand,0) - l.ReturnQty * ISNULL(uc.ConversionFactor,1)) < 0;

        IF LEN(@NegItems) > 0
        BEGIN
            DECLARE @NM NVARCHAR(600) = 'Cannot post: stock would go negative. Affected: ' + @NegItems;
            RAISERROR(@NM, 16, 1);
        END

        DECLARE @ItemId    INT,
                @ItemCode  NVARCHAR(50),
                @ReturnQty DECIMAL(18,4),
                @UnitCost  DECIMAL(18,4),
                @UomId     INT,
                @PoLineId  INT,
                @PrLineId  INT,
                @BaseUomId INT,
                @ConvFactor DECIMAL(18,6),
                @StockQty   DECIMAL(18,4),
                @StockUnitCost DECIMAL(18,4),
                @ConvErrMsg NVARCHAR(400);

        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT ItemId, ItemCode, ReturnQty, UnitCost, UomId, PoLineId, PrLineId
            FROM   proj.TBL_RETURN_TO_VENDOR_LINE
            WHERE  RtvId = @RtvId AND IsActive = 1 AND ItemId IS NOT NULL AND ReturnQty > 0;

        OPEN cur;
        FETCH NEXT FROM cur INTO @ItemId, @ItemCode, @ReturnQty, @UnitCost, @UomId, @PoLineId, @PrLineId;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            -- 2026-12-01e a line that was received without stock returns without stock
            IF proj.fn_GrnLineStocked(@GrnId, @ItemId) = 1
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
                    SET @ConvErrMsg = 'No UOM conversion defined for "' + ISNULL(@ItemCode,CAST(@ItemId AS NVARCHAR(20))) +
                                      '". Configure in Item master > UOM Conversions tab.';
                    RAISERROR(@ConvErrMsg, 16, 1);
                END
                SET @StockQty      = @ReturnQty * @ConvFactor;
                SET @StockUnitCost = @UnitCost / @ConvFactor;
            END
            ELSE
            BEGIN
                SET @StockQty      = @ReturnQty;
                SET @StockUnitCost = @UnitCost;
            END

            UPDATE proj.TBL_STOCK_BALANCE
            SET    QtyOnHand   = CASE WHEN QtyOnHand   - @StockQty < 0 THEN 0 ELSE QtyOnHand   - @StockQty END,
                   QtyJobStock = CASE WHEN @IsJobStockBit = 1
                                      THEN CASE WHEN QtyJobStock - @StockQty < 0 THEN 0 ELSE QtyJobStock - @StockQty END
                                      ELSE QtyJobStock END,
                   UpdatedDate = GETDATE()
            WHERE  ItemId = @ItemId;

            IF @@ROWCOUNT = 0
            BEGIN
                DECLARE @BalMsg NVARCHAR(200) = 'No stock balance record found for item ' +
                    ISNULL(@ItemCode, CAST(@ItemId AS NVARCHAR)) + '. Cannot post.';
                RAISERROR(@BalMsg, 16, 1);
            END

            INSERT INTO proj.TBL_STOCK_LEDGER
                (ItemId, TransDate, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, IsJobStock, JobId, CreatedBy)
            VALUES
                (@ItemId, GETDATE(), 'RTV', @RtvId, @RtvNumber,
                 0, @StockQty, @StockUnitCost, @IsJobStockBit, NULLIF(@JobId,''), @PostedBy);
            END

            IF NULLIF(@PoLineId, 0) IS NOT NULL
                UPDATE proj.TBL_PURCHASE_ORDER_LINE
                SET    ReceivedQty  = CASE WHEN ReceivedQty - @ReturnQty < 0 THEN 0 ELSE ReceivedQty - @ReturnQty END,
                       ModifiedBy   = @PostedBy,
                       ModifiedDate = GETDATE()
                WHERE  PoLineId = @PoLineId;

            IF NULLIF(@PoLineId, 0) IS NOT NULL
                EXEC proj.sp_RecalcPoLineStatus @PoLineId, @PostedBy;

            IF NULLIF(@PrLineId, 0) IS NOT NULL
                UPDATE bom
                SET    bom.BomReceivedQty = CASE WHEN bom.BomReceivedQty - @ReturnQty < 0 THEN 0 ELSE bom.BomReceivedQty - @ReturnQty END,
                       bom.BomStatus      = CASE
                           WHEN (bom.BomReceivedQty - @ReturnQty) >= bom.BomRequestedQty THEN 'FullyReceived'
                           WHEN (bom.BomReceivedQty - @ReturnQty)  > 0                   THEN 'PartialReceived'
                           WHEN bom.PoCreatedQty >= bom.BomRequestedQty                  THEN 'PORaised'
                           WHEN bom.PoCreatedQty  > 0                                    THEN 'POPartial'
                           WHEN bom.PrCreatedQty >= bom.BomRequestedQty                  THEN 'PRRaised'
                           WHEN bom.PrCreatedQty  > 0                                    THEN 'PRPartial'
                           ELSE 'Pending'
                       END,
                       bom.ModifiedBy     = @PostedBy,
                       bom.ModifiedDate   = GETDATE()
                FROM   proj.TBL_BOM_DETAILS bom
                JOIN   proj.TBL_PURCHASE_REQUEST_LINE prl ON prl.BomDetailId = bom.BomId
                WHERE  prl.PrLineId = @PrLineId AND prl.IsActive = 1;

            FETCH NEXT FROM cur INTO @ItemId, @ItemCode, @ReturnQty, @UnitCost, @UomId, @PoLineId, @PrLineId;
        END
        CLOSE cur; DEALLOCATE cur;

        UPDATE proj.TBL_RETURN_TO_VENDOR
        SET    Status       = 'Posted',
               PostReason   = @Reason,
               PostedBy     = @PostedBy,
               PostedDate   = GETDATE(),
               ModifiedBy   = @PostedBy,
               ModifiedDate = GETDATE()
        WHERE  RtvId = @RtvId;

        COMMIT;
        SELECT CAST(@RtvId AS NVARCHAR(20));

    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        IF CURSOR_STATUS('local','cur') >= 0 BEGIN CLOSE cur; DEALLOCATE cur; END
        DECLARE @Msg NVARCHAR(2048) = ERROR_MESSAGE();
        RAISERROR(@Msg, 16, 1); RETURN;
    END CATCH
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
/* ---------- 3. revalue one PO line ----------------------------------------------------------- */
CREATE OR ALTER PROCEDURE proj.sp_RevaluePoLine
    @PoLineId INT,
    @Source   NVARCHAR(20),
    @By       NVARCHAR(100) = NULL
AS
BEGIN
    -- 2026-11-14g. Brings every received GRN line of this PO line to the PO line's current price.
    -- Idempotent: a line already valued at the current price is skipped. Runs inside the caller's transaction.
    SET NOCOUNT ON;
    SET @By = ISNULL(NULLIF(@By, N''), N'SYSTEM');

    DECLARE @PoId INT, @PoNumber NVARCHAR(50), @ItemId INT, @Price DECIMAL(18,4), @Rate DECIMAL(18,6), @CatId INT, @PoJobCosting BIT;
    SELECT @PoId = po.PoId, @PoNumber = po.PoNumber, @ItemId = pol.ItemId, @Price = pol.UnitPrice,
           @Rate = ISNULL(NULLIF(po.ExchangeRate, 0), 1), @CatId = po.ExpenseCategoryId,
           -- a costing job's PO is already job cost at its current price (VW_JOB_COST_ACTUAL), so its issued
           -- units are never charged again
           @PoJobCosting = CASE WHEN po.JobId IS NOT NULL AND ISNULL(jt.IsCostingRequired, 1) = 1 THEN 1 ELSE 0 END
    FROM   proj.TBL_PURCHASE_ORDER_LINE pol
    JOIN   proj.TBL_PURCHASE_ORDER      po ON po.PoId = pol.PoId
    LEFT JOIN proj.TBL_JOB              pj ON pj.JobId = po.JobId
    LEFT JOIN proj.TBL_JOBTYPE          jt ON jt.JobTypeId = pj.JobTypeId
    WHERE  pol.PoLineId = @PoLineId AND pol.IsActive = 1;
    IF @PoId IS NULL OR @ItemId IS NULL RETURN;
    -- 2026-12-01e nothing to revalue for an item whose service stock was taken out
    IF EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER WHERE ItemId = @ItemId AND TransType = 'SVC-CORR') RETURN;

    DECLARE @g TABLE (GrnDetailId INT PRIMARY KEY, GrnId INT, GrnNumber NVARCHAR(50), QtyBase DECIMAL(18,4),
                      CurCost DECIMAL(18,4), NewCost DECIMAL(18,4), PoolJob BIT, PoolJobId NVARCHAR(50), GrnDate DATETIME);
    INSERT @g (GrnDetailId, GrnId, GrnNumber, QtyBase, CurCost, NewCost, PoolJob, PoolJobId, GrnDate)
    SELECT d.GrnDetailId, h.GrnId, h.GrnNumber,
           (d.ReceivedQty - ISNULL(d.RejectedQty, 0)) * ISNULL(c.ConversionFactor, 1),
           ISNULL((SELECT TOP 1 r.UnitCostAfter FROM proj.TBL_STOCK_REVALUATION_GRN r
                   WHERE r.GrnDetailId = d.GrnDetailId ORDER BY r.RevalGrnId DESC),
                  CAST(ROUND(d.UnitPrice * @Rate, 4) / ISNULL(c.ConversionFactor, 1) AS DECIMAL(18,4))),
           CAST(ROUND(@Price * @Rate, 4) / ISNULL(c.ConversionFactor, 1) AS DECIMAL(18,4)),
           lg.IsJobStock, lg.JobId, lg.TransDate
    FROM   proj.TBL_GRN_DETAIL d
    JOIN   proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId AND h.IsActive = 1 AND h.Status NOT IN (N'Draft', N'Cancelled')
    JOIN   proj.TBL_ITEM i ON i.ItemId = d.ItemId
    LEFT JOIN proj.TBL_ITEM_UOM_CONVERSION c
           ON c.ItemId = d.ItemId AND c.FromUomId = d.UomId AND c.ToUomId = i.BaseUomId AND c.IsActive = 1 AND d.UomId <> i.BaseUomId
    OUTER APPLY (SELECT TOP 1 l.IsJobStock, l.JobId, l.TransDate FROM proj.TBL_STOCK_LEDGER l
                 WHERE l.TransType = N'GRN' AND l.RefId = h.GrnId AND l.ItemId = d.ItemId ORDER BY l.LedgerId) lg
    WHERE  d.PoLineId = @PoLineId AND d.IsActive = 1 AND (d.ReceivedQty - ISNULL(d.RejectedQty, 0)) > 0
      AND  lg.TransDate IS NOT NULL;

    IF NOT EXISTS (SELECT 1 FROM @g WHERE ABS(QtyBase * (NewCost - CurCost)) >= 0.005) RETURN;

    DECLARE @RevalId INT, @AvgBefore DECIMAL(18,4);
    SELECT @AvgBefore = AvgUnitCost FROM proj.TBL_STOCK_BALANCE WHERE ItemId = @ItemId;

    INSERT proj.TBL_STOCK_REVALUATION (Source, PoId, PoNumber, PoLineId, ItemId, AvgCostBefore, CreatedBy, Note)
    VALUES (@Source, @PoId, @PoNumber, @PoLineId, @ItemId, @AvgBefore, @By,
            N'PO line price ' + CAST(@Price AS NVARCHAR(30)) + N' at rate ' + CAST(@Rate AS NVARCHAR(30)));
    SET @RevalId = SCOPE_IDENTITY();

    DECLARE @GrnDetailId INT, @GrnId INT, @GrnNumber NVARCHAR(50), @Q DECIMAL(18,4), @Cur DECIMAL(18,4), @New DECIMAL(18,4),
            @PoolJob BIT, @PoolJobId NVARCHAR(50), @GrnDate DATETIME, @dU DECIMAL(18,4),
            @Left DECIMAL(18,4), @Consumed DECIMAL(18,4), @S DECIMAL(18,4), @OnHand DECIMAL(18,4), @AvgNow DECIMAL(18,4),
            @dStock DECIMAL(18,4), @dJob DECIMAL(18,4), @dNot DECIMAL(18,4),
            @IssLedgerQty DECIMAL(18,4), @IssId INT, @Take DECIMAL(18,4), @IssJob NVARCHAR(50), @IssNo NVARCHAR(50),
            @IssCosting NVARCHAR(20), @JobCosting BIT, @JobClosed BIT, @JobStatus NVARCHAR(100);

    DECLARE gc CURSOR LOCAL FAST_FORWARD FOR
        SELECT GrnDetailId, GrnId, GrnNumber, QtyBase, CurCost, NewCost, PoolJob, PoolJobId, GrnDate
        FROM @g WHERE ABS(QtyBase * (NewCost - CurCost)) >= 0.005 ORDER BY GrnDate, GrnDetailId;
    OPEN gc;
    FETCH NEXT FROM gc INTO @GrnDetailId, @GrnId, @GrnNumber, @Q, @Cur, @New, @PoolJob, @PoolJobId, @GrnDate;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @dU = @New - @Cur, @Left = @Q, @Consumed = 0, @dJob = 0, @dNot = 0;

        -- issued part: oldest issues out of the same pool after the GRN, up to the received quantity
        DECLARE ic CURSOR LOCAL FAST_FORWARD FOR
            SELECT l.RefId, l.QtyOut
            FROM   proj.TBL_STOCK_LEDGER l
            WHERE  l.TransType = N'ISSUE' AND l.ItemId = @ItemId AND l.QtyOut > 0 AND l.TransDate >= @GrnDate
              AND  l.IsJobStock = @PoolJob AND (@PoolJob = 0 OR l.JobId = @PoolJobId)
            ORDER BY l.TransDate, l.LedgerId;
        OPEN ic;
        FETCH NEXT FROM ic INTO @IssId, @IssLedgerQty;
        WHILE @@FETCH_STATUS = 0 AND @Left > 0
        BEGIN
            SET @Take = CASE WHEN @IssLedgerQty < @Left THEN @IssLedgerQty ELSE @Left END;
            SELECT @IssJob = NULL, @IssNo = NULL, @IssCosting = NULL, @JobCosting = 1, @JobClosed = 0, @JobStatus = NULL;
            SELECT @IssJob = si.JobId, @IssNo = si.IssueNo, @IssCosting = si.CostingType,
                   @JobCosting = ISNULL(jt.IsCostingRequired, 1), @JobClosed = ISNULL(js.IsClosed, 0), @JobStatus = js.StatusName
            FROM   proj.TBL_STOCK_ISSUE si
            LEFT JOIN proj.TBL_JOB j ON j.JobId = si.JobId
            LEFT JOIN proj.TBL_JOBTYPE jt ON jt.JobTypeId = j.JobTypeId
            LEFT JOIN proj.TBL_JOB_STATUS js ON js.JobStatusId = j.JobStatusId
            WHERE  si.IssueId = @IssId;

            IF @PoJobCosting = 0 AND ISNULL(@IssCosting, N'') <> N'EXC_COSTING' AND @IssJob IS NOT NULL AND @JobCosting = 1
            BEGIN
                INSERT proj.TBL_JOB_COST_ADJUSTMENT (JobId, CostCategoryId, Amount, SourceType, RevalId, IssueId, IssueNo, ItemId, Qty, Note, CreatedBy)
                VALUES (@IssJob, @CatId, ROUND(@Take * @dU, 4), N'REVAL', @RevalId, @IssId, @IssNo, @ItemId, @Take,
                        N'Price change on ' + @PoNumber + N' / ' + @GrnNumber
                        + CASE WHEN @JobClosed = 1 THEN N'. Job was ' + ISNULL(@JobStatus, N'closed') + N' when this was posted.' ELSE N'' END,
                        @By);
                SET @dJob += ROUND(@Take * @dU, 4);
            END
            ELSE
                SET @dNot += ROUND(@Take * @dU, 4);

            SELECT @Left -= @Take, @Consumed += @Take;
            FETCH NEXT FROM ic INTO @IssId, @IssLedgerQty;
        END
        CLOSE ic; DEALLOCATE ic;

        -- part still in stock: capped at what the item has on hand
        SELECT @OnHand = ISNULL(QtyOnHand, 0), @AvgNow = ISNULL(AvgUnitCost, 0) FROM proj.TBL_STOCK_BALANCE WHERE ItemId = @ItemId;
        SET @S = @Q - @Consumed;
        IF @S > ISNULL(@OnHand, 0) SET @S = CASE WHEN ISNULL(@OnHand, 0) > 0 THEN @OnHand ELSE 0 END;
        SET @dNot += ROUND((@Q - @Consumed - @S) * @dU, 4);
        SET @dStock = ROUND(@S * @dU, 4);

        IF @dStock <> 0
        BEGIN
            IF @OnHand > 0 AND (@OnHand * @AvgNow + @dStock) >= 0
            BEGIN
                UPDATE proj.TBL_STOCK_BALANCE
                SET    AvgUnitCost = ROUND((@OnHand * @AvgNow + @dStock) / @OnHand, 4), UpdatedDate = GETDATE()
                WHERE  ItemId = @ItemId;

                INSERT proj.TBL_STOCK_LEDGER (ItemId, TransDate, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, IsJobStock, JobId, CreatedBy, ValueChange)
                VALUES (@ItemId, GETDATE(), N'REVAL', @RevalId, LEFT(@PoNumber + N' / ' + @GrnNumber, 50), 0, 0, @dU, @PoolJob, @PoolJobId, @By, @dStock);
            END
            ELSE
                SELECT @dNot += @dStock, @dStock = 0, @S = 0;
        END

        INSERT proj.TBL_STOCK_REVALUATION_GRN (RevalId, GrnId, GrnDetailId, ItemId, QtyBase, UnitCostBefore, UnitCostAfter,
                                               StockQty, StockValueChange, IssuedQty, JobValueChange, NotChargedValue)
        VALUES (@RevalId, @GrnId, @GrnDetailId, @ItemId, @Q, @Cur, @New, @S, @dStock, @Consumed, @dJob, @dNot);

        FETCH NEXT FROM gc INTO @GrnDetailId, @GrnId, @GrnNumber, @Q, @Cur, @New, @PoolJob, @PoolJobId, @GrnDate;
    END
    CLOSE gc; DEALLOCATE gc;

    UPDATE r
    SET    r.ReceivedQty = x.Q, r.ValueChange = x.V, r.StockQty = x.SQ, r.StockValueChange = x.SV,
           r.IssuedQty = x.IQ, r.JobValueChange = x.JV, r.NotChargedValueChange = x.NV,
           r.AvgCostAfter = (SELECT AvgUnitCost FROM proj.TBL_STOCK_BALANCE WHERE ItemId = @ItemId)
    FROM   proj.TBL_STOCK_REVALUATION r
    CROSS APPLY (SELECT SUM(QtyBase) Q, SUM(ROUND(QtyBase * (UnitCostAfter - UnitCostBefore), 4)) V, SUM(StockQty) SQ,
                        SUM(StockValueChange) SV, SUM(IssuedQty) IQ, SUM(JobValueChange) JV, SUM(NotChargedValue) NV
                 FROM proj.TBL_STOCK_REVALUATION_GRN WHERE RevalId = @RevalId) x
    WHERE  r.RevalId = @RevalId;
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_ChangeServiceReceiptStatus
    @SrvId     INT,
    @NewStatus NVARCHAR(30),
    @ChangedBy NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRANSACTION;
    BEGIN TRY

        DECLARE @CurrentStatus NVARCHAR(30), @PoId INT;
        SELECT @CurrentStatus = Status, @PoId = PoId
        FROM   proj.TBL_SRV_HEADER
        WHERE  SrvId = @SrvId AND IsActive = 1;

        IF @CurrentStatus IS NULL
            THROW 50400, 'Service Receipt not found.', 1;

        -- 2026-12-01e an automatic receipt follows its GRN
        IF EXISTS (SELECT 1 FROM proj.TBL_SRV_HEADER WHERE SrvId = @SrvId AND GrnId IS NOT NULL)
            THROW 50404, 'This Service Receipt was created from a GRN. Cancel the GRN instead.', 1;

        IF @CurrentStatus = 'Draft' AND @NewStatus = 'Confirmed'
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM proj.TBL_SRV_LINE WHERE SrvId = @SrvId AND IsActive = 1)
                THROW 50401, 'Cannot confirm a Service Receipt with no lines.', 1;

            -- Subcontract Order for this PO must be Closed before confirming the SRV
            IF @PoId IS NOT NULL
            BEGIN
                IF EXISTS (
                    SELECT 1 FROM proj.TBL_SUBCONTRACT_ORDER
                    WHERE  PoId = @PoId AND IsActive = 1 AND Status <> 'Closed'
                )
                BEGIN
                    DECLARE @ScNo NVARCHAR(50);
                    SELECT @ScNo = SubcontractNo FROM proj.TBL_SUBCONTRACT_ORDER
                    WHERE  PoId = @PoId AND IsActive = 1 AND Status <> 'Closed';
                    DECLARE @ScErr NVARCHAR(300) = 'Cannot confirm: Subcontract Order ' + ISNULL(@ScNo,'') + ' must be Closed before this Service Receipt can be confirmed.';
                    THROW 50403, @ScErr, 1;
                END
            END

            -- 2026-12-01e a PO line cannot be received twice (GRN and service receipt)
            IF EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE l
                       JOIN (SELECT PoLineId, SUM(CompletedQty) AS Qty FROM proj.TBL_SRV_LINE
                             WHERE SrvId = @SrvId AND IsActive = 1 AND PoLineId IS NOT NULL GROUP BY PoLineId) a ON a.PoLineId = l.PoLineId
                       WHERE ISNULL(l.ReceivedQty, 0) + a.Qty > l.OrderedQty)
                THROW 50405, 'Cannot confirm: a line exceeds the quantity still to be received on the PO.', 1;

            UPDATE pol
            SET    pol.ReceivedQty  = ISNULL(pol.ReceivedQty, 0) + agg.Qty,
                   pol.ModifiedBy   = @ChangedBy,
                   pol.ModifiedDate = GETDATE()
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   (SELECT sl.PoLineId, SUM(sl.CompletedQty) AS Qty
                    FROM proj.TBL_SRV_LINE sl
                    WHERE sl.SrvId = @SrvId AND sl.IsActive = 1 AND sl.PoLineId IS NOT NULL
                    GROUP BY sl.PoLineId) agg ON agg.PoLineId = pol.PoLineId;

            UPDATE pol
            SET    pol.LineStatus = CASE WHEN ISNULL(pol.ReceivedQty,0) <= 0 THEN 'Open'
                                         WHEN ISNULL(pol.ReceivedQty,0) >= pol.OrderedQty THEN 'Received'
                                         ELSE 'Partial' END
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   proj.TBL_SRV_LINE            sl ON sl.PoLineId = pol.PoLineId
            WHERE  sl.SrvId = @SrvId AND sl.IsActive = 1 AND sl.PoLineId IS NOT NULL
              AND  pol.LineStatus NOT IN ('Closed','Cancelled');

            IF @PoId IS NOT NULL
            BEGIN
                DECLARE @TotalLines INT, @FullyReceived INT;
                SELECT @TotalLines = COUNT(*), @FullyReceived = SUM(CASE WHEN ReceivedQty >= OrderedQty THEN 1 ELSE 0 END)
                FROM   proj.TBL_PURCHASE_ORDER_LINE
                WHERE  PoId = @PoId AND IsActive = 1;

                UPDATE proj.TBL_PURCHASE_ORDER SET
                    Status       = CASE WHEN @FullyReceived = @TotalLines THEN 'Received' ELSE 'Partial' END,
                    ModifiedBy   = @ChangedBy,
                    ModifiedDate = GETDATE()
                WHERE  PoId = @PoId AND Status IN ('Approved','Sent','Partial');
            END
        END

        ELSE IF @CurrentStatus = 'Confirmed' AND @NewStatus = 'Cancelled'
        BEGIN
            UPDATE pol
            SET    pol.ReceivedQty  = CASE WHEN ISNULL(pol.ReceivedQty,0) - agg.Qty < 0
                                           THEN 0 ELSE ISNULL(pol.ReceivedQty,0) - agg.Qty END,
                   pol.ModifiedBy   = @ChangedBy,
                   pol.ModifiedDate = GETDATE()
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   (SELECT sl.PoLineId, SUM(sl.CompletedQty) AS Qty
                    FROM proj.TBL_SRV_LINE sl
                    WHERE sl.SrvId = @SrvId AND sl.IsActive = 1 AND sl.PoLineId IS NOT NULL
                    GROUP BY sl.PoLineId) agg ON agg.PoLineId = pol.PoLineId;

            UPDATE pol
            SET    pol.LineStatus = CASE WHEN ISNULL(pol.ReceivedQty,0) <= 0 THEN 'Open'
                                         WHEN ISNULL(pol.ReceivedQty,0) >= pol.OrderedQty THEN 'Received'
                                         ELSE 'Partial' END
            FROM   proj.TBL_PURCHASE_ORDER_LINE pol
            JOIN   proj.TBL_SRV_LINE            sl ON sl.PoLineId = pol.PoLineId
            WHERE  sl.SrvId = @SrvId AND sl.IsActive = 1 AND sl.PoLineId IS NOT NULL
              AND  pol.LineStatus NOT IN ('Closed','Cancelled');

            IF @PoId IS NOT NULL
            BEGIN
                DECLARE @AnyReceived INT;
                SELECT @AnyReceived = SUM(CASE WHEN ReceivedQty > 0 THEN 1 ELSE 0 END)
                FROM   proj.TBL_PURCHASE_ORDER_LINE
                WHERE  PoId = @PoId AND IsActive = 1;

                UPDATE proj.TBL_PURCHASE_ORDER SET
                    Status       = CASE WHEN @AnyReceived > 0 THEN 'Partial' ELSE 'Sent' END,
                    ModifiedBy   = @ChangedBy,
                    ModifiedDate = GETDATE()
                WHERE  PoId = @PoId AND Status = 'Received';
            END
        END
        ELSE
            THROW 50402, 'Invalid status transition.', 1;

        UPDATE proj.TBL_SRV_HEADER SET
            Status = @NewStatus, ModifiedBy = @ChangedBy, ModifiedDate = GETDATE()
        WHERE SrvId = @SrvId;

        COMMIT;
        SELECT CAST(@SrvId AS NVARCHAR(20));

    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @ErrMsg NVARCHAR(MAX) = ERROR_MESSAGE();
        EXEC proj.sp_WriteLog @Action='sp_ChangeServiceReceiptStatus', @Message=@ErrMsg, @UserId=@ChangedBy;
        THROW;
    END CATCH
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_GetSRVsForSupplierInvoice
    @SupplierId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        sh.SrvId,
        sh.SrvNo                       AS SrvNumber,
        sh.SrvDate,
        po.PoNumber,
        (SELECT ISNULL(SUM(l2.TotalCost),0) FROM proj.TBL_SRV_LINE l2 WHERE l2.SrvId=sh.SrvId AND l2.IsActive=1) AS TotalAmount,
        sh.Status
    FROM proj.TBL_SRV_HEADER sh
    INNER JOIN proj.TBL_PURCHASE_ORDER po ON po.PoId = sh.PoId
    WHERE po.SupplierId = @SupplierId
      AND sh.IsActive   = 1
      AND sh.GrnId IS NULL   -- 2026-12-01e automatic receipts are invoiced through the GRN
      AND sh.Status     IN ('Confirmed', 'Invoiced')   -- include partially-invoiced SRVs
      AND EXISTS (
            SELECT 1 FROM proj.TBL_SRV_LINE l
            WHERE l.SrvId = sh.SrvId AND l.IsActive = 1
              AND ISNULL(l.CompletedQty, 0) > ISNULL((
                    SELECT SUM(sil.Qty) FROM proj.TBL_SUPPLIER_INVOICE_LINE sil
                    WHERE sil.SrvLineId = l.SrvLineId AND sil.IsActive = 1
                  ), 0)
      )
    ORDER BY sh.SrvDate DESC, sh.SrvId DESC;
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_GetGRNLines
    @GrnId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        d.GrnDetailId, d.GrnId, d.LineNum,
        d.PoLineId, d.PrLineId,
        d.ItemId, d.ItemCode, d.ItemDesc,
        d.OrderedQty, d.ReceivedQty, d.RejectedQty,
        d.ReceivedQty - ISNULL(d.RejectedQty,0)                                    AS AcceptedQty,
        d.UomId, d.UomName,
        i.BaseUomId,
        bu.UomCode                                                                  AS BaseUomCode,
        bu.UomName                                                                  AS BaseUomName,
        ISNULL(uc.ConversionFactor, 1)                                              AS ConversionFactor,
        (d.ReceivedQty - ISNULL(d.RejectedQty,0)) * ISNULL(uc.ConversionFactor,1)  AS StockQty,
        -- 1 when the line UOM differs from the item's base UOM but no active
        -- conversion is defined → posting (Receive) will be blocked.
        CASE WHEN d.ItemId IS NOT NULL
              AND i.BaseUomId IS NOT NULL
              AND d.UomId IS NOT NULL
              AND d.UomId <> i.BaseUomId
              AND uc.ConversionFactor IS NULL
                  AND proj.fn_ItemKeepsStock(d.ItemId) = 1
             THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END                            AS ConversionMissing,
        -- 2026-12-01e
        CAST(CASE WHEN d.ItemId IS NOT NULL AND proj.fn_ItemKeepsStock(d.ItemId) = 0 THEN 1 ELSE 0 END AS BIT) AS IsServiceItem,
        (SELECT TOP 1 s.SrvNo FROM proj.TBL_SRV_HEADER s WHERE s.GrnId = d.GrnId AND s.IsActive = 1 AND s.Status <> 'Cancelled') AS SrvNo,
        d.UnitPrice, d.TaxPct,
        d.ReceivedQty * d.UnitPrice                                                 AS LineTotal,
        d.ReceivedQty * d.UnitPrice * (1 + d.TaxPct / 100.0)                       AS LineTotalWithTax,
        d.BatchNo, d.SerialNo, d.ExpiryDate,
        d.StorageLocation, d.BinLocation,
        d.QcStatus, d.QcRemarks,
        d.Remarks, d.CreatedBy, d.CreatedDate
    FROM proj.TBL_GRN_DETAIL d
    LEFT JOIN proj.TBL_ITEM             i  ON i.ItemId   = d.ItemId
    LEFT JOIN proj.TBL_ITEM_UOM         bu ON bu.UomId   = i.BaseUomId
    LEFT JOIN proj.TBL_ITEM_UOM_CONVERSION uc
           ON uc.ItemId    = d.ItemId
          AND uc.FromUomId = d.UomId
          AND uc.ToUomId   = i.BaseUomId
          AND uc.IsActive  = 1
    WHERE d.GrnId = @GrnId AND d.IsActive = 1
    ORDER BY d.LineNum;
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_StockLedger_NoServiceStock ON proj.TBL_STOCK_LEDGER AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(400);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is a service item: it cannot be added to stock.')
    FROM inserted n
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND ISNULL(t.IsStockable, 0) = 0
    WHERE n.QtyIn > 0 AND n.TransType <> 'SVC-CORR';
    IF @Msg IS NOT NULL THROW 50971, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
-- the item lock of 2026-12-01d, where it is installed
IF OBJECT_ID('proj.TR_Item_UsedLock') IS NOT NULL
    EXEC (N'CREATE OR ALTER TRIGGER proj.TR_Item_UsedLock ON proj.TBL_ITEM AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);

    -- 1 base unit: every line already using the item must be in the new unit
    SELECT TOP 1 @Msg = CONCAT(N''Item '', n.ItemCode, N'': the base unit cannot be changed. '', x.Doc, N'' already uses '', m.UomCode,
                               N''. Add a unit conversion instead.'')
    FROM inserted n
    JOIN deleted o ON o.ItemId = n.ItemId AND o.BaseUomId IS NOT NULL AND ISNULL(n.BaseUomId, 0) <> o.BaseUomId
    CROSS APPLY proj.fn_ItemUnitUse(n.ItemId) x
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = x.UomId
    WHERE x.UomId <> ISNULL(n.BaseUomId, 0);
    IF @Msg IS NOT NULL THROW 50961, @Msg, 1;

    -- stock that no line explains, or stock that was converted from another unit
    SELECT TOP 1 @Msg = CONCAT(N''Item '', n.ItemCode, N'': the base unit cannot be changed because it has stock history in the present unit.'')
    FROM inserted n
    JOIN deleted o ON o.ItemId = n.ItemId AND o.BaseUomId IS NOT NULL AND ISNULL(n.BaseUomId, 0) <> o.BaseUomId
    WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER s WHERE s.ItemId = n.ItemId)
      AND (NOT EXISTS (SELECT 1 FROM proj.fn_ItemUnitUse(n.ItemId))
           OR EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = n.ItemId));
    IF @Msg IS NOT NULL THROW 50962, @Msg, 1;

    -- 2 goods -> service only without stock (service -> goods is a correction and is allowed)
    SELECT TOP 1 @Msg = CONCAT(N''Item '', n.ItemCode, N'': it has stock, so its type cannot change to a service type.'')
    FROM inserted n
    JOIN deleted o ON o.ItemId = n.ItemId AND ISNULL(n.ItemTypeId, 0) <> ISNULL(o.ItemTypeId, 0)
    JOIN proj.TBL_ITEM_TYPE tn ON tn.ItemTypeId = n.ItemTypeId AND ISNULL(tn.IsStockable, 0) = 0
    JOIN proj.TBL_ITEM_TYPE t0 ON t0.ItemTypeId = o.ItemTypeId AND ISNULL(t0.IsStockable, 0) = 1
    JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = n.ItemId AND b.QtyOnHand > 0;
    IF @Msg IS NOT NULL THROW 50963, @Msg, 1;

    -- stockable cannot be switched off while there is stock
    SELECT TOP 1 @Msg = CONCAT(N''Item '', n.ItemCode, N'': it has stock, so it cannot be set to not stockable.'')
    FROM inserted n
    JOIN deleted o ON o.ItemId = n.ItemId AND o.IsStockable = 1 AND ISNULL(n.IsStockable, 0) = 0
    JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = n.ItemId AND b.QtyOnHand > 0;
    IF @Msg IS NOT NULL THROW 50964, @Msg, 1;
END');
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 17)
    PRINT 'Patch 0017 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.fn_ItemKeepsStock') IS NOT NULL AND OBJECT_ID(N'proj.fn_GrnLineStocked') IS NOT NULL AND OBJECT_ID(N'proj.sp_CreateSrvFromGrn') IS NOT NULL AND OBJECT_ID(N'proj.TR_StockLedger_NoServiceStock') IS NOT NULL AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_ChangeGRNStatus')) LIKE N'%sp_CreateSrvFromGrn%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (17, N'0017_service_items_no_stock.sql', N'Service items are received without stock; the GRN creates their service receipt.');
    PRINT 'Patch 0017 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0017 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
