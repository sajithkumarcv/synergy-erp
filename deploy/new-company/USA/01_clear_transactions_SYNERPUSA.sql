/* =====================================================================
   SYNERPUSA - clear all transactions (new company USA)
   Based on the user's clear-out script, re-ordered so it runs ONCE:
     - children before parents everywhere (subcontract / material out /
       stock transfer before PO and JOB; issue-request lines before BOM)
     - XACT_ABORT ON + one transaction: any error rolls back everything
     - every table schema-qualified (proj.)
     - identity reseed only for tables that have ever had a row
       (RESEED 0 on a never-used table would give the first row id 0)
     - document series reset so the FIRST number issued is the starting
       number (old reset gave 0002 for 4-digit-year series)
   KEPT (masters / setup): company, customers, suppliers, items, users,
   roles, menus, approval policy, categories, UOM, currency, settings.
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

BEGIN TRANSACTION;

-- 1. Approvals
DELETE FROM proj.TBL_APPROVAL_LOG;
DELETE FROM proj.TBL_APPROVAL_TRANSACTION;
DELETE FROM proj.TBL_APPROVAL_DELEGATE;

-- 2. Finance: allocations, vouchers, follow-ups
DELETE FROM proj.TBL_CREDIT_NOTE_ALLOCATION;
DELETE FROM proj.TBL_DEBIT_NOTE_ALLOCATION;
DELETE FROM proj.TBL_RECEIPT_VOUCHER_ALLOCATION;
DELETE FROM proj.TBL_PAYMENT_VOUCHER_ALLOCATION;
DELETE FROM proj.TBL_RECEIPT_VOUCHER;
DELETE FROM proj.TBL_PAYMENT_VOUCHER;
DELETE FROM proj.TBL_PAYMENT_FOLLOWUP;

-- 3. Sales: delivery, invoice, credit/debit notes
DELETE FROM proj.TBL_DELIVERY_LINE;
DELETE FROM proj.TBL_DELIVERY;
DELETE FROM proj.TBL_INVOICE_LINE;
DELETE FROM proj.TBL_INVOICE;
DELETE FROM proj.TBL_CREDIT_NOTE;
DELETE FROM proj.TBL_DEBIT_NOTE;

-- 4. Supplier invoice (line before GRN detail)
DELETE FROM proj.TBL_SUPPLIER_INVOICE_LINE;
DELETE FROM proj.TBL_SUPPLIER_INVOICE;

-- 5. Subcontract, material out (before PO)
DELETE FROM proj.TBL_MATERIAL_OUT_LINE;
DELETE FROM proj.TBL_MATERIAL_OUT;
DELETE FROM proj.TBL_SUBCONTRACT_RECEIPT;
DELETE FROM proj.TBL_SUBCONTRACT_COMPONENT;
DELETE FROM proj.TBL_SUBCONTRACT_ORDER;

-- 6. GRN / QC / SRV / RTV / free-issue GRN
DELETE FROM proj.TBL_GRN_QC_LOG_DETAIL;
DELETE FROM proj.TBL_GRN_QC_LOG;
DELETE FROM proj.TBL_GRN_DETAIL;
DELETE FROM proj.TBL_GRN_HEADER;
DELETE FROM proj.TBL_SRV_LINE;
DELETE FROM proj.TBL_SRV_HEADER;
DELETE FROM proj.TBL_RETURN_TO_VENDOR_LINE;
DELETE FROM proj.TBL_RETURN_TO_VENDOR;
DELETE FROM proj.TBL_FREE_ISSUE_GRN_DETAIL;
DELETE FROM proj.TBL_FREE_ISSUE_GRN_REVISION;
DELETE FROM proj.TBL_FREE_ISSUE_GRN_HEADER;

-- 7. Stock revaluation
DELETE FROM proj.TBL_STOCK_REVALUATION_GRN;
DELETE FROM proj.TBL_STOCK_REVALUATION;

-- 8. Purchase order
DELETE FROM proj.TBL_PO_AMENDMENT_LOG;
DELETE FROM proj.TBL_PO_HOLD_LOG;
DELETE FROM proj.TBL_PO_REVISION_LOG;
DELETE FROM proj.TBL_PURCHASE_ORDER_ANNEXURE_LINE_LINK;
DELETE FROM proj.TBL_PURCHASE_ORDER_ANNEXURE_DETAIL;
DELETE FROM proj.TBL_PURCHASE_ORDER_ANNEXURE;
DELETE FROM proj.TBL_PURCHASE_ORDER_META;
DELETE FROM proj.TBL_PURCHASE_ORDER_LINE;
DELETE FROM proj.TBL_PURCHASE_ORDER;

-- 9. Purchase request
DELETE FROM proj.TBL_PR_LINE_STATUS_LOG;
DELETE FROM proj.TBL_PR_REVISION_LOG;
DELETE FROM proj.TBL_PURCHASE_REQUEST_LINE;
DELETE FROM proj.TBL_PURCHASE_REQUEST;

-- 10. Stock (issue-request lines before BOM details)
DELETE FROM proj.TBL_STOCK_ISSUE_RETURN_LINE;
DELETE FROM proj.TBL_STOCK_ISSUE_RETURN;
DELETE FROM proj.TBL_STOCK_ISSUE_LINE;
DELETE FROM proj.TBL_STOCK_ISSUE;
DELETE FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE;
DELETE FROM proj.TBL_STOCK_ISSUE_REQUEST;
DELETE FROM proj.TBL_STOCK_RECEIPT_LINE;
DELETE FROM proj.TBL_STOCK_RECEIPT;
DELETE FROM proj.TBL_STOCK_TRANSFER_LINE;
DELETE FROM proj.TBL_STOCK_TRANSFER;
DELETE FROM proj.TBL_STOCK_ADJUSTMENT_LINE;
DELETE FROM proj.TBL_STOCK_ADJUSTMENT;
DELETE FROM proj.TBL_STOCK_BALANCE;
DELETE FROM proj.TBL_STOCK_LEDGER;

-- 11. BOM
DELETE FROM proj.TBL_BOM_DETAILS;
DELETE FROM proj.TBL_BOM_HEADER;

-- 12. Job (children before header)
DELETE FROM proj.TBL_JOB_BUDGET_ITEM_LOG;
DELETE FROM proj.TBL_JOB_BUDGET_ITEM;
DELETE FROM proj.TBL_JOB_BUDGET;
DELETE FROM proj.TBL_JOB_COST_ADJUSTMENT;
DELETE FROM proj.TBL_JOB_SETTING;
DELETE FROM proj.TBL_JOB_AUDIT;
DELETE FROM proj.TBL_JOB_EXPENSE;
DELETE FROM proj.TBL_JOB_DATES;
DELETE FROM proj.TBL_JOB_ENGINEER;
DELETE FROM proj.TBL_JOB_FINANCE;
DELETE FROM proj.TBL_JOB_META;
DELETE FROM proj.TBL_JOB_TERMS;
DELETE FROM proj.TBL_MANHOUR;
DELETE FROM proj.TBL_MANHOUR_RATE WHERE JobId IS NOT NULL;
DELETE FROM proj.TBL_JOB;

-- 13. MOM
DELETE FROM proj.TBL_MOM_TASK_LOG;
DELETE FROM proj.TBL_MOM_TASK;
DELETE FROM proj.TBL_MOM;

-- 14. Employees (manhours already cleared)
DELETE FROM proj.TBL_EMPLOYEE;

-- 15. System logs, attachments, Zoho queue
DELETE FROM proj.TBL_EMAIL_RECIPIENT_LOG;
DELETE FROM proj.TBL_EMAIL_ALERT_LOG;
DELETE FROM proj.TBL_DOCUMENTS;
DELETE FROM proj.TBL_APP_LOG;
DELETE FROM proj.TBL_PASSWORD_RESET;
DELETE FROM proj.TBL_LOGIN_HISTORY;
DELETE FROM interface.ZohoQueueLog;
DELETE FROM interface.ZohoPO;

-- 16. Reseed identities of every table cleared above (only if ever used)
DECLARE @t TABLE (name SYSNAME);
INSERT INTO @t VALUES
 ('proj.TBL_APPROVAL_LOG'),('proj.TBL_APPROVAL_TRANSACTION'),('proj.TBL_APPROVAL_DELEGATE'),
 ('proj.TBL_CREDIT_NOTE_ALLOCATION'),('proj.TBL_DEBIT_NOTE_ALLOCATION'),
 ('proj.TBL_RECEIPT_VOUCHER_ALLOCATION'),('proj.TBL_PAYMENT_VOUCHER_ALLOCATION'),
 ('proj.TBL_RECEIPT_VOUCHER'),('proj.TBL_PAYMENT_VOUCHER'),('proj.TBL_PAYMENT_FOLLOWUP'),
 ('proj.TBL_DELIVERY_LINE'),('proj.TBL_DELIVERY'),('proj.TBL_INVOICE_LINE'),('proj.TBL_INVOICE'),
 ('proj.TBL_CREDIT_NOTE'),('proj.TBL_DEBIT_NOTE'),
 ('proj.TBL_SUPPLIER_INVOICE_LINE'),('proj.TBL_SUPPLIER_INVOICE'),
 ('proj.TBL_MATERIAL_OUT_LINE'),('proj.TBL_MATERIAL_OUT'),('proj.TBL_SUBCONTRACT_RECEIPT'),
 ('proj.TBL_SUBCONTRACT_COMPONENT'),('proj.TBL_SUBCONTRACT_ORDER'),
 ('proj.TBL_GRN_QC_LOG_DETAIL'),('proj.TBL_GRN_QC_LOG'),('proj.TBL_GRN_DETAIL'),('proj.TBL_GRN_HEADER'),
 ('proj.TBL_SRV_LINE'),('proj.TBL_SRV_HEADER'),('proj.TBL_RETURN_TO_VENDOR_LINE'),('proj.TBL_RETURN_TO_VENDOR'),
 ('proj.TBL_FREE_ISSUE_GRN_DETAIL'),('proj.TBL_FREE_ISSUE_GRN_REVISION'),('proj.TBL_FREE_ISSUE_GRN_HEADER'),
 ('proj.TBL_STOCK_REVALUATION_GRN'),('proj.TBL_STOCK_REVALUATION'),
 ('proj.TBL_PO_AMENDMENT_LOG'),('proj.TBL_PO_HOLD_LOG'),('proj.TBL_PO_REVISION_LOG'),
 ('proj.TBL_PURCHASE_ORDER_ANNEXURE_LINE_LINK'),('proj.TBL_PURCHASE_ORDER_ANNEXURE_DETAIL'),
 ('proj.TBL_PURCHASE_ORDER_ANNEXURE'),('proj.TBL_PURCHASE_ORDER_META'),('proj.TBL_PURCHASE_ORDER_LINE'),
 ('proj.TBL_PURCHASE_ORDER'),
 ('proj.TBL_PR_LINE_STATUS_LOG'),('proj.TBL_PR_REVISION_LOG'),('proj.TBL_PURCHASE_REQUEST_LINE'),
 ('proj.TBL_PURCHASE_REQUEST'),
 ('proj.TBL_STOCK_ISSUE_RETURN_LINE'),('proj.TBL_STOCK_ISSUE_RETURN'),('proj.TBL_STOCK_ISSUE_LINE'),
 ('proj.TBL_STOCK_ISSUE'),('proj.TBL_STOCK_ISSUE_REQUEST_LINE'),('proj.TBL_STOCK_ISSUE_REQUEST'),
 ('proj.TBL_STOCK_RECEIPT_LINE'),('proj.TBL_STOCK_RECEIPT'),('proj.TBL_STOCK_TRANSFER_LINE'),
 ('proj.TBL_STOCK_TRANSFER'),('proj.TBL_STOCK_ADJUSTMENT_LINE'),('proj.TBL_STOCK_ADJUSTMENT'),
 ('proj.TBL_STOCK_BALANCE'),('proj.TBL_STOCK_LEDGER'),
 ('proj.TBL_BOM_DETAILS'),('proj.TBL_BOM_HEADER'),
 ('proj.TBL_JOB_BUDGET_ITEM_LOG'),('proj.TBL_JOB_BUDGET_ITEM'),('proj.TBL_JOB_BUDGET'),
 ('proj.TBL_JOB_COST_ADJUSTMENT'),('proj.TBL_JOB_SETTING'),('proj.TBL_JOB_AUDIT'),('proj.TBL_JOB_EXPENSE'),
 ('proj.TBL_JOB_DATES'),('proj.TBL_JOB_ENGINEER'),('proj.TBL_JOB_FINANCE'),('proj.TBL_JOB_META'),
 ('proj.TBL_JOB_TERMS'),('proj.TBL_MANHOUR'),('proj.TBL_JOB'),
 ('proj.TBL_MOM_TASK_LOG'),('proj.TBL_MOM_TASK'),('proj.TBL_MOM'),
 ('proj.TBL_EMPLOYEE'),
 ('proj.TBL_EMAIL_RECIPIENT_LOG'),('proj.TBL_EMAIL_ALERT_LOG'),('proj.TBL_DOCUMENTS'),
 ('proj.TBL_APP_LOG'),('proj.TBL_PASSWORD_RESET'),('proj.TBL_LOGIN_HISTORY'),
 ('interface.ZohoQueueLog'),('interface.ZohoPO');

DECLARE @n SYSNAME, @sql NVARCHAR(400);
DECLARE c CURSOR LOCAL FAST_FORWARD FOR
    SELECT t.name FROM @t t
    JOIN sys.identity_columns ic ON ic.object_id = OBJECT_ID(t.name)
    WHERE ic.last_value IS NOT NULL;
OPEN c; FETCH NEXT FROM c INTO @n;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'DBCC CHECKIDENT (''' + @n + N''', RESEED, 0) WITH NO_INFOMSGS;';
    EXEC (@sql);
    FETCH NEXT FROM c INTO @n;
END
CLOSE c; DEALLOCATE c;

-- 17. Document series: next number issued = StartingSeries
--     (sp_GetNextDocNumber restarts at StartingSeries when CurrentYear is NULL,
--      sp_GenerateMHNo when CurrentPeriod is NULL)
UPDATE proj.TBL_DOCUMENT_SERIES
SET    CurrentSeries = StartingSeries - 1,
       CurrentYear   = NULL,
       CurrentPeriod = NULL,
       ModifiedBy    = 'NEW-COMPANY-USA',
       ModifiedDate  = GETDATE();

-- 17b. Job numbers restart in the x00001 style (EC26-300001, IH26-500001 ...):
--      StartingSeries = its leading digit x 100000 + 1, CurrentSeries = 0
--      (sp_GenerateJobSeries uses StartingSeries when CurrentSeries = 0)
UPDATE proj.TBL_JOBTYPE
SET    StartingSeries = CAST(CAST(StartingSeries AS INT) / 100000 * 100000 + 1 AS NVARCHAR(20)),
       CurrentSeries  = 0;

-- 18. Check: every cleared table must now be empty
DECLARE @left TABLE (name SYSNAME, cnt BIGINT);
DECLARE c2 CURSOR LOCAL FAST_FORWARD FOR SELECT name FROM @t;
DECLARE @cnt BIGINT;
OPEN c2; FETCH NEXT FROM c2 INTO @n;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'SELECT @c = COUNT_BIG(*) FROM ' + @n;
    EXEC sp_executesql @sql, N'@c BIGINT OUTPUT', @c = @cnt OUTPUT;
    IF @cnt > 0 INSERT INTO @left VALUES (@n, @cnt);
    FETCH NEXT FROM c2 INTO @n;
END
CLOSE c2; DEALLOCATE c2;

IF EXISTS (SELECT 1 FROM @left WHERE name <> 'proj.TBL_MANHOUR_RATE')
BEGIN
    SELECT * FROM @left;
    ROLLBACK TRANSACTION;
    RAISERROR('Some tables still have rows - nothing was changed.', 16, 1);
    RETURN;
END

SELECT (SELECT COUNT(*) FROM proj.TBL_ITEM)     AS Items_kept,
       (SELECT COUNT(*) FROM proj.TBL_CUSTOMER) AS Customers_kept,
       (SELECT COUNT(*) FROM proj.TBL_SUPPLIER) AS Suppliers_kept,
       (SELECT COUNT(*) FROM proj.TBL_USERS)    AS Users_kept,
       (SELECT COUNT(*) FROM proj.TBL_JOB)      AS Jobs_left,
       (SELECT COUNT(*) FROM proj.TBL_PURCHASE_ORDER) AS POs_left;

IF @DryRun = 1
BEGIN
    ROLLBACK TRANSACTION;
    PRINT 'DRY RUN - all changes rolled back.';
END
ELSE
BEGIN
    COMMIT TRANSACTION;
    PRINT 'SYNERPUSA transactions cleared.';
END
GO
SET NOEXEC OFF;
GO
