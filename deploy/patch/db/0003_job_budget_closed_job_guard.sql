/* 0003_job_budget_closed_job_guard.sql
   Server refuses budget changes on closed jobs.
   Companies: India, UAE.  Source: 2026-11-15a_job_budget_closed_job_guard.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0003 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 3)
BEGIN
    PRINT 'Patch 0003 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-11-15a: a closed job's budget cannot be changed (server side).
--   Context: the Budget tab is now shown read-only on Freezed / Completed / Cancelled jobs (it used to be hidden).
--   The budget procedures themselves had no closed-job check, so the hidden tab was the only protection.
--   Change: each budget procedure calls proj.sp_AssertJobOpen first (THROW 50003 "Job X is Cancelled. ...").
--     sp_ApproveJobBudget, sp_ReviseJobBudget, sp_SetJobBudget, sp_SetJobBudgetItem, sp_ImportJobBudgetItem: @JobId
--     sp_DeleteJobBudget: job of the TBL_JOB_BUDGET row; sp_DeleteJobBudgetItem: job of the TBL_JOB_BUDGET_ITEM row.
--   The block goes right after the procedure's single 'SET NOCOUNT ON;'.
-- Idempotent. All or nothing. Run per database, one at a time. Run with sqlcmd -I (or SSMS, SQLCMD Mode on).

SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET XACT_ABORT ON;
SET NOCOUNT ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
BEGIN TRY
    BEGIN TRAN;

    DECLARE @msg NVARCHAR(400), @def NVARCHAR(MAX), @cpos INT, @n INT, @block NVARCHAR(MAX), @name NVARCHAR(200), @i INT = 1;
    DECLARE @m NVARCHAR(50) = N'SET NOCOUNT ON;';

    WHILE @i <= 7
    BEGIN
        SELECT @name = CASE @i
                WHEN 1 THEN N'proj.sp_ApproveJobBudget'
                WHEN 2 THEN N'proj.sp_ReviseJobBudget'
                WHEN 3 THEN N'proj.sp_SetJobBudget'
                WHEN 4 THEN N'proj.sp_SetJobBudgetItem'
                WHEN 5 THEN N'proj.sp_ImportJobBudgetItem'
                WHEN 6 THEN N'proj.sp_DeleteJobBudget'
                ELSE        N'proj.sp_DeleteJobBudgetItem' END;

        SET @block = CASE
            WHEN @i <= 5 THEN N'
    -- 2026-11-15a a closed job''s budget cannot be changed
    EXEC proj.sp_AssertJobOpen @JobId;'
            WHEN @i = 6 THEN N'
    -- 2026-11-15a a closed job''s budget cannot be changed
    DECLARE @GuardJobId NVARCHAR(50) = (SELECT JobId FROM proj.TBL_JOB_BUDGET WHERE JobBudgetId = @JobBudgetId);
    IF @GuardJobId IS NOT NULL EXEC proj.sp_AssertJobOpen @GuardJobId;'
            ELSE N'
    -- 2026-11-15a a closed job''s budget cannot be changed
    DECLARE @GuardJobId NVARCHAR(50) = (SELECT JobId FROM proj.TBL_JOB_BUDGET_ITEM WHERE BudgetItemId = @BudgetItemId);
    IF @GuardJobId IS NOT NULL EXEC proj.sp_AssertJobOpen @GuardJobId;' END;

        SET @def = OBJECT_DEFINITION(OBJECT_ID(@name));
        IF @def IS NULL BEGIN SET @msg = @name + N' not found.'; THROW 50001, @msg, 1; END

        IF CHARINDEX(N'2026-11-15a', @def) > 0
            PRINT @name + N': already applied.';
        ELSE
        BEGIN
            SET @n = (LEN(@def) - LEN(REPLACE(@def, @m, N''))) / LEN(@m);
            IF @n <> 1
            BEGIN SET @msg = CONCAT(@name, N': marker found ', @n, N' times, expected once - live definition differs from the one this patch was written from.'); THROW 50002, @msg, 1; END
            SET @def = REPLACE(@def, @m, @m + @block);
            SET @cpos = PATINDEX(N'%CREATE[ ]%PROCEDURE%' COLLATE Latin1_General_CS_AS, @def);
            IF @cpos = 0 BEGIN SET @msg = @name + N': CREATE PROCEDURE not found.'; THROW 50003, @msg, 1; END
            SET @def = STUFF(@def, @cpos, 6, N'ALTER');
            EXEC (@def);
            PRINT @name + N': altered.';
        END
        SET @i += 1;
    END

    COMMIT;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 3)
    PRINT 'Patch 0003 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_ApproveJobBudget')) LIKE N'%sp_AssertJobOpen%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_ReviseJobBudget')) LIKE N'%sp_AssertJobOpen%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SetJobBudget')) LIKE N'%sp_AssertJobOpen%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SetJobBudgetItem')) LIKE N'%sp_AssertJobOpen%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_DeleteJobBudget')) LIKE N'%sp_AssertJobOpen%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_DeleteJobBudgetItem')) LIKE N'%sp_AssertJobOpen%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_ImportJobBudgetItem')) LIKE N'%sp_AssertJobOpen%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (3, N'0003_job_budget_closed_job_guard.sql', N'Server refuses budget changes on closed jobs.');
    PRINT 'Patch 0003 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0003 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
