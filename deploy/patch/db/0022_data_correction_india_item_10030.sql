/* 0022_data_correction_india_item_10030.sql
   Data correction, India: item 10030 made active and saleable (inactive while on an approved request).
   Companies: India only.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0022 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 22)
BEGIN
    PRINT 'Patch 0022 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0022 is for SYNERPINDIA only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- India data: item 10030 "Flat Washer M20 HDG 10.9 Black" is inactive and not saleable although approved request
-- PR-26-0719 (240) is waiting to be ordered. Same import fault as the UAE wire items (blank flag read as No).
SET XACT_ABORT ON;
IF DB_NAME() <> N'SYNERPINDIA'
    THROW 50902, 'This script is for SYNERPINDIA only. Nothing changed.', 1;
UPDATE proj.TBL_ITEM
SET IsActive = 1, IsSaleable = 1, ModifiedBy = N'DATA_FIX_20261201', ModifiedDate = GETDATE()
WHERE ItemCode = N'10030' AND IsActive = 0;
SELECT N'item 10030 made active and saleable' AS Correction, @@ROWCOUNT AS RowsChanged;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 22)
    PRINT 'Patch 0022 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM WHERE ItemCode = N'10030' AND IsActive = 0)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (22, N'0022_data_correction_india_item_10030.sql', N'Data correction, India: item 10030 made active and saleable (inactive while on an approved request).');
    PRINT 'Patch 0022 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0022 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
