/* 0010_grn_invoice_date_required.sql
   Invoice date required when an invoice number is entered on a GRN.
   Companies: India, UAE.  Source: 2026-11-22a_grn_invoice_date_required.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0010 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 10)
BEGIN
    PRINT 'Patch 0010 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-11-22a: a GRN that has an Invoice No must also have an Invoice Date (client request by WhatsApp, 22 Nov 2026:
--   "Next to the INVOICE field, INVOICE DATE must be entered. For already done GRNs it's OK, from now on it must be mandatory.")
-- Decision with the user (22 Nov): the date is required ONLY when an Invoice No is entered; a delivery with no invoice yet
-- (only a D.O.) can still be received. Invoice No itself stays optional.
--
-- proj.SP_SetGRN (marker-based: two small checks added, nothing else changes):
--   * creating a GRN with an Invoice No and no Invoice Date is refused ("Invoice Date is required when an Invoice No is entered.");
--   * editing a GRN: same rule, except a GRN that ALREADY has that same Invoice No and no date (every GRN created before this
--     patch) can still be saved unchanged. Entering or changing the Invoice No on it needs the date.
-- Existing GRNs are NOT changed. Idempotent (marker 2026-11-22a-2; it also replaces the first draft of this patch, which
-- required the date always). Run with sqlcmd -I. Apply to: SYNERP, then each company database.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOCOUNT ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
DECLARE @def NVARCHAR(MAX) = OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SetGRN'));
IF @def IS NULL THROW 50030, 'proj.sp_SetGRN not found.', 1;

IF CHARINDEX(N'2026-11-22a-2', @def) = 0
BEGIN
    -- remove the first draft of this patch if it is there (date always required / cannot be cleared)
    SET @def = REPLACE(@def, NCHAR(10) + N'        IF @InvoiceDate IS NULL /* 2026-11-22a */' + NCHAR(10)
        + N'        BEGIN RAISERROR(''Invoice Date is required.'', 16, 1); RETURN; END', N'');
    SET @def = REPLACE(@def,
          N'-- 2026-11-22a an invoice date once entered cannot be cleared (older GRNs that have none stay editable)' + NCHAR(10)
        + N'        IF @InvoiceDate IS NULL AND EXISTS (SELECT 1 FROM proj.TBL_GRN_HEADER WHERE GrnId = @GrnId AND InvoiceDate IS NOT NULL)' + NCHAR(10)
        + N'        BEGIN RAISERROR(''Invoice Date cannot be cleared once it has been entered.'', 16, 1); RETURN; END' + NCHAR(10)
        + N'        ', N'');

    DECLARE @a1 NVARCHAR(200) = N'BEGIN RAISERROR(''Job is required.'', 16, 1); RETURN; END';
    DECLARE @a2 NVARCHAR(200) = N'-- 2026-10-28f job lock';
    IF CHARINDEX(@a1, @def) = 0 OR CHARINDEX(@a2, @def) = 0
        THROW 50031, 'sp_SetGRN: anchor text not found - patch not applied.', 1;

    SET @def = REPLACE(@def, @a1, @a1 + NCHAR(10)
        + N'        IF NULLIF(LTRIM(RTRIM(@InvoiceNo)), N'''') IS NOT NULL AND @InvoiceDate IS NULL /* 2026-11-22a-2 */' + NCHAR(10)
        + N'        BEGIN RAISERROR(''Invoice Date is required when an Invoice No is entered.'', 16, 1); RETURN; END');

    SET @def = REPLACE(@def, @a2,
          N'-- 2026-11-22a-2 an Invoice No needs its date (a GRN that already has that same Invoice No and no date stays editable)' + NCHAR(10)
        + N'        IF NULLIF(LTRIM(RTRIM(@InvoiceNo)), N'''') IS NOT NULL AND @InvoiceDate IS NULL' + NCHAR(10)
        + N'           AND NOT EXISTS (SELECT 1 FROM proj.TBL_GRN_HEADER WHERE GrnId = @GrnId AND InvoiceDate IS NULL' + NCHAR(10)
        + N'                           AND ISNULL(InvoiceNo, N'''') = LTRIM(RTRIM(@InvoiceNo)))' + NCHAR(10)
        + N'        BEGIN RAISERROR(''Invoice Date is required when an Invoice No is entered.'', 16, 1); RETURN; END' + NCHAR(10)
        + N'        ' + @a2);

    DECLARE @pos INT = PATINDEX(N'%CREATE[ ]%PROCEDURE%' COLLATE Latin1_General_CS_AS, @def);
    IF @pos = 0 THROW 50032, 'sp_SetGRN: CREATE PROCEDURE not found.', 1;
    SET @def = STUFF(@def, @pos, 6, N'ALTER');
    EXEC (@def);
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 10)
    PRINT 'Patch 0010 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SetGRN')) LIKE N'%2026-11-22a%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (10, N'0010_grn_invoice_date_required.sql', N'Invoice date required when an invoice number is entered on a GRN.');
    PRINT 'Patch 0010 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0010 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
