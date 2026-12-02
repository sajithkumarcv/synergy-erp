/* 0018_data_correction_india_service_stock.sql
   Data (India): service and subcontract stock taken out; service receipts created.
   Companies: India only.  Source: SYNERPINDIA_service_stock_correction.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0018 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 18)
BEGIN
    PRINT 'Patch 0018 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0018 is for SYNERPINDIA only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- INDIA data correction: service and subcontract work held as stock (SYNERPINDIA only).
-- Run after patch 0017 (2026-12-01e). One transaction: everything or nothing. Safe to re-run.
--  1. The stock of the listed service items is taken out with ledger rows of type SVC-CORR (history stays).
--  2. A Service Receipt is created for each GRN that received them (the PO quantity is not changed).
-- Not included: items that look like physical goods, or need the client's answer
--  (see Synergy_India_item_types_to_confirm.xlsx). Their stock stays as it is.

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;

IF DB_NAME() <> N'SYNERPINDIA'
    THROW 50900, 'Wrong database: this script is for SYNERPINDIA only.', 1;
IF OBJECT_ID(N'proj.sp_CreateSrvFromGrn') IS NULL
    THROW 50901, 'Run patch 0017 (service items without stock) first. Nothing changed.', 1;

DECLARE @I TABLE (ItemId INT PRIMARY KEY);
INSERT INTO @I (ItemId)
SELECT i.ItemId FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND ISNULL(t.IsStockable, 0) = 0
WHERE i.ItemCode IN (
N'137294', N'155003', N'155004', N'155010', N'155012', N'155013', N'155014', N'15590', N'1600066', N'1600077',
N'160009', N'1600093', N'1600095', N'160010', N'20000', N'20001', N'20007', N'2378', N'23FA', N'3088', N'34927',
N'3668', N'4001', N'4002', N'5438', N'558455', N'5598', N'5996', N'BLASTING & PRIME', N'HYD20 ENC', N'Hyd21 ENC',
N'ITM-038330', N'ITM-038331', N'ITM-038349', N'ITM-038350', N'SC ATTN', N'SC C&B', N'SC D.ATN', N'SC DWL', N'SC INS',
N'SC SL', N'TRANS HYD', N'TRANS MYS', N'transport');

BEGIN TRANSACTION;

-- stock held per item, job and pool, with its value
DECLARE @P TABLE (ItemId INT, JobId NVARCHAR(50), IsJobStock BIT, Qty DECIMAL(18,4), Val DECIMAL(18,4));
INSERT INTO @P (ItemId, JobId, IsJobStock, Qty, Val)
SELECT s.ItemId, s.JobId, s.IsJobStock, SUM(s.QtyIn - s.QtyOut), SUM((s.QtyIn - s.QtyOut) * s.UnitCost + ISNULL(s.ValueChange, 0))
FROM proj.TBL_STOCK_LEDGER s JOIN @I i ON i.ItemId = s.ItemId
GROUP BY s.ItemId, s.JobId, s.IsJobStock
HAVING SUM(s.QtyIn - s.QtyOut) > 0.0001;

INSERT INTO proj.TBL_STOCK_LEDGER (ItemId, TransDate, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, ValueChange, IsJobStock, JobId, CreatedBy)
SELECT p.ItemId, GETDATE(), 'SVC-CORR', 0, N'SVC-CORR-20261201', 0, p.Qty,
       CAST(ROUND(p.Val / p.Qty, 4) AS DECIMAL(18,4)),
       p.Qty * CAST(ROUND(p.Val / p.Qty, 4) AS DECIMAL(18,4)) - p.Val,
       p.IsJobStock, p.JobId, N'DATA_FIX_20261201'
FROM @P p;
DECLARE @rows INT = @@ROWCOUNT;

UPDATE b
SET b.QtyOnHand = b.QtyOnHand - x.Qty, b.QtyJobStock = ISNULL(b.QtyJobStock, 0) - x.JobQty, b.UpdatedDate = GETDATE()
FROM proj.TBL_STOCK_BALANCE b
JOIN (SELECT ItemId, SUM(Qty) AS Qty, SUM(CASE WHEN IsJobStock = 1 THEN Qty ELSE 0 END) AS JobQty FROM @P GROUP BY ItemId) x ON x.ItemId = b.ItemId;

-- service receipts for the GRNs that brought these items in
DECLARE @before INT = (SELECT COUNT(*) FROM proj.TBL_SRV_HEADER WHERE GrnId IS NOT NULL);
DECLARE @g INT;
DECLARE c CURSOR LOCAL STATIC FOR
    SELECT DISTINCT h.GrnId FROM proj.TBL_GRN_HEADER h
    JOIN proj.TBL_GRN_DETAIL d ON d.GrnId = h.GrnId AND d.IsActive = 1
    JOIN @I i ON i.ItemId = d.ItemId
    WHERE h.IsActive = 1 AND h.Status IN ('Received', 'Invoiced')
    ORDER BY h.GrnId;
OPEN c;
FETCH NEXT FROM c INTO @g;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC proj.sp_CreateSrvFromGrn @g, N'DATA_FIX_20261201';
    FETCH NEXT FROM c INTO @g;
END
CLOSE c; DEALLOCATE c;

-- the item flag follows the item type: a service item is not marked stockable
UPDATE i SET i.IsStockable = 0, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i JOIN @I x ON x.ItemId = i.ItemId WHERE i.IsStockable = 1;

COMMIT;

SELECT @rows AS stock_pools_taken_out,
       (SELECT COUNT(DISTINCT ItemId) FROM @P) AS items,
       CAST((SELECT ISNULL(SUM(Val), 0) FROM @P) AS DECIMAL(18,2)) AS stock_value_removed,
       (SELECT COUNT(*) FROM proj.TBL_SRV_HEADER WHERE GrnId IS NOT NULL) - @before AS service_receipts_created;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 18)
    PRINT 'Patch 0018 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (NOT EXISTS (SELECT 1 FROM proj.TBL_STOCK_BALANCE b JOIN proj.TBL_ITEM i ON i.ItemId = b.ItemId WHERE i.ItemCode IN (N'4001', N'HYD20 ENC', N'TRANS HYD', N'15590') AND b.QtyOnHand > 0.0001))
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (18, N'0018_data_correction_india_service_stock.sql', N'Data (India): service and subcontract stock taken out; service receipts created.');
    PRINT 'Patch 0018 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0018 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
