-- 2026-12-01f  Job type, job currency, job type settings and base currency cannot be changed once in use.
--
-- Fault: the database accepted all four changes after records depended on them.
--        Job type: the job number keeps the old prefix and stock / cost rules change.
--        Job currency: saved amounts are read in the new currency.
--        Job type settings: one tick changes the rules of every existing job of that type.
--        Base currency: saved rates and base amounts stay in the old base.
-- Fix:   checks in the database, so every screen and import is covered.
--        1 job type: never changes after the job is created
--        2 job currency: refused once the job has an order value, advance, amounts or documents
--          (a wrong currency on a job with only an order value: save order value and advance as 0 first)
--          the exchange rate is not locked
--        3 job type settings (Costing Required, Requires Parent Job, Budget Header Linked):
--          refused while any job of that type exists
--        4 base currency (flag, or the code of the base currency): refused once any document exists
-- Order: SYNERP first, then each company database. No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER FUNCTION proj.fn_JobUse (@JobId NVARCHAR(50))
RETURNS TABLE
AS
RETURN
    -- first kind of record that holds amounts or documents of the job
    SELECT TOP 1 u.Used
    FROM (
        SELECT 1 AS Seq, N'purchase orders' AS Used WHERE EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER WHERE JobId = @JobId)
        UNION ALL SELECT 2, N'purchase requests'  WHERE EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_REQUEST WHERE JobId = @JobId)
        UNION ALL SELECT 3, N'invoices'           WHERE EXISTS (SELECT 1 FROM proj.TBL_INVOICE WHERE JobId = @JobId)
        UNION ALL SELECT 4, N'a budget'           WHERE EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET WHERE JobId = @JobId AND ISNULL(BudgetedAmount, 0) <> 0)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET_ITEM WHERE JobId = @JobId AND IsActive = 1)
        UNION ALL SELECT 5, N'expenses'           WHERE EXISTS (SELECT 1 FROM proj.TBL_JOB_EXPENSE WHERE JobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_JOB_COST_ADJUSTMENT WHERE JobId = @JobId)
        UNION ALL SELECT 6, N'BOM lines'          WHERE EXISTS (SELECT 1 FROM proj.TBL_BOM_DETAILS WHERE JobId = @JobId)
        UNION ALL SELECT 7, N'goods receipts'     WHERE EXISTS (SELECT 1 FROM proj.TBL_GRN_HEADER WHERE JobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_FREE_ISSUE_GRN_HEADER WHERE JobId = @JobId)
        UNION ALL SELECT 8, N'service receipts'   WHERE EXISTS (SELECT 1 FROM proj.TBL_SRV_HEADER WHERE JobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_SUBCONTRACT_ORDER WHERE JobId = @JobId)
        UNION ALL SELECT 9, N'stock transactions' WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER WHERE JobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE WHERE JobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE_REQUEST WHERE JobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_RECEIPT WHERE JobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_RECEIPT_LINE WHERE JobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_TRANSFER WHERE FromJobId = @JobId OR ToJobId = @JobId)
                                                     OR EXISTS (SELECT 1 FROM proj.TBL_RETURN_TO_VENDOR WHERE JobId = @JobId)
        UNION ALL SELECT 10, N'deliveries'        WHERE EXISTS (SELECT 1 FROM proj.TBL_DELIVERY WHERE JobId = @JobId)
        UNION ALL SELECT 11, N'manhours'          WHERE EXISTS (SELECT 1 FROM proj.TBL_MANHOUR WHERE JobId = @JobId)
    ) u
    ORDER BY u.Seq;
GO
CREATE OR ALTER TRIGGER proj.TR_Job_UsedLock ON proj.TBL_JOB
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT (UPDATE(JobTypeId) OR UPDATE(JobCurrencyId)) RETURN;

    DECLARE @msg NVARCHAR(2048);

    SELECT TOP 1 @msg = CONCAT(N'The job type of ', i.JobId, N' cannot be changed. The job number is built from the job type.')
    FROM inserted i JOIN deleted d ON d.JobId = i.JobId
    WHERE ISNULL(i.JobTypeId, N'') <> ISNULL(d.JobTypeId, N'');
    IF @msg IS NOT NULL THROW 50972, @msg, 1;

    -- a job whose stored currency is empty or unknown may still be given one
    SELECT TOP 1 @msg = CONCAT(N'The currency of job ', i.JobId, N' (', c.ShortName, N') cannot be changed: the job already has ',
               COALESCE(u.Used, N'an order value or advance. To correct a wrong currency, first save the order value and advance as 0'), N'.')
    FROM inserted i
    JOIN deleted d ON d.JobId = i.JobId
    JOIN proj.TBL_CURRENCY c ON c.CurrencyId = d.JobCurrencyId
    OUTER APPLY proj.fn_JobUse(i.JobId) u
    WHERE ISNULL(i.JobCurrencyId, 0) <> d.JobCurrencyId
      AND (u.Used IS NOT NULL
           OR EXISTS (SELECT 1 FROM proj.TBL_JOB_FINANCE f
                      WHERE f.JobId = i.JobId AND (ISNULL(f.OrderValue, 0) <> 0 OR ISNULL(f.JobAdvanceAmount, 0) <> 0)));
    IF @msg IS NOT NULL THROW 50973, @msg, 1;
END
GO
CREATE OR ALTER TRIGGER proj.TR_JobType_SettingLock ON proj.TBL_JOBTYPE
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @msg NVARCHAR(2048);

    SELECT TOP 1 @msg = CONCAT(N'The settings Costing Required, Requires Parent Job and Budget Header Linked of job type ',
               i.JobTypeName, N' cannot be changed: ', n.Jobs, N' job(s) already use this type.')
    FROM inserted i
    JOIN deleted d ON d.JobTypeId = i.JobTypeId
    CROSS APPLY (SELECT COUNT(*) AS Jobs FROM proj.TBL_JOB j WHERE j.JobTypeId = i.JobTypeId) n
    WHERE n.Jobs > 0
      AND (ISNULL(i.IsCostingRequired, 0)    <> ISNULL(d.IsCostingRequired, 0)
        OR ISNULL(i.RequiresParentJob, 0)    <> ISNULL(d.RequiresParentJob, 0)
        OR ISNULL(i.IsBudgetHeaderLinked, 0) <> ISNULL(d.IsBudgetHeaderLinked, 0));
    IF @msg IS NOT NULL THROW 50974, @msg, 1;
END
GO
CREATE OR ALTER TRIGGER proj.TR_Currency_BaseLock ON proj.TBL_CURRENCY
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    -- only a change of which currency is the base, or of the base currency's code
    IF NOT EXISTS (SELECT 1
                   FROM inserted i FULL JOIN deleted d ON d.CurrencyId = i.CurrencyId
                   WHERE ISNULL(i.IsBaseCurrency, 0) <> ISNULL(d.IsBaseCurrency, 0)
                      OR (d.IsBaseCurrency = 1 AND ISNULL(i.ShortName, N'') <> ISNULL(d.ShortName, N'')))
        RETURN;

    IF EXISTS (SELECT 1 FROM proj.TBL_JOB)
       OR EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET)
       OR EXISTS (SELECT 1 FROM proj.TBL_JOB_EXPENSE)
       OR EXISTS (SELECT 1 FROM proj.TBL_BOM_DETAILS)
       OR EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_REQUEST)
       OR EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER)
       OR EXISTS (SELECT 1 FROM proj.TBL_GRN_HEADER)
       OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER)
       OR EXISTS (SELECT 1 FROM proj.TBL_INVOICE)
       OR EXISTS (SELECT 1 FROM proj.TBL_SUPPLIER_INVOICE)
       OR EXISTS (SELECT 1 FROM proj.TBL_PAYMENT_VOUCHER)
       OR EXISTS (SELECT 1 FROM proj.TBL_RECEIPT_VOUCHER)
       OR EXISTS (SELECT 1 FROM proj.TBL_CREDIT_NOTE)
       OR EXISTS (SELECT 1 FROM proj.TBL_DEBIT_NOTE)
        THROW 50975, N'The base currency cannot be changed: documents are already recorded in it.', 1;
END
GO
