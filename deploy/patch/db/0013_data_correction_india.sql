/* 0013_data_correction_india.sql
   Data (India): stockable items, two service POs, wire units, counting-unit conversions, BOM unit labels.
   Companies: India only.  Source: SYNERPINDIA_data_correction.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0013 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 13)
BEGIN
    PRINT 'Patch 0013 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0013 is for SYNERPINDIA only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- INDIA data correction (SYNERPINDIA only). Run after patches 0003-0012 and before the unit check and locks.
-- One transaction: everything or nothing. Safe to re-run. Changed rows carry ModifiedBy / CreatedBy = 'DATA_FIX_20261201'.
-- Confirmed on 2026-12-01: EA, NOS and PCS are the same counting unit (1 = 1).

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;

IF DB_NAME() <> N'SYNERPINDIA'
    THROW 50900, 'Wrong database: this script is for SYNERPINDIA only.', 1;

DECLARE @n1 INT, @n2 INT, @n3 INT, @n4 INT, @n5 INT, @n6 INT, @n7 INT;
DECLARE @mtr INT = (SELECT UomId FROM proj.TBL_ITEM_UOM WHERE UomCode = N'MTR');
IF @mtr IS NULL THROW 50902, 'Unit MTR not found. Nothing changed.', 1;

BEGIN TRANSACTION;

-- 1. Goods items marked "not stockable" (the item screen and import defaulted to No)
UPDATE i SET i.IsStockable = 1, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
WHERE i.IsStockable = 0;
SET @n1 = @@ROWCOUNT;

-- 2. PO-26-0096 and PO-26-0097: service receipts confirmed on 25 Aug did not mark the PO received
UPDATE l SET l.ReceivedQty = s.Qty, l.LineStatus = N'Received', l.ModifiedBy = N'DATA_FIX_20261201', l.ModifiedDate = GETDATE()
FROM proj.TBL_PURCHASE_ORDER_LINE l
JOIN proj.TBL_PURCHASE_ORDER p ON p.PoId = l.PoId AND p.PoNumber IN (N'PO-26-0096', N'PO-26-0097')
CROSS APPLY (SELECT SUM(x.CompletedQty) AS Qty FROM proj.TBL_SRV_LINE x
             JOIN proj.TBL_SRV_HEADER h ON h.SrvId = x.SrvId AND h.IsActive = 1 AND h.Status = N'Confirmed'
             WHERE x.PoLineId = l.PoLineId AND x.IsActive = 1) s
WHERE l.IsActive = 1 AND ISNULL(l.ReceivedQty, 0) = 0 AND s.Qty > 0 AND s.Qty <= l.OrderedQty;
SET @n2 = @@ROWCOUNT;

UPDATE p SET p.Status = N'Received', p.ModifiedBy = N'DATA_FIX_20261201', p.ModifiedDate = GETDATE()
FROM proj.TBL_PURCHASE_ORDER p
WHERE p.PoNumber IN (N'PO-26-0096', N'PO-26-0097') AND p.Status IN (N'Approved', N'Sent', N'Partial')
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE l WHERE l.PoId = p.PoId AND l.IsActive = 1 AND ISNULL(l.ReceivedQty, 0) < l.OrderedQty);

-- 3. Copper wire items set up with base unit Numbers but bought in metres. No stock; only items whose lines are all in metres.
UPDATE i SET i.BaseUomId = @mtr, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_UOM b ON b.UomId = i.BaseUomId AND b.UomCode = N'NOS'
WHERE i.ItemCode IN (N'11800104', N'11800111', N'11800112', N'11800113', N'11800114',
                     N'1180074', N'1180075', N'1180076', N'1180077', N'1180078', N'1180079',
                     N'1180083', N'1180084', N'1180085', N'1180086', N'1180087', N'1180088',
                     N'1180089', N'1180090', N'1180091', N'1180092', N'1180093', N'1181102', N'1181103')
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER s           WHERE s.ItemId = i.ItemId)
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_BOM_DETAILS x            WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr)
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_REQUEST_LINE x  WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr AND ISNULL(x.LineStatus, '') <> 'Cancelled')
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE x    WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr AND ISNULL(x.LineStatus, '') <> 'Cancelled')
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_GRN_DETAIL x             WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr)
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET_ITEM x        WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr);
SET @n3 = @@ROWCOUNT;

-- 4. Item 137580: received 100 metres, base unit changed to Roll afterwards, every line is in metres. Back to metres.
UPDATE i SET i.BaseUomId = @mtr, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_UOM b ON b.UomId = i.BaseUomId AND b.UomCode = N'ROLL'
WHERE i.ItemCode = N'137580'
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c    WHERE c.ItemId = i.ItemId)
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_BOM_DETAILS x            WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr)
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_REQUEST_LINE x  WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr AND ISNULL(x.LineStatus, '') <> 'Cancelled')
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE x    WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr AND ISNULL(x.LineStatus, '') <> 'Cancelled')
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_GRN_DETAIL x             WHERE x.ItemId = i.ItemId AND x.IsActive = 1 AND x.UomId <> @mtr);
SET @n4 = @@ROWCOUNT;

-- 5. Conversions between the counting units EA / NOS / PCS (1 = 1), for every goods item with a line in another of them
INSERT INTO proj.TBL_ITEM_UOM_CONVERSION (ItemId, FromUomId, ToUomId, ConversionFactor, IsActive, CreatedBy, CreatedDate)
SELECT x.ItemId, x.UomId, i.BaseUomId, 1, 1, N'DATA_FIX_20261201', GETDATE()
FROM (SELECT ItemId, UomId FROM proj.TBL_BOM_DETAILS           WHERE IsActive = 1
      UNION SELECT ItemId, UomId FROM proj.TBL_PURCHASE_REQUEST_LINE WHERE IsActive = 1
      UNION SELECT ItemId, UomId FROM proj.TBL_PURCHASE_ORDER_LINE   WHERE IsActive = 1
      UNION SELECT ItemId, UomId FROM proj.TBL_GRN_DETAIL            WHERE IsActive = 1) x
JOIN proj.TBL_ITEM      i ON i.ItemId = x.ItemId
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
JOIN proj.TBL_ITEM_UOM  f ON f.UomId = x.UomId     AND f.UomCode IN (N'EA', N'NOS', N'PCS')
JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId AND b.UomCode IN (N'EA', N'NOS', N'PCS')
WHERE x.UomId <> i.BaseUomId
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = x.ItemId AND c.FromUomId = x.UomId AND c.ToUomId = i.BaseUomId);
SET @n5 = @@ROWCOUNT;

-- 6. BOM lines labelled with another counting unit than all their PR lines: take the PR unit (same quantity)
UPDATE d SET d.UomId = x.UomId, d.ModifiedBy = N'DATA_FIX_20261201', d.ModifiedDate = GETDATE()
FROM proj.TBL_BOM_DETAILS d
CROSS APPLY (SELECT MIN(l.UomId) AS UomId, COUNT(DISTINCT l.UomId) AS Units
             FROM proj.TBL_PURCHASE_REQUEST_LINE l
             JOIN proj.TBL_PURCHASE_REQUEST p ON p.PrId = l.PrId AND p.IsActive = 1 AND p.Status NOT IN (N'Cancelled', N'Rejected')
             WHERE l.BomDetailId = d.BomId AND l.ItemId = d.ItemId AND l.IsActive = 1 AND ISNULL(l.LineStatus, '') <> 'Cancelled') x
JOIN proj.TBL_ITEM_UOM a ON a.UomId = x.UomId AND a.UomCode IN (N'EA', N'NOS', N'PCS')
JOIN proj.TBL_ITEM_UOM c ON c.UomId = d.UomId AND c.UomCode IN (N'EA', N'NOS', N'PCS')
WHERE d.IsActive = 1 AND x.Units = 1 AND x.UomId <> d.UomId;
SET @n6 = @@ROWCOUNT;

-- 7. Real services marked stockable (security, medical check, training, machine hire). None has stock.
UPDATE i SET i.IsStockable = 0, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 0
WHERE i.ItemCode IN (N'ITM-038330', N'ITM-038331', N'ITM-038349', N'ITM-038350', N'34927') AND i.IsStockable = 1
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_STOCK_BALANCE b WHERE b.ItemId = i.ItemId AND b.QtyOnHand > 0);
SET @n7 = @@ROWCOUNT;

COMMIT;

SELECT v.Correction, v.RowsChanged
FROM (VALUES (N'1 goods items set to stockable', @n1), (N'2 service PO lines marked received', @n2),
             (N'3 wire items changed to metres', @n3), (N'4 item 137580 back to metres', @n4),
             (N'5 counting-unit conversions added', @n5), (N'6 BOM unit labels corrected', @n6),
             (N'7 real services set to not stockable', @n7)) v(Correction, RowsChanged);
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 13)
    PRINT 'Patch 0013 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM i JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1 WHERE i.IsStockable = 0) AND NOT EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE l JOIN proj.TBL_PURCHASE_ORDER p ON p.PoId = l.PoId WHERE p.PoNumber IN (N'PO-26-0096', N'PO-26-0097') AND l.IsActive = 1 AND ISNULL(l.ReceivedQty, 0) = 0))
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (13, N'0013_data_correction_india.sql', N'Data (India): stockable items, two service POs, wire units, counting-unit conversions, BOM unit labels.');
    PRINT 'Patch 0013 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0013 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
