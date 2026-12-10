/* 0040_data_correction_uae_supplier_country.sql
   Data (UAE): supplier country only (suppliers and their addresses). Same rules as the country part of patch 0014,
   plus AH-2117 -> United Arab Emirates (as in patch 0031). Safe before or after 0014 / 0031: rows already corrected are left alone.
   Cause: the old system's country numbers were copied as they were (number 1 is Afghanistan here).
   Companies: UAE only (refuses any other database). One transaction. Self-recording. Safe to re-run.
   Run the whole file (SSMS or sqlcmd -I). */
SET NOEXEC OFF;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
IF OBJECT_ID(N'tempdb..#patch_failed') IS NOT NULL DROP TABLE #patch_failed;
CREATE TABLE #patch_failed (x INT);
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NULL
BEGIN
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0040 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 40)
BEGIN
    PRINT 'Patch 0040 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPUAE'
BEGIN
    RAISERROR('Patch 0040 NOT run: this file is for SYNERPUAE only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @n3 INT, @n4 INT;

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

    -- supplier AH-2117 Al Hilal (its address shows no country)
    INSERT INTO @Fix (SupplierId, OldCountryId, Country)
    SELECT s.SupplierId, 1, N'United Arab Emirates' FROM proj.TBL_SUPPLIER s
    WHERE s.SupplierCode = N'AH-2117' AND s.CountryId = 1 AND s.SupplierId NOT IN (SELECT SupplierId FROM @Fix);

    UPDATE s
    SET    s.CountryId = c.CountryId, s.ModifiedBy = N'DATA_FIX_20261207', s.ModifiedDate = GETDATE()
    FROM   proj.TBL_SUPPLIER s
    JOIN   @Fix f             ON f.SupplierId = s.SupplierId AND f.OldCountryId = s.CountryId
    JOIN   proj.TBL_COUNTRY c ON c.CountryName = f.Country
    WHERE  s.CreatedBy = N'MIGRATION';
    SET @n3 = @@ROWCOUNT;

    -- their addresses that carry the same wrong country (or Afghanistan) follow the supplier
    UPDATE a
    SET    a.CountryId = s.CountryId, a.ModifiedBy = N'DATA_FIX_20261207', a.ModifiedDate = GETDATE()
    FROM   proj.TBL_SUPPLIER_ADDRESS a
    JOIN   proj.TBL_SUPPLIER s ON s.SupplierId = a.SupplierId AND s.CreatedBy = N'MIGRATION'
    LEFT   JOIN @Fix f         ON f.SupplierId = a.SupplierId
    WHERE  s.CountryId <> 1 AND a.CountryId <> s.CountryId
      AND  (a.CountryId = 1 OR a.CountryId = f.OldCountryId);
    SET @n4 = @@ROWCOUNT;

COMMIT;

SELECT @n3 AS SuppliersCorrected, @n4 AS AddressesCorrected;

SELECT c.CountryName, COUNT(*) AS Suppliers
FROM proj.TBL_SUPPLIER s LEFT JOIN proj.TBL_COUNTRY c ON c.CountryId = s.CountryId
GROUP BY c.CountryName ORDER BY COUNT(*) DESC;

SELECT s.SupplierCode, s.SupplierName, N'still Afghanistan - correct on the supplier screen' AS Note
FROM proj.TBL_SUPPLIER s WHERE s.CountryId = 1;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
SET XACT_ABORT OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 40)
    PRINT 'Patch 0040 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND NOT EXISTS (SELECT 1 FROM proj.TBL_SUPPLIER WHERE CountryId = 1 AND CreatedBy = N'MIGRATION')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (40, N'0040_data_correction_uae_supplier_country.sql', N'Data (UAE): supplier and supplier address country corrected.');
    PRINT 'Patch 0040 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0040 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
