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
SET QUOTED_IDENTIFIER ON;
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
