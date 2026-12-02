/* 0014_data_correction_uae.sql
   Data (UAE): stockable items, counting-unit conversions, supplier countries.
   Companies: UAE only.  Source: SYNERPUAE_data_correction.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0014 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 14)
BEGIN
    PRINT 'Patch 0014 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPUAE'
BEGIN
    RAISERROR('Patch 0014 is for SYNERPUAE only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- UAE data correction (SYNERPUAE only). Run after patches 0003-0012 and before the unit check and locks.
-- One transaction: everything or nothing. Safe to re-run. Changed rows carry ModifiedBy / CreatedBy = 'DATA_FIX_20261201'.
-- Confirmed on 2026-12-01: EA, NOS and PCS are the same counting unit (1 = 1).

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;

IF DB_NAME() <> N'SYNERPUAE'
    THROW 50900, 'Wrong database: this script is for SYNERPUAE only.', 1;

DECLARE @n1 INT, @n2 INT, @n3 INT, @n4 INT, @n5 INT, @n6 INT;

-- supplier corrections prepared first (nothing is changed yet)
-- The old system's country numbers were copied as they were; most UAE suppliers show Afghanistan.
-- Each non-UAE supplier was matched from its own address. Not changed: SupplierId 2117 (address shows no country).
DECLARE @Fix TABLE (SupplierId INT PRIMARY KEY, OldCountryId INT, Country NVARCHAR(100));

-- shown as Algeria / Aruba / Austria ... (old system numbers)
INSERT INTO @Fix (SupplierId, OldCountryId, Country) VALUES
(1879, 3,N'Saudi Arabia'),(1967, 3,N'Saudi Arabia'),
(1761,11,N'India'),(1835,11,N'India'),(1926,11,N'India'),(1937,11,N'India'),(1956,11,N'India'),(1969,11,N'India'),
(1974,11,N'India'),(1984,11,N'India'),(2008,11,N'India'),(2016,11,N'India'),(2155,11,N'India'),(2162,11,N'India'),
(1996,13,N'Germany'),(1758,14,N'Egypt'),(2143,15,N'France'),(1884,20,N'Netherlands'),(1944,29,N'United States'),
(1805,37,N'Singapore'),
(1787,38,N'China'),(1794,38,N'China'),(1811,38,N'China'),(1951,38,N'China'),(1963,38,N'China'),(2080,38,N'China'),
(1793,46,N'Czech Republic (Czechia)'),
-- shown as Afghanistan, address outside the UAE
(1932,1,N'Saudi Arabia'),(2043,1,N'Saudi Arabia'),(2062,1,N'Saudi Arabia'),(2097,1,N'India'),(2056,1,N'United Kingdom');

-- every other migrated supplier shown as Afghanistan is in the UAE
INSERT INTO @Fix (SupplierId, OldCountryId, Country)
SELECT s.SupplierId, 1, N'United Arab Emirates'
FROM proj.TBL_SUPPLIER s
WHERE s.CountryId = 1 AND s.CreatedBy = N'MIGRATION' AND s.SupplierId <> 2117
  AND s.SupplierId NOT IN (SELECT SupplierId FROM @Fix);

IF EXISTS (SELECT 1 FROM @Fix f WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_COUNTRY c WHERE c.CountryName = f.Country))
    THROW 50901, 'A country name was not found. Nothing changed.', 1;

BEGIN TRANSACTION;

-- 1. Goods items marked "not stockable" (the item screen and import defaulted to No)
UPDATE i SET i.IsStockable = 1, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
WHERE i.IsStockable = 0;
SET @n1 = @@ROWCOUNT;

-- 2. Conversions between the counting units EA / NOS / PCS (1 = 1), for every goods item with a line in another of them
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
SET @n2 = @@ROWCOUNT;

-- 3 and 4. Supplier countries and their addresses


    UPDATE s
    SET    s.CountryId = c.CountryId, s.ModifiedBy = N'DATA_FIX_20261201', s.ModifiedDate = GETDATE()
    FROM   proj.TBL_SUPPLIER s
    JOIN   @Fix f             ON f.SupplierId = s.SupplierId AND f.OldCountryId = s.CountryId
    JOIN   proj.TBL_COUNTRY c ON c.CountryName = f.Country
    WHERE  s.CreatedBy = N'MIGRATION';

    SET @n3 = @@ROWCOUNT;

    -- their addresses that carry the same wrong country (or Afghanistan) follow the supplier
    UPDATE a
    SET    a.CountryId = s.CountryId
    FROM   proj.TBL_SUPPLIER_ADDRESS a
    JOIN   proj.TBL_SUPPLIER s ON s.SupplierId = a.SupplierId AND s.CreatedBy = N'MIGRATION'
    LEFT   JOIN @Fix f         ON f.SupplierId = a.SupplierId
    WHERE  s.CountryId <> 1 AND a.CountryId <> s.CountryId
      AND  (a.CountryId = 1 OR a.CountryId = f.OldCountryId);

    SET @n4 = @@ROWCOUNT;

-- 5. Copper wire items 161006 to 161027: imported with blank flag cells, which the old import read as "No"
UPDATE i SET i.IsActive = 1, i.IsPurchasable = 1, i.IsSaleable = 1, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
WHERE i.ItemCode IN (N'161006', N'161007', N'161008', N'161009', N'161010', N'161011', N'161012', N'161013', N'161014', N'161015', N'161016',
                     N'161017', N'161018', N'161019', N'161020', N'161021', N'161022', N'161023', N'161024', N'161025', N'161026', N'161027')
  AND (i.IsActive = 0 OR i.IsPurchasable = 0 OR i.IsSaleable = 0);
SET @n5 = @@ROWCOUNT;

-- 6. Machine hire item marked stockable
UPDATE i SET i.IsStockable = 0, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 0
WHERE i.ItemCode = N'34927' AND i.IsStockable = 1
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_STOCK_BALANCE b WHERE b.ItemId = i.ItemId AND b.QtyOnHand > 0);
SET @n6 = @@ROWCOUNT;

COMMIT;

SELECT v.Correction, v.RowsChanged
FROM (VALUES (N'1 goods items set to stockable', @n1), (N'2 counting-unit conversions added', @n2),
             (N'3 supplier countries corrected', @n3), (N'4 supplier addresses corrected', @n4),
             (N'5 wire items made active, purchasable, saleable', @n5), (N'6 machine hire set to not stockable', @n6)) v(Correction, RowsChanged);

-- Item 112209 (MS plate 3.7 mm) is on the same PR as 27 "Set" against base "EA".
-- Run the statement below ONLY if 27 Set means 27 plates.
/*
INSERT INTO proj.TBL_ITEM_UOM_CONVERSION (ItemId, FromUomId, ToUomId, ConversionFactor, IsActive, CreatedBy, CreatedDate)
SELECT i.ItemId, f.UomId, i.BaseUomId, 1, 1, N'DATA_FIX_20261201', GETDATE()
FROM proj.TBL_ITEM i
JOIN proj.TBL_ITEM_UOM f ON f.UomCode = N'SET'
WHERE i.ItemCode = N'112209'
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                  WHERE c.ItemId = i.ItemId AND c.FromUomId = f.UomId AND c.ToUomId = i.BaseUomId);
*/
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 14)
    PRINT 'Patch 0014 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM i JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1 WHERE i.IsStockable = 0) AND NOT EXISTS (SELECT 1 FROM proj.TBL_SUPPLIER WHERE CountryId = 1 AND CreatedBy = N'MIGRATION' AND SupplierId <> 2117))
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (14, N'0014_data_correction_uae.sql', N'Data (UAE): stockable items, counting-unit conversions, supplier countries.');
    PRINT 'Patch 0014 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0014 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
