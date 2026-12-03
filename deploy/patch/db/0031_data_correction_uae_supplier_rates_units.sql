/* 0031_data_correction_uae_supplier_rates_units.sql
   Data (UAE): supplier AH-2117 country, rates of INR, SAR, SGD and QAR, unit conversions for 6 request lines.
   Companies: UAE only.  Source: SYNERPUAE_supplier_rates_units_correction.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0031 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 31)
BEGIN
    PRINT 'Patch 0031 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPUAE'
BEGIN
    RAISERROR('Patch 0031 is for SYNERPUAE only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- UAE data correction (SYNERPUAE only), decided 02 Dec: supplier country, three exchange rates, six unit answers.
-- Run after the UAE data file and the general file. One transaction. Safe to re-run.
--  1. Supplier AH-2117 "Al Hilal" is in the United Arab Emirates (its address only said "S").
--  2. Rates, dirhams for ONE unit. SAR (3.6725 / 3.75) and QAR (3.6725 / 3.64) are pegged to the dollar. INR 0.0385 and SGD 2.70
--     are the rates given by you on 02 Dec; they can be changed later under Admin > Currency.
--     INR was 26.0, SGD 0.0245 and SAR 1.0 (wrong), QAR 1.01 (slightly off). No order, job or supplier uses them yet.
--  3. Unit conversions (line unit -> item unit):
--       PR-26-0153  MS plate 3.7 mm (112209): 27 SET counted as 27 plates (1 SET = 1 EA)
--       PR-26-0015  conduits 151064-151067: 1 roll = 30 m (100 ft), 1 MTR = 0.033333 ROLL
--       PR-26-0015  neoprene sheet 151114: 2 NOS counted as 2 rolls (1 NOS = 1 ROLL)
--     The 14 heat-shrink / ferrule-tube lines of PR-26-0015 still wait for the metres in a roll.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
IF DB_NAME() <> N'SYNERPUAE'
    THROW 50916, 'This script is for SYNERPUAE only. Nothing changed.', 1;

DECLARE @Sid INT = (SELECT SupplierId FROM proj.TBL_SUPPLIER WHERE SupplierCode = N'AH-2117');
DECLARE @Uae INT = (SELECT CountryId FROM proj.TBL_COUNTRY WHERE CountryName = N'United Arab Emirates');
DECLARE @Afg INT = (SELECT CountryId FROM proj.TBL_COUNTRY WHERE CountryName = N'Afghanistan');
IF @Sid IS NULL OR @Uae IS NULL THROW 50917, 'Supplier AH-2117 or the country UAE was not found. Nothing changed.', 1;

DECLARE @r TABLE (ShortName NVARCHAR(10) PRIMARY KEY, Rate DECIMAL(18,6));
INSERT @r VALUES (N'INR', 0.038500), (N'SAR', 0.979333), (N'SGD', 2.700000), (N'QAR', 1.008929);

DECLARE @u TABLE (ItemCode NVARCHAR(50), FromUom NVARCHAR(20), Factor DECIMAL(18,6), ItemUom NVARCHAR(20));
INSERT @u VALUES (N'112209', N'SET', 1.000000, N'EA'), (N'151064', N'MTR', 0.033333, N'ROLL'), (N'151065', N'MTR', 0.033333, N'ROLL'),
                 (N'151066', N'MTR', 0.033333, N'ROLL'), (N'151067', N'MTR', 0.033333, N'ROLL'), (N'151114', N'NOS', 1.000000, N'ROLL');
IF EXISTS (SELECT 1 FROM @u x WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM i JOIN proj.TBL_ITEM_UOM b ON b.UomId = i.BaseUomId
                                                 JOIN proj.TBL_ITEM_UOM f ON f.UomCode = x.FromUom
                                                 WHERE i.ItemCode = x.ItemCode AND b.UomCode = x.ItemUom))
    THROW 50918, 'An item or unit of the list does not match the database. Nothing changed.', 1;

BEGIN TRANSACTION;
UPDATE proj.TBL_SUPPLIER SET CountryId = @Uae, ModifiedBy = N'DATA_FIX_20261202', ModifiedDate = GETDATE() WHERE SupplierId = @Sid AND CountryId <> @Uae;
DECLARE @n1 INT = @@ROWCOUNT;
UPDATE proj.TBL_SUPPLIER_ADDRESS SET CountryId = @Uae, ModifiedBy = N'DATA_FIX_20261202', ModifiedDate = GETDATE() WHERE SupplierId = @Sid AND CountryId = @Afg;
DECLARE @n2 INT = @@ROWCOUNT;

UPDATE c SET c.ExchangeRate = r.Rate, c.ModifiedBy = N'DATA_FIX_20261202', c.ModifiedDate = GETDATE()
FROM proj.TBL_CURRENCY c JOIN @r r ON r.ShortName = c.ShortName
WHERE ISNULL(c.IsBaseCurrency, 0) = 0 AND c.ExchangeRate <> r.Rate;
DECLARE @n3 INT = @@ROWCOUNT;

INSERT proj.TBL_ITEM_UOM_CONVERSION (ItemId, FromUomId, ToUomId, ConversionFactor, IsActive, CreatedBy, CreatedDate)
SELECT i.ItemId, f.UomId, i.BaseUomId, x.Factor, 1, N'DATA_FIX_20261202', GETDATE()
FROM @u x JOIN proj.TBL_ITEM i ON i.ItemCode = x.ItemCode JOIN proj.TBL_ITEM_UOM f ON f.UomCode = x.FromUom
WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = i.ItemId AND c.FromUomId = f.UomId AND c.ToUomId = i.BaseUomId);
DECLARE @n4 INT = @@ROWCOUNT;
COMMIT;

SELECT v.Correction, v.RowsChanged
FROM (VALUES (N'1 supplier AH-2117 country set to UAE', @n1), (N'1 supplier addresses changed', @n2),
             (N'2 exchange rates changed', @n3), (N'3 unit conversions added', @n4)) v(Correction, RowsChanged);
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 31)
    PRINT 'Patch 0031 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (EXISTS (SELECT 1 FROM proj.TBL_SUPPLIER s JOIN proj.TBL_COUNTRY c ON c.CountryId = s.CountryId WHERE s.SupplierCode = N'AH-2117' AND c.CountryName = N'United Arab Emirates') AND EXISTS (SELECT 1 FROM proj.TBL_CURRENCY WHERE ShortName = N'SAR' AND ExchangeRate = 0.979333) AND (SELECT COUNT(*) FROM proj.TBL_ITEM_UOM_CONVERSION c JOIN proj.TBL_ITEM i ON i.ItemId = c.ItemId WHERE i.ItemCode IN (N'112209', N'151064', N'151065', N'151066', N'151067', N'151114') AND c.IsActive = 1) >= 6)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (31, N'0031_data_correction_uae_supplier_rates_units.sql', N'Data (UAE): supplier AH-2117 country, rates of INR, SAR, SGD and QAR, unit conversions for 6 request lines.');
    PRINT 'Patch 0031 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0031 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
