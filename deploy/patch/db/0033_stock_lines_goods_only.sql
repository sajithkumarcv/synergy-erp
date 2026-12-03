/* 0033_stock_lines_goods_only.sql
   A stock adjustment or manual stock receipt line is refused at entry for an item that is not kept in stock.
   Companies: India, UAE.  Source: 2026-12-03b_stock_lines_goods_only.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0033 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 33)
BEGIN
    PRINT 'Patch 0033 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-03b  A stock adjustment line or a manual stock receipt line is refused at entry for an item that is
--              not stockable (its item type: Service, Labour, Subcontract, Equipment Hire, Overhead, Commission).
--
-- Fault: the adjustment line (screen and Excel import) and the manual stock receipt line accepted such an item.
--        Posting then refused it (TR_StockLedger_NoServiceStock), so the user only found out at posting.
-- Fix:   the line is checked when it is added or its item changes, using the item type (TBL_ITEM_TYPE.IsStockable)
--        and the item's Stockable flag.
--        Adjustment: refused when the item is not stockable, or when stock would be ADDED to an item whose type
--        is not stockable. An old service item that still holds stock can still be adjusted OUT to clear it.
--        Manual stock receipt: refused when the item or its type is not stockable.
-- Existing lines are not changed and can still be saved unchanged.
SET NOCOUNT ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_AdjustmentLine_GoodsOnly ON proj.TBL_STOCK_ADJUSTMENT_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is a ', t.TypeName,
                               N' item and is not kept in stock, so it cannot be put on a stock adjustment.')
    FROM inserted n
    LEFT JOIN deleted o ON o.AdjustmentLineId = n.AdjustmentLineId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId
    WHERE n.IsActive = 1
      AND (o.AdjustmentLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0)
           OR (ISNULL(o.AdjustQty, 0) <= 0 AND n.AdjustQty > 0))
      AND (ISNULL(i.IsStockable, 0) = 0 OR (ISNULL(t.IsStockable, 0) = 0 AND n.AdjustQty > 0));
    IF @Msg IS NOT NULL THROW 50999, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ReceiptLine_GoodsOnly ON proj.TBL_STOCK_RECEIPT_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is a ', t.TypeName,
                               N' item and is not kept in stock, so it cannot be received into stock.')
    FROM inserted n
    LEFT JOIN deleted o ON o.ReceiptLineId = n.ReceiptLineId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId
    WHERE n.IsActive = 1
      AND (o.ReceiptLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0))
      AND (ISNULL(i.IsStockable, 0) = 0 OR ISNULL(t.IsStockable, 0) = 0);
    IF @Msg IS NOT NULL THROW 50999, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 33)
    PRINT 'Patch 0033 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.TR_AdjustmentLine_GoodsOnly') IS NOT NULL AND OBJECT_ID(N'proj.TR_ReceiptLine_GoodsOnly') IS NOT NULL)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (33, N'0033_stock_lines_goods_only.sql', N'A stock adjustment or manual stock receipt line is refused at entry for an item that is not kept in stock.');
    PRINT 'Patch 0033 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0033 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
