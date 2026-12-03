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
