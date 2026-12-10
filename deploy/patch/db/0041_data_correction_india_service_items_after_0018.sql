/* 0041_data_correction_india_service_items_after_0018.sql
   Data (India): follow-up to patch 0018, for service items received into stock after 01 Dec 2026.
   1. Stock taken out of three service items (ITM-0384916, 155011, 1275), with ledger rows of type SVC-CORR (history stays).
   2. Four goods typed as Service (1276 PVC drain pipe, 1277 PVC elbow, 1278 copper pipe, 1279 ODU stand) become Material
      and stockable. Their stock, receipts and prices are not touched.
   3. A service-type item still marked stockable (three items created before the item screen followed the item type)
      is no longer marked stockable.
   Companies: India only (refuses to run on any other database). Needs the general file (patch 0036 recorded).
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0041 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 41)
BEGIN
    PRINT 'Patch 0041 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0041 NOT run: this file is for SYNERPINDIA only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
IF NOT EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 36) AND DB_NAME() = N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0041 NOT run: the general file is not complete (patch 0036 is not recorded).', 16, 1);
    INSERT #patch_failed VALUES (4);
    SET NOEXEC ON;
END
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;

IF DB_NAME() <> N'SYNERPINDIA'
    THROW 50921, 'This script is for SYNERPINDIA only. Nothing changed.', 1;

DECLARE @Svc TABLE (ItemCode NVARCHAR(50) PRIMARY KEY);
INSERT @Svc VALUES (N'ITM-0384916'), (N'155011'), (N'1275');
DECLARE @Goods TABLE (ItemCode NVARCHAR(50) PRIMARY KEY);
INSERT @Goods VALUES (N'1276'), (N'1277'), (N'1278'), (N'1279');

IF (SELECT COUNT(*) FROM @Svc s JOIN proj.TBL_ITEM i ON i.ItemCode = s.ItemCode
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND ISNULL(t.IsStockable, 0) = 0) <> 3
    THROW 50922, 'One of the three service items was not found or is not a service type. Nothing changed.', 1;
IF (SELECT COUNT(*) FROM @Goods g JOIN proj.TBL_ITEM i ON i.ItemCode = g.ItemCode) <> 4
    THROW 50923, 'One of the four goods items was not found. Nothing changed.', 1;
IF NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_TYPE WHERE TypeName = N'Material' AND IsStockable = 1)
    THROW 50924, 'The item type Material is missing or keeps no stock. Nothing changed.', 1;

BEGIN TRANSACTION;

-- 1. stock of the three service items taken out, per item, job and pool
DECLARE @P TABLE (ItemId INT, JobId NVARCHAR(50), IsJobStock BIT, Qty DECIMAL(18,4), Val DECIMAL(18,4));
INSERT INTO @P (ItemId, JobId, IsJobStock, Qty, Val)
SELECT s.ItemId, s.JobId, s.IsJobStock, SUM(s.QtyIn - s.QtyOut), SUM((s.QtyIn - s.QtyOut) * s.UnitCost + ISNULL(s.ValueChange, 0))
FROM proj.TBL_STOCK_LEDGER s
JOIN proj.TBL_ITEM i ON i.ItemId = s.ItemId JOIN @Svc x ON x.ItemCode = i.ItemCode
GROUP BY s.ItemId, s.JobId, s.IsJobStock
HAVING SUM(s.QtyIn - s.QtyOut) > 0.0001;

INSERT INTO proj.TBL_STOCK_LEDGER (ItemId, TransDate, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, ValueChange, IsJobStock, JobId, CreatedBy)
SELECT p.ItemId, GETDATE(), 'SVC-CORR', 0, N'SVC-CORR-20261209', 0, p.Qty,
       CAST(ROUND(p.Val / p.Qty, 4) AS DECIMAL(18,4)),
       p.Qty * CAST(ROUND(p.Val / p.Qty, 4) AS DECIMAL(18,4)) - p.Val,
       p.IsJobStock, p.JobId, N'DATA_FIX_20261209'
FROM @P p;
DECLARE @n1 INT = @@ROWCOUNT;

UPDATE b
SET b.QtyOnHand = b.QtyOnHand - x.Qty, b.QtyJobStock = ISNULL(b.QtyJobStock, 0) - x.JobQty, b.UpdatedDate = GETDATE()
FROM proj.TBL_STOCK_BALANCE b
JOIN (SELECT ItemId, SUM(Qty) AS Qty, SUM(CASE WHEN IsJobStock = 1 THEN Qty ELSE 0 END) AS JobQty FROM @P GROUP BY ItemId) x ON x.ItemId = b.ItemId;

-- 2. four goods typed as Service become Material and stockable
UPDATE i
SET i.ItemTypeId = tn.ItemTypeId, i.IsStockable = 1, i.ModifiedBy = N'DATA_FIX_20261209', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN @Goods g ON g.ItemCode = i.ItemCode
JOIN proj.TBL_ITEM_TYPE o ON o.ItemTypeId = i.ItemTypeId AND ISNULL(o.IsStockable, 0) = 0
CROSS APPLY (SELECT TOP 1 ItemTypeId FROM proj.TBL_ITEM_TYPE WHERE TypeName = N'Material' AND IsStockable = 1 ORDER BY ItemTypeId) tn;
DECLARE @n2 INT = @@ROWCOUNT;

-- 3. a service-type item is not marked stockable (the item flag follows the item type)
UPDATE i SET i.IsStockable = 0, i.ModifiedBy = N'DATA_FIX_20261209', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND ISNULL(t.IsStockable, 0) = 0
WHERE i.IsStockable = 1
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_STOCK_BALANCE b WHERE b.ItemId = i.ItemId AND b.QtyOnHand > 0.0001);
DECLARE @n3 INT = @@ROWCOUNT;

COMMIT;

SELECT v.Correction, v.RowsChanged
FROM (VALUES (N'1 stock pools of service items taken out', @n1),
             (N'2 goods items changed from Service to Material', @n2),
             (N'3 service items no longer marked stockable', @n3)) v(Correction, RowsChanged);

SELECT i.ItemCode, LEFT(i.ItemName, 40) AS ItemName, t.TypeName, i.IsStockable,
       CAST(ISNULL(b.QtyOnHand, 0) AS DECIMAL(18,4)) AS QtyOnHand
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId
LEFT JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = i.ItemId
WHERE i.ItemCode IN (SELECT ItemCode FROM @Svc UNION SELECT ItemCode FROM @Goods)
ORDER BY i.ItemCode;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
SET XACT_ABORT OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 41)
    PRINT 'Patch 0041 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM i JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND ISNULL(t.IsStockable, 0) = 0
                    JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = i.ItemId AND b.QtyOnHand > 0.0001
                    WHERE i.ItemCode IN (N'ITM-0384916', N'155011', N'1275'))
    AND (SELECT COUNT(*) FROM proj.TBL_ITEM i JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.TypeName = N'Material' AND t.IsStockable = 1
         WHERE i.ItemCode IN (N'1276', N'1277', N'1278', N'1279') AND i.IsStockable = 1) = 4
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (41, N'0041_data_correction_india_service_items_after_0018.sql', N'Data (India): stock of 3 service items taken out, 4 goods items from Service to Material, service items not marked stockable.');
    PRINT 'Patch 0041 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0041 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
