-- 2026-12-01k  Garbled characters in two approval messages.
--
-- Fault: a dash was saved with the wrong encoding, so users read strange characters in
--        "Auto-approved - submitter cleared all levels." (shown after submitting a document that
--        needs no further approval) and, on dev, in the remark written when a PO is revised.
-- Fix:   the wrong characters are replaced by a plain dash in the live routine text; nothing else changes.
-- Order: any time. No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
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
