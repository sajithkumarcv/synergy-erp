/* 0042_data_correction_india_attenuator_stock.sql
   Data (India): the 13 attenuator subcontract items held back in patch 0018 (waiting for the client) are not stock.
   Client answer 2026-12-10: none of them is stock, remove.
   Items: 10005, 10006, 10007, 10008, 10009, 10011, 10012, 10013 (air inlet / outlet attenuator parts),
          10014, 10015, 10016, 10017 (base frames / MS angle), 155002 (attenuator frame assembly weight).
   1. Their stock is taken out with ledger rows of type SVC-CORR (history stays).
   2. They are no longer marked stockable.
   Companies: India only (refuses to run on any other database). Needs patch 0041 recorded.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0042 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 42)
BEGIN
    PRINT 'Patch 0042 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0042 NOT run: this file is for SYNERPINDIA only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
IF NOT EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 41) AND DB_NAME() = N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0042 NOT run: patch 0041 is not recorded.', 16, 1);
    INSERT #patch_failed VALUES (4);
    SET NOEXEC ON;
END
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;

IF DB_NAME() <> N'SYNERPINDIA'
    THROW 50931, 'This script is for SYNERPINDIA only. Nothing changed.', 1;

DECLARE @Svc TABLE (ItemCode NVARCHAR(50) PRIMARY KEY);
INSERT @Svc VALUES (N'10005'), (N'10006'), (N'10007'), (N'10008'), (N'10009'), (N'10011'), (N'10012'), (N'10013'),
                   (N'10014'), (N'10015'), (N'10016'), (N'10017'), (N'155002');

IF (SELECT COUNT(*) FROM @Svc s JOIN proj.TBL_ITEM i ON i.ItemCode = s.ItemCode
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND ISNULL(t.IsStockable, 0) = 0) <> 13
    THROW 50932, 'One of the 13 attenuator items was not found or is not a service / subcontract type. Nothing changed.', 1;

BEGIN TRANSACTION;

-- 1. stock taken out, per item, job and pool
DECLARE @P TABLE (ItemId INT, JobId NVARCHAR(50), IsJobStock BIT, Qty DECIMAL(18,4), Val DECIMAL(18,4));
INSERT INTO @P (ItemId, JobId, IsJobStock, Qty, Val)
SELECT s.ItemId, s.JobId, s.IsJobStock, SUM(s.QtyIn - s.QtyOut), SUM((s.QtyIn - s.QtyOut) * s.UnitCost + ISNULL(s.ValueChange, 0))
FROM proj.TBL_STOCK_LEDGER s
JOIN proj.TBL_ITEM i ON i.ItemId = s.ItemId JOIN @Svc x ON x.ItemCode = i.ItemCode
GROUP BY s.ItemId, s.JobId, s.IsJobStock
HAVING SUM(s.QtyIn - s.QtyOut) > 0.0001;

INSERT INTO proj.TBL_STOCK_LEDGER (ItemId, TransDate, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, ValueChange, IsJobStock, JobId, CreatedBy)
SELECT p.ItemId, GETDATE(), 'SVC-CORR', 0, N'SVC-CORR-20261210', 0, p.Qty,
       CAST(ROUND(p.Val / p.Qty, 4) AS DECIMAL(18,4)),
       p.Qty * CAST(ROUND(p.Val / p.Qty, 4) AS DECIMAL(18,4)) - p.Val,
       p.IsJobStock, p.JobId, N'DATA_FIX_20261210'
FROM @P p;
DECLARE @n1 INT = @@ROWCOUNT;

UPDATE b
SET b.QtyOnHand = b.QtyOnHand - x.Qty, b.QtyJobStock = ISNULL(b.QtyJobStock, 0) - x.JobQty, b.UpdatedDate = GETDATE()
FROM proj.TBL_STOCK_BALANCE b
JOIN (SELECT ItemId, SUM(Qty) AS Qty, SUM(CASE WHEN IsJobStock = 1 THEN Qty ELSE 0 END) AS JobQty FROM @P GROUP BY ItemId) x ON x.ItemId = b.ItemId;

-- 2. no longer marked stockable (the item flag follows the item type)
UPDATE i SET i.IsStockable = 0, i.ModifiedBy = N'DATA_FIX_20261210', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i JOIN @Svc x ON x.ItemCode = i.ItemCode
WHERE i.IsStockable = 1;
DECLARE @n2 INT = @@ROWCOUNT;

COMMIT;

SELECT @n1 AS stock_pools_taken_out,
       (SELECT COUNT(DISTINCT ItemId) FROM @P) AS items_with_stock,
       CAST((SELECT ISNULL(SUM(Val), 0) FROM @P) AS DECIMAL(18,2)) AS stock_value_removed_inr,
       @n2 AS items_no_longer_stockable;

SELECT i.ItemCode, LEFT(i.ItemName, 45) AS ItemName, t.TypeName, i.IsStockable,
       CAST(ISNULL(b.QtyOnHand, 0) AS DECIMAL(18,4)) AS QtyOnHand
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId
LEFT JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = i.ItemId
WHERE i.ItemCode IN (SELECT ItemCode FROM @Svc)
ORDER BY i.ItemCode;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
SET XACT_ABORT OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 42)
    PRINT 'Patch 0042 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM i
                    JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = i.ItemId
                    WHERE i.ItemCode IN (N'10005', N'10006', N'10007', N'10008', N'10009', N'10011', N'10012', N'10013',
                                         N'10014', N'10015', N'10016', N'10017', N'155002')
                      AND (b.QtyOnHand > 0.0001 OR i.IsStockable = 1))
    AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM i
                    WHERE i.ItemCode IN (N'10005', N'10006', N'10007', N'10008', N'10009', N'10011', N'10012', N'10013',
                                         N'10014', N'10015', N'10016', N'10017', N'155002')
                      AND i.IsStockable = 1)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (42, N'0042_data_correction_india_attenuator_stock.sql', N'Data (India): stock of the 13 attenuator subcontract items taken out (client: not stock); not marked stockable.');
    PRINT 'Patch 0042 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0042 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
