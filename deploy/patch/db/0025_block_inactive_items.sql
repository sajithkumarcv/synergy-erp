/* 0025_block_inactive_items.sql
   An inactive item cannot be put to new use.
   Companies: India, UAE.  Source: 2026-12-01j_block_inactive_items.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0025 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 25)
BEGIN
    PRINT 'Patch 0025 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-01j  An inactive item cannot be put to new use.
--
-- Fault: only the screen pickers and some imports skipped inactive items; the database accepted them.
-- Fix:   a new line, a changed item or a higher quantity is refused for an inactive item on:
--        BOM, job budget, purchase request, purchase order, issue request, issue note,
--        stock adjustment (adding stock), manual stock receipt, subcontract order.
--        Still allowed, so existing business can be closed: goods receipt of an existing order,
--        issue return, return to vendor, stock transfer, stock write-off, and saving a line unchanged.
-- Order: any time. No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_BomDetail_ActiveItem ON proj.TBL_BOM_DETAILS AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be put on a BOM. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.BomId = n.BomId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND (o.BomId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.BomRequestedQty > o.BomRequestedQty OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_BudgetItem_ActiveItem ON proj.TBL_JOB_BUDGET_ITEM AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be put on a job budget. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.BudgetItemId = n.BudgetItemId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND (o.BudgetItemId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.Qty > o.Qty OR ISNULL(o.IsActive, 1) = 0)
      -- a new budget revision may carry an existing line forward
      AND NOT (o.BudgetItemId IS NULL AND EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET_ITEM p
               WHERE p.JobId = n.JobId AND p.ItemId = n.ItemId AND p.RvNo < n.RvNo AND p.Qty >= n.Qty));
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_PrLine_ActiveItem ON proj.TBL_PURCHASE_REQUEST_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be requested for purchase. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.PrLineId = n.PrLineId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND (o.PrLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.RequiredQty > o.RequiredQty OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_PoLine_ActiveItem ON proj.TBL_PURCHASE_ORDER_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be ordered. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.PoLineId = n.PoLineId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND (o.PoLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.OrderedQty > o.OrderedQty OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_IssueRequestLine_ActiveItem ON proj.TBL_STOCK_ISSUE_REQUEST_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be requested from the store. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.RequestLineId = n.RequestLineId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND (o.RequestLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.RequestedQty > o.RequestedQty OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_IssueLine_ActiveItem ON proj.TBL_STOCK_ISSUE_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be issued. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.IssueLineId = n.IssueLineId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND (o.IssueLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.Qty > o.Qty OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_AdjustmentLine_ActiveItem ON proj.TBL_STOCK_ADJUSTMENT_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be added to stock. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.AdjustmentLineId = n.AdjustmentLineId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND n.AdjustQty > 0
      AND (o.AdjustmentLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.AdjustQty > o.AdjustQty OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ReceiptLine_ActiveItem ON proj.TBL_STOCK_RECEIPT_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be received without a purchase order. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.ReceiptLineId = n.ReceiptLineId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    JOIN proj.TBL_STOCK_RECEIPT h ON h.ReceiptId = n.ReceiptId AND h.GrnId IS NULL
    WHERE n.IsActive = 1
      AND (o.ReceiptLineId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.Qty > o.Qty OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_SubcontractComponent_ActiveItem ON proj.TBL_SUBCONTRACT_COMPONENT AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be put on a subcontract order. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.ComponentId = n.ComponentId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND (o.ComponentId IS NULL OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR n.RequiredQty > o.RequiredQty OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_SubcontractOrder_ActiveItem ON proj.TBL_SUBCONTRACT_ORDER AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is inactive, so it cannot be put on a subcontract order. Make it active on the item page first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.SubcontractId = n.SubcontractId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.OutputItemId AND i.IsActive = 0
    WHERE n.IsActive = 1
      AND (o.SubcontractId IS NULL OR ISNULL(o.OutputItemId, 0) <> ISNULL(n.OutputItemId, 0) OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50993, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 25)
    PRINT 'Patch 0025 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.TR_BomDetail_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_BudgetItem_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_PrLine_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_PoLine_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_IssueRequestLine_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_IssueLine_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_AdjustmentLine_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_ReceiptLine_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_SubcontractComponent_ActiveItem') IS NOT NULL AND OBJECT_ID(N'proj.TR_SubcontractOrder_ActiveItem') IS NOT NULL)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (25, N'0025_block_inactive_items.sql', N'An inactive item cannot be put to new use.');
    PRINT 'Patch 0025 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0025 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
