/* 0026_garbled_messages.sql
   Garbled characters removed from two approval messages.
   Companies: India, UAE.  Source: 2026-12-01k_garbled_messages.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0026 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 26)
BEGIN
    PRINT 'Patch 0026 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-01k  Garbled characters in two approval messages.
--
-- Fault: a dash was saved with the wrong encoding, so users read strange characters in
--        "Auto-approved - submitter cleared all levels." (shown after submitting a document that
--        needs no further approval) and, on dev, in the remark written when a PO is revised.
-- Fix:   the wrong characters are replaced by a plain dash in the live routine text; nothing else changes.
-- Order: any time. No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
DECLARE @bad NVARCHAR(10) = NCHAR(226) + NCHAR(8364) + NCHAR(8221);   -- a dash saved with the wrong encoding
DECLARE @def NVARCHAR(MAX) = OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SubmitForApproval'));
IF @def IS NULL THROW 50994, N'proj.sp_SubmitForApproval was not found.', 1;
IF CHARINDEX(@bad, @def COLLATE Latin1_General_BIN2) = 0
    PRINT 'sp_SubmitForApproval: nothing to correct.';
ELSE
BEGIN
    SET @def = REPLACE(@def COLLATE Latin1_General_BIN2, @bad, N'-');
    DECLARE @i INT = 1, @pos INT, @next NVARCHAR(60) = N'';
    WHILE 1 = 1
    BEGIN
        SET @pos = CHARINDEX(N'CREATE', @def, @i);
        IF @pos = 0 THROW 50994, N'proj.sp_SubmitForApproval: CREATE PROCEDURE was not found.', 1;
        SET @next = LTRIM(REPLACE(REPLACE(REPLACE(SUBSTRING(@def, @pos + 6, 60), CHAR(13), N' '), CHAR(10), N' '), CHAR(9), N' '));
        IF @next LIKE N'PROC%' OR @next LIKE N'OR ALTER%' BREAK;
        SET @i = @pos + 6;
    END
    IF @next NOT LIKE N'OR ALTER%' SET @def = STUFF(@def, @pos, 6, N'CREATE OR ALTER');
    EXEC sys.sp_executesql @def;
    PRINT 'sp_SubmitForApproval: corrected.';
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
DECLARE @bad NVARCHAR(10) = NCHAR(226) + NCHAR(8364) + NCHAR(8221);   -- a dash saved with the wrong encoding
DECLARE @def NVARCHAR(MAX) = OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_RevisePO'));
IF @def IS NULL THROW 50994, N'proj.sp_RevisePO was not found.', 1;
IF CHARINDEX(@bad, @def COLLATE Latin1_General_BIN2) = 0
    PRINT 'sp_RevisePO: nothing to correct.';
ELSE
BEGIN
    SET @def = REPLACE(@def COLLATE Latin1_General_BIN2, @bad, N'-');
    DECLARE @i INT = 1, @pos INT, @next NVARCHAR(60) = N'';
    WHILE 1 = 1
    BEGIN
        SET @pos = CHARINDEX(N'CREATE', @def, @i);
        IF @pos = 0 THROW 50994, N'proj.sp_RevisePO: CREATE PROCEDURE was not found.', 1;
        SET @next = LTRIM(REPLACE(REPLACE(REPLACE(SUBSTRING(@def, @pos + 6, 60), CHAR(13), N' '), CHAR(10), N' '), CHAR(9), N' '));
        IF @next LIKE N'PROC%' OR @next LIKE N'OR ALTER%' BREAK;
        SET @i = @pos + 6;
    END
    IF @next NOT LIKE N'OR ALTER%' SET @def = STUFF(@def, @pos, 6, N'CREATE OR ALTER');
    EXEC sys.sp_executesql @def;
    PRINT 'sp_RevisePO: corrected.';
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 26)
    PRINT 'Patch 0026 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (CHARINDEX(NCHAR(226) + NCHAR(8364) + NCHAR(8221), OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SubmitForApproval')) COLLATE Latin1_General_BIN2) = 0 AND CHARINDEX(NCHAR(226) + NCHAR(8364) + NCHAR(8221), OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_RevisePO')) COLLATE Latin1_General_BIN2) = 0)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (26, N'0026_garbled_messages.sql', N'Garbled characters removed from two approval messages.');
    PRINT 'Patch 0026 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0026 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
