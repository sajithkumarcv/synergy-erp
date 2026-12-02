/* 0020_add_currency.sql
   A new currency can be added from the Admin screen.
   Companies: India, UAE.  Source: 2026-12-01g_add_currency.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0020 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 20)
BEGIN
    PRINT 'Patch 0020 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-01g  A new currency can be added from the Admin screen.
--
-- Fault: proj.TBL_CURRENCY.CurrencyId has no identity and no default, and sp_AdminCurrencySave inserts
--        without it, so every new currency failed ("Cannot insert the value NULL").
--        No other table with a whole-number key is filled this way.
-- Fix:   the procedure gives the next number (safe when two users save at once).
--        Also: name and code are required, and a name or code already in use is refused with a message.
-- Order: SYNERP first, then each company database. No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_AdminCurrencySave
    @CurrencyId     INT            = 0,
    @CurrencyName   NVARCHAR(100),
    @ShortName      NVARCHAR(10),
    @Symbol         NVARCHAR(10),
    @ExchangeRate   DECIMAL(18,6)  = 1,
    @IsBaseCurrency BIT            = 0,
    @IsActive       BIT            = 1,
    @SortOrder      INT            = 0,
    @ActionBy       NVARCHAR(100)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @CurrencyId   = ISNULL(@CurrencyId, 0);
    SET @CurrencyName = LTRIM(RTRIM(@CurrencyName));
    SET @ShortName    = LTRIM(RTRIM(@ShortName));

    IF ISNULL(@CurrencyName, N'') = N'' OR ISNULL(@ShortName, N'') = N''
        THROW 50976, N'Currency name and code are required.', 1;

    BEGIN TRANSACTION;

    -- holds the key range until commit, so two saves cannot take the same number or the same code
    DECLARE @NextId INT = (SELECT ISNULL(MAX(CurrencyId), 0) + 1 FROM proj.TBL_CURRENCY WITH (UPDLOCK, HOLDLOCK));

    IF EXISTS (SELECT 1 FROM proj.TBL_CURRENCY WHERE CurrencyName = @CurrencyName AND CurrencyId <> @CurrencyId)
        THROW 50977, N'A currency with this name already exists (it may be inactive).', 1;

    IF EXISTS (SELECT 1 FROM proj.TBL_CURRENCY WHERE ShortName = @ShortName AND CurrencyId <> @CurrencyId)
        THROW 50978, N'A currency with this code already exists (it may be inactive).', 1;

    IF @CurrencyId = 0
    BEGIN
        SET @CurrencyId = @NextId;
        INSERT INTO proj.TBL_CURRENCY
            (CurrencyId, CurrencyName, ShortName, Symbol, ExchangeRate, IsBaseCurrency, IsActive, SortOrder,
             CreatedBy, CreatedDate, CurrencyFormat, DecimalPlaces)
        VALUES
            (@CurrencyId, @CurrencyName, @ShortName, @Symbol, @ExchangeRate, @IsBaseCurrency, @IsActive, @SortOrder,
             @ActionBy, GETDATE(), '#,##0.00', 2);
    END
    ELSE
        UPDATE proj.TBL_CURRENCY
        SET CurrencyName = @CurrencyName, ShortName = @ShortName, Symbol = @Symbol, ExchangeRate = @ExchangeRate,
            IsBaseCurrency = @IsBaseCurrency, IsActive = @IsActive, SortOrder = @SortOrder,
            ModifiedBy = @ActionBy, ModifiedDate = GETDATE()
        WHERE CurrencyId = @CurrencyId;

    COMMIT TRANSACTION;

    SELECT @CurrencyId AS NewId;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 20)
    PRINT 'Patch 0020 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_AdminCurrencySave')) LIKE N'%UPDLOCK, HOLDLOCK%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (20, N'0020_add_currency.sql', N'A new currency can be added from the Admin screen.');
    PRINT 'Patch 0020 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0020 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
