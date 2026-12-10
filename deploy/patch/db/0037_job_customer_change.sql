/* 0037_job_customer_change.sql
   The customer of a job can be changed on the Edit Job panel while the job has no transactions; refused after that.
   Companies: India, UAE.  Source: 2026-12-04a_job_customer_change.sql.  Needs 0019 (fn_JobUse).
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0037 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 37)
BEGIN
    PRINT 'Patch 0037 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF OBJECT_ID(N'proj.fn_JobUse') IS NULL
BEGIN
    RAISERROR('Patch 0019 (fn_JobUse) must be applied first. Patch 0037 stopped.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- 2026-12-04a  The customer of a job can be changed only while the job has no transactions.
--              (port of base WebERP patch 0060, 2026-12-04b)
--
-- Fault: the job edit panel had no customer field, so a job saved with the wrong customer could not be corrected,
--        while sp_SetJob itself wrote any CustomerId on every save with no check.
-- Fix:   1 TR_Job_CustomerLock (AFTER UPDATE on TBL_JOB): a customer change is refused (51003) once the job has
--          purchase orders, purchase requests, invoices, a budget, expenses, BOM lines, goods or service receipts,
--          stock transactions, deliveries or manhours (proj.fn_JobUse, patch 0019).
--          Order value and advance alone do not lock the customer. Saving the same customer is always allowed.
--        2 proj.sp_GetJobCustomerLock - is the customer locked for this job, and by what (job edit panel).
SET NOCOUNT ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_Job_CustomerLock ON proj.TBL_JOB AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT UPDATE(CustomerId) RETURN;

    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'The customer of job ', i.JobId, N' cannot be changed: the job already has ', u.Used, N'.')
    FROM inserted i
    JOIN deleted d ON d.JobId = i.JobId
    CROSS APPLY proj.fn_JobUse(i.JobId) u
    WHERE ISNULL(i.CustomerId, 0) <> ISNULL(d.CustomerId, 0);
    IF @Msg IS NOT NULL THROW 51003, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_GetJobCustomerLock
    @JobId NVARCHAR(50)
AS
BEGIN
    -- 2026-12-04a
    SET NOCOUNT ON;
    DECLARE @Used NVARCHAR(100) = (SELECT TOP 1 u.Used FROM proj.fn_JobUse(@JobId) u);
    SELECT CAST(CASE WHEN @Used IS NULL THEN 0 ELSE 1 END AS BIT) AS IsLocked, @Used AS UsedOn;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 37)
    PRINT 'Patch 0037 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.TR_Job_CustomerLock') IS NOT NULL AND OBJECT_ID(N'proj.sp_GetJobCustomerLock') IS NOT NULL)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (37, N'0037_job_customer_change.sql', N'Job customer can be changed on the edit panel while the job has no transactions; refused after that.');
    PRINT 'Patch 0037 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0037 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
