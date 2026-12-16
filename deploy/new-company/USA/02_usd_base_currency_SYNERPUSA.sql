/* =====================================================================
   SYNERPUSA - make USD the base currency, all rates re-based to USD
   RUN AFTER 01_clear_transactions_SYNERPUSA.sql (trigger TR_Currency_BaseLock
   refuses a base change while any job/PR/PO/GRN/stock/invoice exists).

   ExchangeRate = base units for 1 unit of the currency.
   Old base INR: AED 23.42, USD 86 ... (INR per unit)
   New base USD: new rate = old rate / old USD rate (86), INR = 1 / 86.
   Run in SSMS on SYNERPUSA only. Set @DryRun = 1 to test (rolls back).
   ===================================================================== */
USE SYNERPUSA;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF DB_NAME() <> N'SYNERPUSA'
BEGIN
    RAISERROR('Wrong database - this script is for SYNERPUSA only.', 16, 1);
    SET NOEXEC ON;
END
GO

DECLARE @DryRun BIT = 0;   -- 1 = test only, everything is rolled back

DECLARE @UsdId INT, @OldBaseId INT, @UsdOldRate DECIMAL(18,6);
SELECT @UsdId = CurrencyId, @UsdOldRate = ExchangeRate FROM proj.TBL_CURRENCY WHERE ShortName = 'USD';
SELECT @OldBaseId = CurrencyId FROM proj.TBL_CURRENCY WHERE IsBaseCurrency = 1;

IF @UsdId IS NULL
BEGIN RAISERROR('USD currency row not found.', 16, 1); RETURN; END
IF @OldBaseId = @UsdId
BEGIN RAISERROR('USD is already the base currency - nothing to do.', 16, 1); RETURN; END
IF ISNULL(@UsdOldRate, 0) <= 0
BEGIN RAISERROR('USD has no valid rate against the old base.', 16, 1); RETURN; END

-- keep the old rates before the base-currency trigger resets them
DECLARE @old TABLE (CurrencyId INT PRIMARY KEY, OldRate DECIMAL(18,6));
INSERT INTO @old SELECT CurrencyId, ExchangeRate FROM proj.TBL_CURRENCY;

BEGIN TRANSACTION;

-- 1. Old base off first (unique index UX_one_base_currency allows one base),
--    then USD becomes base (trigger sets the USD rate = 1)
UPDATE proj.TBL_CURRENCY
SET    IsBaseCurrency = 0,
       ModifiedBy     = 'NEW-COMPANY-USA',
       ModifiedDate   = GETDATE()
WHERE  CurrencyId = @OldBaseId;

UPDATE proj.TBL_CURRENCY
SET    IsBaseCurrency = 1,
       IsActive       = 1,
       DecimalPlaces  = 2,
       ModifiedBy     = 'NEW-COMPANY-USA',
       ModifiedDate   = GETDATE()
WHERE  CurrencyId = @UsdId;

-- 2. Every other currency: rate re-based to USD
UPDATE c
SET    ExchangeRate = CASE WHEN c.CurrencyId = @OldBaseId
                           THEN ROUND(1.0 / @UsdOldRate, 6)
                           ELSE ROUND(o.OldRate / @UsdOldRate, 6) END,
       ModifiedBy   = 'NEW-COMPANY-USA',
       ModifiedDate = GETDATE()
FROM   proj.TBL_CURRENCY c
JOIN   @old o ON o.CurrencyId = c.CurrencyId
WHERE  c.CurrencyId <> @UsdId;

-- 2b. Remove the dev test currency "Screen Test Dinar" (STD, created 2026-12-01
--     during screen testing on SYNERP; nothing references it)
DELETE FROM proj.TBL_CURRENCY WHERE ShortName = 'STD' AND CurrencyName = 'Screen Test Dinar';

-- 3. Check: exactly one base, it is USD at rate 1
IF (SELECT COUNT(*) FROM proj.TBL_CURRENCY WHERE IsBaseCurrency = 1) <> 1
   OR NOT EXISTS (SELECT 1 FROM proj.TBL_CURRENCY WHERE CurrencyId = @UsdId AND IsBaseCurrency = 1 AND ExchangeRate = 1)
BEGIN
    ROLLBACK TRANSACTION;
    RAISERROR('Base currency check failed - nothing was changed.', 16, 1);
    RETURN;
END

SELECT c.ShortName, c.CurrencyName, o.OldRate AS OldRate_vs_old_base,
       c.ExchangeRate AS NewRate_USD_per_unit, c.IsBaseCurrency, c.IsActive
FROM   proj.TBL_CURRENCY c JOIN @old o ON o.CurrencyId = c.CurrencyId
ORDER BY c.IsBaseCurrency DESC, c.SortOrder, c.ShortName;

IF @DryRun = 1
BEGIN
    ROLLBACK TRANSACTION;
    PRINT 'DRY RUN - all changes rolled back.';
END
ELSE
BEGIN
    COMMIT TRANSACTION;
    PRINT 'SYNERPUSA base currency is now USD.';
END
GO
SET NOEXEC OFF;
GO
