-- 2026-12-01b  A goods line in a unit with no conversion is refused when it is entered.
--
-- Fault: BOM, PR and PO lines accepted any unit. The refusal came only at GRN ("No UOM conversion defined"),
--        after the PO was already raised.
-- Fix:   one trigger on each of the three line tables, so every entry path is covered (screens, import,
--        copy BOM, BOM from budget). Only goods (item type stockable) are checked.
--        A line that already has a wrong unit can still be updated, as long as its item and unit stay the same.
-- UAE: add the conversions for PR-26-0153 as well, otherwise a PO line for those 7 items is refused by this check.
-- Order: SYNERP first, then each company database. Safe to re-run.

SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER TRIGGER proj.TR_BomDetail_UomCheck ON proj.TBL_BOM_DETAILS AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(400);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': no unit conversion from ', u.UomCode, N' to ', b.UomCode,
           N'. Use unit ', b.UomCode, N', or add the conversion on the item page (UOM Conversions).')
    FROM inserted n
    LEFT JOIN deleted o         ON o.BomId = n.BomId
    JOIN proj.TBL_ITEM      i   ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t   ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u   ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b   ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.BomId IS NULL OR ISNULL(o.UomId, 0) <> n.UomId OR ISNULL(o.ItemId, 0) <> n.ItemId)
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = n.ItemId AND c.FromUomId = n.UomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50960, @Msg, 1;
END
GO
CREATE OR ALTER TRIGGER proj.TR_PrLine_UomCheck ON proj.TBL_PURCHASE_REQUEST_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(400);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': no unit conversion from ', u.UomCode, N' to ', b.UomCode,
           N'. Use unit ', b.UomCode, N', or add the conversion on the item page (UOM Conversions).')
    FROM inserted n
    LEFT JOIN deleted o         ON o.PrLineId = n.PrLineId
    JOIN proj.TBL_ITEM      i   ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t   ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u   ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b   ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.PrLineId IS NULL OR ISNULL(o.UomId, 0) <> n.UomId OR ISNULL(o.ItemId, 0) <> n.ItemId)
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = n.ItemId AND c.FromUomId = n.UomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50960, @Msg, 1;
END
GO
CREATE OR ALTER TRIGGER proj.TR_PoLine_UomCheck ON proj.TBL_PURCHASE_ORDER_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(400);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': no unit conversion from ', u.UomCode, N' to ', b.UomCode,
           N'. Use unit ', b.UomCode, N', or add the conversion on the item page (UOM Conversions).')
    FROM inserted n
    LEFT JOIN deleted o         ON o.PoLineId = n.PoLineId
    JOIN proj.TBL_ITEM      i   ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t   ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u   ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b   ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.PoLineId IS NULL OR ISNULL(o.UomId, 0) <> n.UomId OR ISNULL(o.ItemId, 0) <> n.ItemId)
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = n.ItemId AND c.FromUomId = n.UomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50960, @Msg, 1;
END
GO
