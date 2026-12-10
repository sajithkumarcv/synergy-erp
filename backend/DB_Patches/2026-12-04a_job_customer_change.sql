-- 2026-12-04a  The customer of a job can be changed only while the job has no transactions.
--              (port of base WebERP patch 0060, 2026-12-04b)
--
-- Fault: the job edit panel had no customer field, so a job saved with the wrong customer could not be corrected,
--        while sp_SetJob itself wrote any CustomerId on every save with no check.
-- Fix:   1 TR_Job_CustomerLock (AFTER UPDATE on TBL_JOB): a customer change is refused (51003) once the job has
--          purchase orders, purchase requests, invoices, a budget, expenses, BOM lines, goods or service receipts,
--          stock transactions, deliveries or manhours (proj.fn_JobUse, patch 0019 / 2026-12-01f).
--          Order value and advance alone do not lock the customer. Saving the same customer is always allowed.
--        2 proj.sp_GetJobCustomerLock - is the customer locked for this job, and by what (job edit panel).
-- Needs 2026-12-01f (fn_JobUse). Re-runnable.
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
IF OBJECT_ID(N'proj.fn_JobUse') IS NULL
    THROW 50902, 'Patch 2026-12-01f (fn_JobUse) must be applied first.', 1;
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
