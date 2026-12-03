/* 0034_data_correction_india_bom_units.sql
   Data (India): unused items take the unit all their lines use; BOM lines with nothing raised take the item unit.
   Companies: India only.  Source: SYNERPINDIA_bom_lines_to_item_unit.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0034 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 34)
BEGIN
    PRINT 'Patch 0034 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0034 is for SYNERPINDIA only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- India data correction (SYNERPINDIA only), decided 03 Dec.
-- 1. An item that never had stock and whose every live document line uses ONE other unit gets that unit as its own
--    (e.g. copper wire counted in NOS while every BOM / PR line is in MTR). No quantity changes meaning.
--    Its purchase / sales unit follows when it was the old unit or has no conversion.
-- 2. Then BOM lines that nothing has been raised from yet (no PR line that is not cancelled, no issue request,
--    no PO quantity) and whose unit has no conversion to the item unit take the item unit.
--    The quantity number is NOT changed (30 NOS becomes 30 FT). Draft and approved BOMs alike.
--    Lines already partly raised keep their unit (they wait for the unit answers).
-- Run after the general file and after 5_INDIA_goods_items. One transaction. Safe to re-run.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
IF DB_NAME() <> N'SYNERPINDIA'
    THROW 50919, 'This script is for SYNERPINDIA only. Nothing changed.', 1;

DECLARE @I TABLE (ItemId INT PRIMARY KEY, ItemCode NVARCHAR(50), OldUomId INT, NewUomId INT);
INSERT @I
SELECT i.ItemId, i.ItemCode, i.BaseUomId, MIN(x.UomId)
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
CROSS APPLY proj.fn_ItemUnitUse(i.ItemId) x
WHERE i.IsActive = 1 AND NOT EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER s WHERE s.ItemId = i.ItemId)
GROUP BY i.ItemId, i.ItemCode, i.BaseUomId
HAVING COUNT(DISTINCT x.UomId) = 1 AND MIN(x.UomId) <> i.BaseUomId;

DECLARE @L TABLE (BomId INT PRIMARY KEY, NewUomId INT);

BEGIN TRANSACTION;
UPDATE i SET i.BaseUomId = n.NewUomId,
       i.PurchaseUomId = CASE WHEN i.PurchaseUomId IS NULL THEN NULL WHEN i.PurchaseUomId = n.OldUomId OR NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = i.ItemId AND c.FromUomId = i.PurchaseUomId AND c.ToUomId = n.NewUomId AND c.IsActive = 1) THEN n.NewUomId ELSE i.PurchaseUomId END,
       i.SalesUomId    = CASE WHEN i.SalesUomId IS NULL THEN NULL WHEN i.SalesUomId = n.OldUomId OR NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = i.ItemId AND c.FromUomId = i.SalesUomId AND c.ToUomId = n.NewUomId AND c.IsActive = 1) THEN n.NewUomId ELSE i.SalesUomId END,
       i.ModifiedBy = N'DATA_FIX_20261203', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i JOIN @I n ON n.ItemId = i.ItemId;
DECLARE @n1 INT = @@ROWCOUNT;

INSERT @L
SELECT d.BomId, i.BaseUomId
FROM proj.TBL_BOM_DETAILS d
JOIN proj.TBL_BOM_HEADER h ON h.BomHeaderId = d.BomHeaderId AND h.IsActive = 1
JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
WHERE d.IsActive = 1 AND d.UomId <> i.BaseUomId
  AND ISNULL(d.IsrCreatedQty, 0) = 0 AND ISNULL(d.PoCreatedQty, 0) = 0
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_REQUEST_LINE pl JOIN proj.TBL_PURCHASE_REQUEST p ON p.PrId = pl.PrId
                  WHERE pl.BomDetailId = d.BomId AND pl.IsActive = 1 AND ISNULL(pl.LineStatus, '') <> 'Cancelled'
                    AND p.IsActive = 1 AND p.Status NOT IN ('Cancelled', 'Rejected'))
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = i.ItemId AND c.FromUomId = d.UomId
                  AND c.ToUomId = i.BaseUomId AND c.IsActive = 1 AND c.ConversionFactor <> 0);
UPDATE d SET d.UomId = l.NewUomId, d.ModifiedBy = N'DATA_FIX_20261203', d.ModifiedDate = GETDATE()
FROM proj.TBL_BOM_DETAILS d JOIN @L l ON l.BomId = d.BomId;
DECLARE @n2 INT = @@ROWCOUNT;
COMMIT;

SELECT v.Correction, v.RowsChanged FROM (VALUES (N'1 items given the unit all their lines use', @n1), (N'2 BOM lines set to the item unit', @n2)) v(Correction, RowsChanged);
SELECT n.ItemCode, o.UomCode AS [Unit was], u.UomCode AS [Unit now] FROM @I n JOIN proj.TBL_ITEM_UOM o ON o.UomId = n.OldUomId JOIN proj.TBL_ITEM_UOM u ON u.UomId = n.NewUomId ORDER BY n.ItemCode;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 34)
    PRINT 'Patch 0034 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (NOT EXISTS (SELECT 1 FROM proj.TBL_BOM_DETAILS d JOIN proj.TBL_BOM_HEADER h ON h.BomHeaderId = d.BomHeaderId AND h.IsActive = 1 JOIN proj.TBL_ITEM i ON i.ItemId = d.ItemId JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1 WHERE d.IsActive = 1 AND d.UomId <> i.BaseUomId AND ISNULL(d.IsrCreatedQty, 0) = 0 AND ISNULL(d.PoCreatedQty, 0) = 0 AND NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_REQUEST_LINE pl JOIN proj.TBL_PURCHASE_REQUEST p ON p.PrId = pl.PrId WHERE pl.BomDetailId = d.BomId AND pl.IsActive = 1 AND ISNULL(pl.LineStatus, '') <> 'Cancelled' AND p.IsActive = 1 AND p.Status NOT IN ('Cancelled', 'Rejected')) AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = i.ItemId AND c.FromUomId = d.UomId AND c.ToUomId = i.BaseUomId AND c.IsActive = 1 AND c.ConversionFactor <> 0)))
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (34, N'0034_data_correction_india_bom_units.sql', N'Data (India): unused items take the unit all their lines use; BOM lines with nothing raised take the item unit.');
    PRINT 'Patch 0034 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0034 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
