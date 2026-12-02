/* 0028_data_correction_india_po_price.sql
   Data (India): 7 receipt lines revalued to the revised purchase order price.
   Companies: India only.  Source: SYNERPINDIA_po_price_correction.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0028 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 28)
BEGIN
    PRINT 'Patch 0028 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0028 is for SYNERPINDIA only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- INDIA data correction (SYNERPINDIA only): 7 receipt lines still valued at the old price.
-- Their purchase orders were revised on 21 Sep, after receipt ("rate need to be change as per actual received").
-- Uses the system's own revaluation (proj.sp_RevaluePoLine): stock value and, where due, job cost move to the
-- revised order price; the revaluation screen lists each change. Receipt documents are not edited.
-- One transaction. Safe to re-run: a line already at the order price is skipped.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
IF DB_NAME() <> N'SYNERPINDIA'
    THROW 50905, 'This script is for SYNERPINDIA only. Nothing changed.', 1;

DECLARE @l TABLE (GrnNumber NVARCHAR(50), ItemCode NVARCHAR(50), ReceiptPrice DECIMAL(18,4), OrderPrice DECIMAL(18,4), PoLineId INT);
INSERT @l (GrnNumber, ItemCode, ReceiptPrice, OrderPrice) VALUES
    (N'GRN-26-0005', N'112555', 55900.0000, 56127.2900),
    (N'GRN-26-0006', N'112555', 55900.0000, 56136.5000),
    (N'GRN-26-0014', N'154596', 24720.0000, 26265.0000),
    (N'GRN-26-0079', N'112555', 55728.0000, 56330.0000),
    (N'GRN-26-0079', N'14000', 20400.0000, 21080.0000),
    (N'GRN-26-0079', N'14001', 5133.0000, 4277.5000),
    (N'GRN-26-0080', N'112555', 55728.0000, 56309.5200);

UPDATE l SET l.PoLineId = d.PoLineId
FROM @l l
JOIN proj.TBL_GRN_HEADER h ON h.GrnNumber = l.GrnNumber AND h.IsActive = 1
JOIN proj.TBL_ITEM i ON i.ItemCode = l.ItemCode
JOIN proj.TBL_GRN_DETAIL d ON d.GrnId = h.GrnId AND d.ItemId = i.ItemId AND d.IsActive = 1 AND d.UnitPrice = l.ReceiptPrice
JOIN proj.TBL_PURCHASE_ORDER_LINE p ON p.PoLineId = d.PoLineId AND p.IsActive = 1 AND p.UnitPrice = l.OrderPrice;

IF EXISTS (SELECT 1 FROM @l WHERE PoLineId IS NULL)
BEGIN
    SELECT N'price changed since 01 Dec' AS Problem, GrnNumber, ItemCode, ReceiptPrice, OrderPrice FROM @l WHERE PoLineId IS NULL;
    THROW 50906, 'A line no longer has the prices checked on 01 Dec. Nothing changed.', 1;
END

BEGIN TRANSACTION;
DECLARE @last INT = ISNULL((SELECT MAX(RevalId) FROM proj.TBL_STOCK_REVALUATION), 0);
DECLARE @p INT;
DECLARE c CURSOR LOCAL STATIC FOR SELECT DISTINCT PoLineId FROM @l ORDER BY PoLineId;
OPEN c;
FETCH NEXT FROM c INTO @p;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC proj.sp_RevaluePoLine @PoLineId = @p, @Source = N'DATA_FIX', @By = N'DATA_FIX_20261201';
    FETCH NEXT FROM c INTO @p;
END
CLOSE c; DEALLOCATE c;
COMMIT;

SELECT r.PoNumber, i.ItemCode, r.ReceivedQty, r.ValueChange, r.StockValueChange, r.JobValueChange, r.NotChargedValueChange
FROM proj.TBL_STOCK_REVALUATION r JOIN proj.TBL_ITEM i ON i.ItemId = r.ItemId WHERE r.RevalId > @last ORDER BY r.RevalId;
SELECT COUNT(*) AS lines_revalued, ISNULL(SUM(ValueChange), 0) AS total_value_change FROM proj.TBL_STOCK_REVALUATION WHERE RevalId > @last;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 28)
    PRINT 'Patch 0028 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (EXISTS (SELECT 1 FROM proj.TBL_STOCK_REVALUATION_GRN r JOIN proj.TBL_GRN_DETAIL d ON d.GrnDetailId = r.GrnDetailId JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId WHERE h.GrnNumber = N'GRN-26-0005' AND i.ItemCode = N'112555' AND ABS(r.UnitCostAfter - 56127.2900) < 0.001) AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_REVALUATION_GRN r JOIN proj.TBL_GRN_DETAIL d ON d.GrnDetailId = r.GrnDetailId JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId WHERE h.GrnNumber = N'GRN-26-0006' AND i.ItemCode = N'112555' AND ABS(r.UnitCostAfter - 56136.5000) < 0.001) AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_REVALUATION_GRN r JOIN proj.TBL_GRN_DETAIL d ON d.GrnDetailId = r.GrnDetailId JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId WHERE h.GrnNumber = N'GRN-26-0014' AND i.ItemCode = N'154596' AND ABS(r.UnitCostAfter - 26265.0000) < 0.001) AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_REVALUATION_GRN r JOIN proj.TBL_GRN_DETAIL d ON d.GrnDetailId = r.GrnDetailId JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId WHERE h.GrnNumber = N'GRN-26-0079' AND i.ItemCode = N'112555' AND ABS(r.UnitCostAfter - 56330.0000) < 0.001) AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_REVALUATION_GRN r JOIN proj.TBL_GRN_DETAIL d ON d.GrnDetailId = r.GrnDetailId JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId WHERE h.GrnNumber = N'GRN-26-0079' AND i.ItemCode = N'14000' AND ABS(r.UnitCostAfter - 21080.0000) < 0.001) AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_REVALUATION_GRN r JOIN proj.TBL_GRN_DETAIL d ON d.GrnDetailId = r.GrnDetailId JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId WHERE h.GrnNumber = N'GRN-26-0079' AND i.ItemCode = N'14001' AND ABS(r.UnitCostAfter - 4277.5000) < 0.001) AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_REVALUATION_GRN r JOIN proj.TBL_GRN_DETAIL d ON d.GrnDetailId = r.GrnDetailId JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId WHERE h.GrnNumber = N'GRN-26-0080' AND i.ItemCode = N'112555' AND ABS(r.UnitCostAfter - 56309.5200) < 0.001))
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (28, N'0028_data_correction_india_po_price.sql', N'Data (India): 7 receipt lines revalued to the revised purchase order price.');
    PRINT 'Patch 0028 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0028 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
