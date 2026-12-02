/* 0024_unit_change_blocks.sql
   A unit cannot be changed or mismatched once saved lines depend on it.
   Companies: India, UAE.  Source: 2026-12-01i_unit_change_blocks.sql.  Needs patch 0016.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0024 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 24)
BEGIN
    PRINT 'Patch 0024 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF OBJECT_ID(N'proj.fn_ItemUnitUse') IS NULL
BEGIN
    RAISERROR('Patch 0024 NOT run: patch 0016 must be applied first.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- 2026-12-01i  A unit cannot be changed or mismatched once anything depends on it.
--
-- Fault: several screens accepted a unit the stock routines do not convert, and the unit list, the
--        item conversions and the item unit could be changed in ways that re-read saved quantities.
-- Fix:   checks in the database, so every screen and import is covered.
--        only new lines, or lines whose unit or item is changed, are checked
--        1 stock issue, adjustment, stock receipt, job budget: item unit, or a unit with a conversion
--        2 stock transfer, issue request, subcontract: item unit only (these do not convert)
--        3 issue return = unit of the issue line; return to vendor = unit of the goods receipt line;
--          material out = unit of the subcontract component
--        4 issue request from a BOM: the BOM line must be in the item unit, and stays so
--        5 issue return approved through the approval screen now converts to the item unit
--        6 job budget: a quantity is not added to a line kept in another unit
--        7 conversions: only towards the item unit, kept while lines use them
--        8 unit list: a used unit keeps its code and name and cannot be deleted
-- Order: after 2026-12-01d. No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER FUNCTION proj.fn_ItemUnitUse (@ItemId INT)
RETURNS TABLE
AS
RETURN
    -- every live line that uses the item, with the unit it uses
    SELECT CONCAT(N'BOM of job ', h.JobId) AS Doc, d.UomId
    FROM proj.TBL_BOM_DETAILS d JOIN proj.TBL_BOM_HEADER h ON h.BomHeaderId = d.BomHeaderId
    WHERE d.ItemId = @ItemId AND d.IsActive = 1 AND h.IsActive = 1 AND ISNULL(h.BomStatus, '') <> 'Cancelled' AND d.UomId IS NOT NULL
    UNION ALL
    SELECT p.PrNumber, l.UomId FROM proj.TBL_PURCHASE_REQUEST_LINE l JOIN proj.TBL_PURCHASE_REQUEST p ON p.PrId = l.PrId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND p.IsActive = 1 AND p.Status NOT IN ('Cancelled', 'Rejected')
      AND ISNULL(l.LineStatus, '') <> 'Cancelled' AND l.UomId IS NOT NULL
    UNION ALL
    SELECT p.PoNumber, l.UomId FROM proj.TBL_PURCHASE_ORDER_LINE l JOIN proj.TBL_PURCHASE_ORDER p ON p.PoId = l.PoId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND p.IsActive = 1 AND p.Status NOT IN ('Cancelled', 'Rejected')
      AND ISNULL(l.LineStatus, '') <> 'Cancelled' AND l.UomId IS NOT NULL
    UNION ALL
    SELECT h.GrnNumber, d.UomId FROM proj.TBL_GRN_DETAIL d JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId
    WHERE d.ItemId = @ItemId AND d.IsActive = 1 AND h.IsActive = 1 AND h.Status <> 'Cancelled' AND d.UomId IS NOT NULL
    UNION ALL
    SELECT h.IssueNo, l.UomId FROM proj.TBL_STOCK_ISSUE_LINE l JOIN proj.TBL_STOCK_ISSUE h ON h.IssueId = l.IssueId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND h.IsActive = 1 AND h.Status <> 'Cancelled' AND l.UomId IS NOT NULL
    UNION ALL
    SELECT r.RequestNo, l.UomId FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE l JOIN proj.TBL_STOCK_ISSUE_REQUEST r ON r.RequestId = l.RequestId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND r.IsActive = 1 AND r.Status NOT IN ('Cancelled', 'Rejected') AND l.UomId IS NOT NULL
    UNION ALL
    SELECT h.ReturnNo, l.UomId FROM proj.TBL_STOCK_ISSUE_RETURN_LINE l JOIN proj.TBL_STOCK_ISSUE_RETURN h ON h.ReturnId = l.ReturnId
    WHERE l.ItemId = @ItemId AND h.IsActive = 1 AND h.Status NOT IN ('Cancelled', 'Rejected') AND l.UomId IS NOT NULL
    UNION ALL
    SELECT h.AdjustmentNo, l.UomId FROM proj.TBL_STOCK_ADJUSTMENT_LINE l JOIN proj.TBL_STOCK_ADJUSTMENT h ON h.AdjustmentId = l.AdjustmentId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND h.IsActive = 1 AND h.Status <> 'Cancelled' AND l.UomId IS NOT NULL
    UNION ALL
    SELECT h.TransferNo, l.UomId FROM proj.TBL_STOCK_TRANSFER_LINE l JOIN proj.TBL_STOCK_TRANSFER h ON h.TransferId = l.TransferId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND h.IsActive = 1 AND h.Status NOT IN ('Cancelled', 'Rejected') AND l.UomId IS NOT NULL
    UNION ALL
    SELECT h.RtvNumber, l.UomId FROM proj.TBL_RETURN_TO_VENDOR_LINE l JOIN proj.TBL_RETURN_TO_VENDOR h ON h.RtvId = l.RtvId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND h.IsActive = 1 AND h.Status <> 'Cancelled' AND l.UomId IS NOT NULL
    UNION ALL
    SELECT h.SrvNo, l.UomId FROM proj.TBL_SRV_LINE l JOIN proj.TBL_SRV_HEADER h ON h.SrvId = l.SrvId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND h.IsActive = 1 AND h.Status <> 'Cancelled' AND l.UomId IS NOT NULL
    UNION ALL
    SELECT CONCAT(N'Budget of job ', b.JobId), b.UomId FROM proj.TBL_JOB_BUDGET_ITEM b
    WHERE b.ItemId = @ItemId AND b.IsActive = 1 AND b.UomId IS NOT NULL
    UNION ALL
    SELECT s.SubcontractNo, s.OutputUomId FROM proj.TBL_SUBCONTRACT_ORDER s
    WHERE s.OutputItemId = @ItemId AND s.IsActive = 1 AND s.Status <> 'Cancelled' AND s.OutputUomId IS NOT NULL
    UNION ALL
    SELECT s.SubcontractNo, c.UomId FROM proj.TBL_SUBCONTRACT_COMPONENT c JOIN proj.TBL_SUBCONTRACT_ORDER s ON s.SubcontractId = c.SubcontractId
    WHERE c.ItemId = @ItemId AND c.IsActive = 1 AND s.IsActive = 1 AND s.Status <> 'Cancelled' AND c.UomId IS NOT NULL
    UNION ALL
    SELECT h.ReceiptNo, l.UomId FROM proj.TBL_STOCK_RECEIPT_LINE l JOIN proj.TBL_STOCK_RECEIPT h ON h.ReceiptId = l.ReceiptId
    WHERE l.ItemId = @ItemId AND l.IsActive = 1 AND h.IsActive = 1 AND h.Status <> 'Cancelled' AND l.UomId IS NOT NULL
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER FUNCTION proj.fn_UnitUsed (@UomId INT)
RETURNS TABLE
AS
RETURN
    -- first kind of record that stores this unit
    SELECT TOP 1 x.Used
    FROM (
        SELECT 1 AS Seq, N'items' AS Used WHERE EXISTS (SELECT 1 FROM proj.TBL_ITEM WHERE BaseUomId = @UomId)
        UNION ALL SELECT 2, N'items' WHERE EXISTS (SELECT 1 FROM proj.TBL_ITEM WHERE PurchaseUomId = @UomId)
        UNION ALL SELECT 3, N'items' WHERE EXISTS (SELECT 1 FROM proj.TBL_ITEM WHERE SalesUomId = @UomId)
        UNION ALL SELECT 4, N'unit conversions' WHERE EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION WHERE FromUomId = @UomId)
        UNION ALL SELECT 5, N'unit conversions' WHERE EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION WHERE ToUomId = @UomId)
        UNION ALL SELECT 6, N'jobs' WHERE EXISTS (SELECT 1 FROM proj.TBL_JOB WHERE PlannedUomId = @UomId)
        UNION ALL SELECT 7, N'job budgets' WHERE EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET WHERE UomId = @UomId)
        UNION ALL SELECT 8, N'job budgets' WHERE EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET_ITEM WHERE UomId = @UomId)
        UNION ALL SELECT 9, N'BOMs' WHERE EXISTS (SELECT 1 FROM proj.TBL_BOM_DETAILS WHERE UomId = @UomId)
        UNION ALL SELECT 10, N'purchase requests' WHERE EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_REQUEST_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 11, N'purchase orders' WHERE EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 12, N'goods receipts' WHERE EXISTS (SELECT 1 FROM proj.TBL_GRN_DETAIL WHERE UomId = @UomId)
        UNION ALL SELECT 13, N'service receipts' WHERE EXISTS (SELECT 1 FROM proj.TBL_SRV_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 14, N'returns to vendor' WHERE EXISTS (SELECT 1 FROM proj.TBL_RETURN_TO_VENDOR_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 15, N'stock receipts' WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_RECEIPT_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 16, N'issue requests' WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 17, N'issue notes' WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 18, N'issue returns' WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE_RETURN_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 19, N'stock adjustments' WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_ADJUSTMENT_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 20, N'stock transfers' WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_TRANSFER_LINE WHERE UomId = @UomId)
        UNION ALL SELECT 21, N'subcontract orders' WHERE EXISTS (SELECT 1 FROM proj.TBL_SUBCONTRACT_ORDER WHERE OutputUomId = @UomId)
        UNION ALL SELECT 22, N'subcontract orders' WHERE EXISTS (SELECT 1 FROM proj.TBL_SUBCONTRACT_COMPONENT WHERE UomId = @UomId)
        UNION ALL SELECT 23, N'material out' WHERE EXISTS (SELECT 1 FROM proj.TBL_MATERIAL_OUT_LINE WHERE UomId = @UomId)
    ) x
    ORDER BY x.Seq
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_IssueLine_UomCheck ON proj.TBL_STOCK_ISSUE_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': no unit conversion from ', u.UomCode, N' to ', b.UomCode,
           N'. Use unit ', b.UomCode, N', or add the conversion on the item page (UOM Conversions).')
    FROM inserted n
    LEFT JOIN deleted o ON o.IssueLineId = n.IssueLineId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.IssueLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0))
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = i.ItemId AND c.FromUomId = n.UomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50979, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_AdjustmentLine_UomCheck ON proj.TBL_STOCK_ADJUSTMENT_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': no unit conversion from ', u.UomCode, N' to ', b.UomCode,
           N'. Use unit ', b.UomCode, N', or add the conversion on the item page (UOM Conversions).')
    FROM inserted n
    LEFT JOIN deleted o ON o.AdjustmentLineId = n.AdjustmentLineId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.AdjustmentLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0))
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = i.ItemId AND c.FromUomId = n.UomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50979, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ReceiptLine_UomCheck ON proj.TBL_STOCK_RECEIPT_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': no unit conversion from ', u.UomCode, N' to ', b.UomCode,
           N'. Use unit ', b.UomCode, N', or add the conversion on the item page (UOM Conversions).')
    FROM inserted n
    LEFT JOIN deleted o ON o.ReceiptLineId = n.ReceiptLineId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.ReceiptLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0))
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = i.ItemId AND c.FromUomId = n.UomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50979, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_BudgetItem_UomCheck ON proj.TBL_JOB_BUDGET_ITEM AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': no unit conversion from ', u.UomCode, N' to ', b.UomCode,
           N'. Use unit ', b.UomCode, N', or add the conversion on the item page (UOM Conversions).')
    FROM inserted n
    LEFT JOIN deleted o ON o.BudgetItemId = n.BudgetItemId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.BudgetItemId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0))
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = i.ItemId AND c.FromUomId = n.UomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0)
      -- a new budget revision may carry a line forward as it was
      AND NOT (o.BudgetItemId IS NULL AND EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET_ITEM p
               WHERE p.JobId = n.JobId AND p.ItemId = n.ItemId AND p.UomId = n.UomId AND p.RvNo < n.RvNo));
    IF @Msg IS NOT NULL THROW 50979, @Msg, 1;
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N' is already on this budget header in another unit. Use the same unit.')
    FROM inserted n
    LEFT JOIN deleted o ON o.BudgetItemId = n.BudgetItemId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId
    JOIN proj.TBL_JOB_BUDGET_ITEM p ON p.JobId = n.JobId AND p.RvNo = n.RvNo AND p.CostCategoryId = n.CostCategoryId
                                   AND p.ItemId = n.ItemId AND p.IsActive = 1 AND p.BudgetItemId <> n.BudgetItemId
                                   AND ISNULL(p.UomId, i.BaseUomId) <> ISNULL(n.UomId, i.BaseUomId)
    WHERE n.IsActive = 1
      AND (o.BudgetItemId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.CostCategoryId, 0) <> ISNULL(n.CostCategoryId, 0))
      -- a new budget revision may carry a line forward as it was
      AND NOT (o.BudgetItemId IS NULL AND EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET_ITEM p
               WHERE p.JobId = n.JobId AND p.ItemId = n.ItemId AND p.UomId = n.UomId AND p.RvNo < n.RvNo));
    IF @Msg IS NOT NULL THROW 50986, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_TransferLine_UnitCheck ON proj.TBL_STOCK_TRANSFER_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': stock is transferred in the item unit ', b.UomCode, N' only, not ', u.UomCode, N'.')
    FROM inserted n
    LEFT JOIN deleted o ON o.TransferLineId = n.TransferLineId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.TransferLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0));
    IF @Msg IS NOT NULL THROW 50980, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_IssueRequestLine_UnitCheck ON proj.TBL_STOCK_ISSUE_REQUEST_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    DECLARE @c TABLE (RequestLineId INT, ItemId INT, UomId INT, BomId INT);
    INSERT INTO @c
    SELECT n.RequestLineId, n.ItemId, n.UomId, n.BomId
    FROM inserted n LEFT JOIN deleted o ON o.RequestLineId = n.RequestLineId
    WHERE n.IsActive = 1 AND (o.RequestLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.BomId, 0) <> ISNULL(n.BomId, 0));
    IF NOT EXISTS (SELECT 1 FROM @c) RETURN;

    -- the BOM line the request is pulled from must be in the item unit
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': the BOM line is in ', u.UomCode, N' but the store issues in ', b.UomCode,
           N'. Change the unit on the BOM line to ', b.UomCode, N' first.')
    FROM @c n
    JOIN proj.TBL_BOM_DETAILS d ON d.BomId = n.BomId AND d.ItemId = n.ItemId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = d.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE d.UomId <> i.BaseUomId;
    IF @Msg IS NOT NULL THROW 50981, @Msg, 1;

    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': stock is requested in the item unit ', b.UomCode, N' only, not ', u.UomCode, N'.')
    FROM @c n
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.UomId <> i.BaseUomId;
    IF @Msg IS NOT NULL THROW 50980, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_SubcontractComponent_UnitCheck ON proj.TBL_SUBCONTRACT_COMPONENT AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': subcontract material is counted in the item unit ', b.UomCode, N' only, not ', u.UomCode, N'.')
    FROM inserted n
    LEFT JOIN deleted o ON o.ComponentId = n.ComponentId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.UomId <> i.BaseUomId
      AND (o.ComponentId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0));
    IF @Msg IS NOT NULL THROW 50980, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_SubcontractOrder_UnitCheck ON proj.TBL_SUBCONTRACT_ORDER AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': subcontract output is received in the item unit ', b.UomCode, N' only, not ', u.UomCode, N'.')
    FROM inserted n
    LEFT JOIN deleted o ON o.SubcontractId = n.SubcontractId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.OutputItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.OutputUomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.OutputUomId <> i.BaseUomId
      AND (o.SubcontractId IS NULL OR ISNULL(o.OutputUomId, 0) <> ISNULL(n.OutputUomId, 0) OR ISNULL(o.OutputItemId, 0) <> ISNULL(n.OutputItemId, 0));
    IF @Msg IS NOT NULL THROW 50980, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_MaterialOutLine_UnitCheck ON proj.TBL_MATERIAL_OUT_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': use the unit of the subcontract component (', m.UomCode, N').')
    FROM inserted n
    LEFT JOIN deleted o ON o.MaterialOutLineId = n.MaterialOutLineId
    JOIN proj.TBL_SUBCONTRACT_COMPONENT c ON c.ComponentId = n.ComponentId
    JOIN proj.TBL_ITEM i ON i.ItemId = c.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = c.UomId
    WHERE n.IsActive = 1 AND n.UomId <> c.UomId
      AND (o.MaterialOutLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.ComponentId, 0) <> ISNULL(n.ComponentId, 0));
    IF @Msg IS NOT NULL THROW 50985, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_BomDetail_RequestUnitLock ON proj.TBL_BOM_DETAILS AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': the BOM unit cannot be changed. ', r.RequestNo, N' already requests this line in ', m.UomCode, N'.')
    FROM inserted n
    JOIN deleted o ON o.BomId = n.BomId AND o.ItemId = n.ItemId AND ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0)
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId
    JOIN proj.TBL_STOCK_ISSUE_REQUEST_LINE l ON l.BomId = n.BomId AND l.ItemId = n.ItemId AND l.IsActive = 1
    JOIN proj.TBL_STOCK_ISSUE_REQUEST r ON r.RequestId = l.RequestId AND r.IsActive = 1 AND r.Status NOT IN ('Cancelled', 'Rejected')
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = ISNULL(l.UomId, i.BaseUomId)
    WHERE n.IsActive = 1 AND m.UomId <> n.UomId;
    IF @Msg IS NOT NULL THROW 50982, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_IssueReturnLine_UnitCheck ON proj.TBL_STOCK_ISSUE_RETURN_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': return in the unit of the issue line (', m.UomCode, N').')
    FROM inserted n
    LEFT JOIN deleted o ON o.ReturnLineId = n.ReturnLineId
    JOIN proj.TBL_STOCK_ISSUE_LINE s ON s.IssueLineId = n.IssueLineId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = ISNULL(s.UomId, i.BaseUomId)
    WHERE ISNULL(n.UomId, i.BaseUomId) <> m.UomId
      AND (o.ReturnLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.IssueLineId, 0) <> ISNULL(n.IssueLineId, 0));
    IF @Msg IS NOT NULL THROW 50983, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_RtvLine_UnitCheck ON proj.TBL_RETURN_TO_VENDOR_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': return in the unit of the goods receipt line (', m.UomCode, N').')
    FROM inserted n
    LEFT JOIN deleted o ON o.RtvLineId = n.RtvLineId
    JOIN proj.TBL_GRN_DETAIL g ON g.GrnDetailId = n.GrnDetailId
    JOIN proj.TBL_ITEM i ON i.ItemId = g.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = ISNULL(g.UomId, i.BaseUomId)
    WHERE n.IsActive = 1 AND ISNULL(n.UomId, i.BaseUomId) <> m.UomId
      AND (o.RtvLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.GrnDetailId, 0) <> ISNULL(n.GrnDetailId, 0));
    IF @Msg IS NOT NULL THROW 50984, @Msg, 1;

    -- lines without a goods receipt line
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': no unit conversion from ', u.UomCode, N' to ', b.UomCode,
           N'. Use unit ', b.UomCode, N', or add the conversion on the item page (UOM Conversions).')
    FROM inserted n
    LEFT JOIN deleted o ON o.RtvLineId = n.RtvLineId
    JOIN proj.TBL_ITEM      i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND t.IsStockable = 1
    JOIN proj.TBL_ITEM_UOM  u ON u.UomId = n.UomId
    JOIN proj.TBL_ITEM_UOM  b ON b.UomId = i.BaseUomId
    WHERE n.IsActive = 1 AND n.GrnDetailId IS NULL AND n.UomId <> i.BaseUomId
      AND (o.RtvLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0) OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.GrnDetailId, 0) <> ISNULL(n.GrnDetailId, 0))
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = i.ItemId AND c.FromUomId = n.UomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50979, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_PostIssueReturnApproval
    @ReturnId INT,
    @PostedBy NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @IssueId    INT,
                @ReturnNo   NVARCHAR(30),
                @ReturnDate DATE;

        SELECT @IssueId = r.IssueId, @ReturnNo = r.ReturnNo, @ReturnDate = r.ReturnDate
        FROM proj.TBL_STOCK_ISSUE_RETURN r
        WHERE r.ReturnId = @ReturnId AND r.IsActive = 1;

        IF @IssueId IS NULL THROW 60200, 'Issue Return not found.', 1;

        IF EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER
                   WHERE TransType = 'RETURN' AND RefId = @ReturnId)
        BEGIN
            COMMIT TRANSACTION;
            RETURN;
        END

        DECLARE @CostingType NVARCHAR(20), @JobId NVARCHAR(50);
        SELECT @CostingType = CostingType, @JobId = JobId
        FROM proj.TBL_STOCK_ISSUE WHERE IssueId = @IssueId;

        DECLARE @ReturnLineId INT, @IssueLineId INT, @ItemId INT, @ReturnQty DECIMAL(18,4), @UnitCost DECIMAL(18,4),
                @SourceJobId NVARCHAR(50), @IssuedQty DECIMAL(18,4), @AlreadyPosted DECIMAL(18,4), @GuardMsg NVARCHAR(400),
                @UomId INT, @BaseUomId INT, @ConvFactor DECIMAL(18,6), @StockQty DECIMAL(18,4), @StockUnitCost DECIMAL(18,4);

        DECLARE line_cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT ReturnLineId, IssueLineId, ItemId, ReturnQty, UnitCost, UomId
            FROM proj.TBL_STOCK_ISSUE_RETURN_LINE
            WHERE ReturnId = @ReturnId;
        OPEN line_cur;
        FETCH NEXT FROM line_cur INTO @ReturnLineId, @IssueLineId, @ItemId, @ReturnQty, @UnitCost, @UomId;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SELECT @IssuedQty = Qty FROM proj.TBL_STOCK_ISSUE_LINE WHERE IssueLineId = @IssueLineId;
            SELECT @AlreadyPosted = ISNULL(SUM(rl2.ReturnQty), 0)
            FROM proj.TBL_STOCK_ISSUE_RETURN_LINE rl2
            WHERE rl2.IssueLineId = @IssueLineId
              AND rl2.ReturnId <> @ReturnId
              AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER sl2 WHERE sl2.TransType = 'RETURN' AND sl2.RefId = rl2.ReturnId);

            IF (@AlreadyPosted + @ReturnQty) > ISNULL(@IssuedQty, 0)
            BEGIN
                SET @GuardMsg = 'Blocked: return would exceed issued qty for line ' + CAST(@IssueLineId AS NVARCHAR(20));
                RAISERROR(@GuardMsg, 16, 1);
            END

            -- 2026-12-01i the stock is kept in the base unit
            SELECT @BaseUomId = BaseUomId FROM proj.TBL_ITEM WHERE ItemId = @ItemId;
            IF @UomId IS NOT NULL AND @BaseUomId IS NOT NULL AND @UomId <> @BaseUomId
            BEGIN
                SET @ConvFactor = NULL;
                SELECT @ConvFactor = ConversionFactor FROM proj.TBL_ITEM_UOM_CONVERSION
                WHERE ItemId = @ItemId AND FromUomId = @UomId AND ToUomId = @BaseUomId AND IsActive = 1;
                IF ISNULL(@ConvFactor, 0) = 0
                BEGIN
                    SET @GuardMsg = CONCAT(N'No unit conversion for item ',
                        (SELECT ItemCode FROM proj.TBL_ITEM WHERE ItemId = @ItemId), N'. Add it on the item page (UOM Conversions).');
                    THROW 50979, @GuardMsg, 1;
                END
                SELECT @StockQty = @ReturnQty * @ConvFactor, @StockUnitCost = @UnitCost / @ConvFactor;
            END
            ELSE
                SELECT @StockQty = @ReturnQty, @StockUnitCost = @UnitCost;

            SET @SourceJobId = NULL;
            DECLARE @IssueLedgerJobId NVARCHAR(50);
            SELECT TOP 1 @IssueLedgerJobId = sl.JobId
            FROM proj.TBL_STOCK_LEDGER sl
            WHERE sl.RefId = @IssueId AND sl.TransType = 'ISSUE' AND sl.ItemId = @ItemId
            ORDER BY sl.LedgerId DESC;

            IF @IssueLedgerJobId IS NOT NULL AND @IssueLedgerJobId <> @JobId
                SET @SourceJobId = @IssueLedgerJobId;

            IF @SourceJobId IS NOT NULL
            BEGIN
                INSERT INTO proj.TBL_STOCK_LEDGER
                    (ItemId, TransDate, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, IsJobStock, JobId, CreatedBy)
                VALUES
                    (@ItemId, @ReturnDate, 'RETURN', @ReturnId, @ReturnNo,
                     @StockQty, 0, @StockUnitCost, 0, @SourceJobId, @PostedBy);

                UPDATE proj.TBL_STOCK_BALANCE
                SET QtyOnHand = QtyOnHand + @StockQty, UpdatedDate = GETDATE()
                WHERE ItemId = @ItemId;
                IF @@ROWCOUNT = 0
                    INSERT INTO proj.TBL_STOCK_BALANCE (ItemId, QtyOnHand, QtyJobStock, AvgUnitCost, UpdatedDate)
                    VALUES (@ItemId, @StockQty, 0, @StockUnitCost, GETDATE());
            END
            ELSE
            BEGIN
                DECLARE @IsJobStock BIT = CASE WHEN @CostingType = 'EXC_COSTING' THEN 1 ELSE 0 END;

                INSERT INTO proj.TBL_STOCK_LEDGER
                    (ItemId, TransDate, TransType, RefId, RefNo, QtyIn, QtyOut,
                     UnitCost, IsJobStock, JobId, CreatedBy)
                VALUES
                    (@ItemId, @ReturnDate, 'RETURN', @ReturnId, @ReturnNo,
                     @StockQty, 0, @StockUnitCost, @IsJobStock, @JobId, @PostedBy);

                IF @CostingType = 'INC_COSTING'
                BEGIN
                    UPDATE proj.TBL_STOCK_BALANCE
                    SET QtyOnHand = QtyOnHand + @StockQty, UpdatedDate = GETDATE()
                    WHERE ItemId = @ItemId;
                    IF @@ROWCOUNT = 0
                        INSERT INTO proj.TBL_STOCK_BALANCE (ItemId, QtyOnHand, QtyJobStock, AvgUnitCost, UpdatedDate)
                        VALUES (@ItemId, @StockQty, 0, @StockUnitCost, GETDATE());
                END
                ELSE
                BEGIN
                    UPDATE proj.TBL_STOCK_BALANCE
                    SET QtyOnHand = QtyOnHand + @StockQty,
                        QtyJobStock = QtyJobStock + @StockQty,
                        UpdatedDate = GETDATE()
                    WHERE ItemId = @ItemId;
                    IF @@ROWCOUNT = 0
                        INSERT INTO proj.TBL_STOCK_BALANCE (ItemId, QtyOnHand, QtyJobStock, AvgUnitCost, UpdatedDate)
                        VALUES (@ItemId, @StockQty, @StockQty, @StockUnitCost, GETDATE());
                END
            END

            FETCH NEXT FROM line_cur INTO @ReturnLineId, @IssueLineId, @ItemId, @ReturnQty, @UnitCost, @UomId;
        END
        CLOSE line_cur;
        DEALLOCATE line_cur;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER   PROCEDURE proj.sp_SetJobBudgetItem
    @BudgetItemId   INT           = 0,
    @JobId          NVARCHAR(50),
    @RvNo           INT           = 0,
    @CostCategoryId INT,
    @ItemId         INT,
    @Qty            DECIMAL(18,4) = 0,
    @UomId          INT           = NULL,
    @UnitPrice      DECIMAL(18,4) = 0,
    @Notes          NVARCHAR(300) = NULL,
    @CreatedBy      NVARCHAR(100),
    @ModifiedBy     NVARCHAR(100) = NULL,
    @Reason         NVARCHAR(500) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    -- 2026-11-15a a closed job's budget cannot be changed
    EXEC proj.sp_AssertJobOpen @JobId;
    BEGIN TRANSACTION;
    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM proj.TBL_JOB WHERE JobId=@JobId AND ApprovalStatus='Approved')
            THROW 50702, 'The job must be approved before its budget can be edited.', 1;
        IF EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET WHERE JobId=@JobId AND RvNo=@RvNo AND IsApproved=1)
            THROW 50700, 'This budget revision is approved and locked. Revise it to edit.', 1;
        IF ISNULL(@Qty,0) <= 0 THROW 50701, 'Qty must be greater than zero.', 1;

        IF @BudgetItemId > 0
        BEGIN
            DECLARE @OldItemId   INT,
                    @OldQtyCheck DECIMAL(18,4);

            SELECT @OldItemId   = ItemId,
                   @OldQtyCheck = Qty
            FROM proj.TBL_JOB_BUDGET_ITEM
            WHERE BudgetItemId = @BudgetItemId;

            -- Swapping the item on a committed line would orphan the PR/PO/GRN:
            -- they keep pointing at the old item, which the budget no longer holds.
            IF @OldItemId IS NOT NULL AND @OldItemId <> @ItemId
            BEGIN
                DECLARE @sPr DECIMAL(18,4), @sPo DECIMAL(18,4), @sGrn DECIMAL(18,4);
                SELECT @sPr = PrQty, @sPo = PoQty, @sGrn = GrnQty
                FROM proj.fn_JobItemCommitted(@JobId, @OldItemId);

                IF (@sPr + @sPo + @sGrn) > 0
                BEGIN
                    DECLARE @OldCode NVARCHAR(100) =
                        ISNULL((SELECT ItemCode FROM proj.TBL_ITEM WHERE ItemId = @OldItemId),
                               CAST(@OldItemId AS NVARCHAR(20)));
                    DECLARE @SwapMsg NVARCHAR(500) =
                        'Item ' + @OldCode + ' is committed ('
                        + STUFF(
                            CASE WHEN @sPr  > 0 THEN ', PR '  + proj.fn_TrimQty(@sPr)  ELSE '' END
                          + CASE WHEN @sPo  > 0 THEN ', PO '  + proj.fn_TrimQty(@sPo)  ELSE '' END
                          + CASE WHEN @sGrn > 0 THEN ', GRN ' + proj.fn_TrimQty(@sGrn) ELSE '' END, 1, 2, '')
                        + '). Cancel those, or add the new item as a separate line.';
                    THROW 50704, @SwapMsg, 1;
                END
            END

            -- Pre-existing rule, unchanged: costing-required jobs may not have a
            -- budget qty reduced below what is already committed.
            DECLARE @IsCostingRequired BIT;
            SELECT @IsCostingRequired = jt.IsCostingRequired
            FROM proj.TBL_JOB j
            JOIN proj.TBL_JOBTYPE jt ON jt.JobTypeId = j.JobTypeId
            WHERE j.JobId = @JobId;

            IF @IsCostingRequired = 1 AND @Qty < @OldQtyCheck
            BEGIN
                DECLARE @PrQty  DECIMAL(18,4),
                        @PoQty  DECIMAL(18,4),
                        @GrnQty DECIMAL(18,4),
                        @Floor  DECIMAL(18,4);

                SELECT @PrQty = PrQty, @PoQty = PoQty, @GrnQty = GrnQty
                FROM proj.fn_JobItemCommitted(@JobId, @ItemId);

                SELECT @Floor = MAX(v) FROM (VALUES (@PrQty), (@PoQty), (@GrnQty)) AS t(v);

                IF @Qty < @Floor
                BEGIN
                    DECLARE @ErrMsg NVARCHAR(500) =
                        'Qty cannot go below the committed ' + proj.fn_TrimQty(@Floor) + ' ('
                        + STUFF(
                            CASE WHEN @PrQty  > 0 THEN ', PR '  + proj.fn_TrimQty(@PrQty)  ELSE '' END
                          + CASE WHEN @PoQty  > 0 THEN ', PO '  + proj.fn_TrimQty(@PoQty)  ELSE '' END
                          + CASE WHEN @GrnQty > 0 THEN ', GRN ' + proj.fn_TrimQty(@GrnQty) ELSE '' END, 1, 2, '')
                        + ').';
                    THROW 50703, @ErrMsg, 1;
                END
            END
        END

        IF @UomId IS NULL SET @UomId = (SELECT BaseUomId FROM proj.TBL_ITEM WHERE ItemId=@ItemId);

        DECLARE @newId INT = @BudgetItemId, @oldQty DECIMAL(18,4), @oldPrice DECIMAL(18,4), @act NVARCHAR(20);
        DECLARE @who NVARCHAR(100) = ISNULL(@ModifiedBy, @CreatedBy);

        IF @BudgetItemId IS NULL OR @BudgetItemId <= 0
        BEGIN
            DECLARE @existId INT = (SELECT TOP 1 BudgetItemId FROM proj.TBL_JOB_BUDGET_ITEM
                WHERE JobId=@JobId AND RvNo=@RvNo AND CostCategoryId=@CostCategoryId AND ItemId=@ItemId AND IsActive=1);
            IF @existId IS NOT NULL
            BEGIN
                -- 2026-12-01i a quantity is never added to a line kept in another unit
                DECLARE @UnitMsg NVARCHAR(400) =
                    (SELECT CONCAT(N'Item ', i.ItemCode, N' is already on this budget in ', u.UomCode, N'. Edit that line, or use the same unit.')
                     FROM proj.TBL_JOB_BUDGET_ITEM b JOIN proj.TBL_ITEM i ON i.ItemId = b.ItemId
                     JOIN proj.TBL_ITEM_UOM u ON u.UomId = ISNULL(b.UomId, i.BaseUomId)
                     WHERE b.BudgetItemId = @existId AND u.UomId <> ISNULL(@UomId, i.BaseUomId));
                IF @UnitMsg IS NOT NULL THROW 50986, @UnitMsg, 1;
                SELECT @oldQty = Qty, @oldPrice = UnitPrice FROM proj.TBL_JOB_BUDGET_ITEM WHERE BudgetItemId=@existId;
                UPDATE proj.TBL_JOB_BUDGET_ITEM
                SET Qty = Qty + @Qty,
                    UnitPrice = CASE WHEN ISNULL(@UnitPrice,0) > 0 THEN @UnitPrice ELSE UnitPrice END,
                    UomId = @UomId, ModifiedBy = @CreatedBy, ModifiedDate = GETDATE()
                WHERE BudgetItemId = @existId;
                SET @newId = @existId;
                INSERT INTO proj.TBL_JOB_BUDGET_ITEM_LOG (BudgetItemId,JobId,RvNo,CostCategoryId,ItemId,Action,OldQty,NewQty,OldUnitPrice,NewUnitPrice,ChangedBy,Reason)
                VALUES (@existId,@JobId,@RvNo,@CostCategoryId,@ItemId,'INCREASE',@oldQty,@oldQty+@Qty,@oldPrice,
                        CASE WHEN ISNULL(@UnitPrice,0)>0 THEN @UnitPrice ELSE @oldPrice END,@who,@Reason);
            END
            ELSE
            BEGIN
                INSERT INTO proj.TBL_JOB_BUDGET_ITEM (JobId, RvNo, CostCategoryId, ItemId, Qty, UomId, UnitPrice, Notes, CreatedBy)
                VALUES (@JobId, @RvNo, @CostCategoryId, @ItemId, @Qty, @UomId, @UnitPrice, @Notes, @CreatedBy);
                SET @newId = CAST(SCOPE_IDENTITY() AS INT);
                INSERT INTO proj.TBL_JOB_BUDGET_ITEM_LOG (BudgetItemId,JobId,RvNo,CostCategoryId,ItemId,Action,OldQty,NewQty,OldUnitPrice,NewUnitPrice,ChangedBy,Reason)
                VALUES (@newId,@JobId,@RvNo,@CostCategoryId,@ItemId,'ADD',NULL,@Qty,NULL,@UnitPrice,@who,@Reason);
            END
        END
        ELSE
        BEGIN
            SELECT @oldQty = Qty, @oldPrice = UnitPrice FROM proj.TBL_JOB_BUDGET_ITEM WHERE BudgetItemId=@BudgetItemId;
            UPDATE proj.TBL_JOB_BUDGET_ITEM
            SET ItemId=@ItemId, Qty=@Qty, UomId=@UomId, UnitPrice=@UnitPrice, Notes=@Notes, ModifiedBy=@ModifiedBy, ModifiedDate=GETDATE()
            WHERE BudgetItemId=@BudgetItemId;
            SET @act = CASE WHEN @Qty > @oldQty THEN 'INCREASE' WHEN @Qty < @oldQty THEN 'DECREASE' ELSE 'UPDATE' END;
            INSERT INTO proj.TBL_JOB_BUDGET_ITEM_LOG (BudgetItemId,JobId,RvNo,CostCategoryId,ItemId,Action,OldQty,NewQty,OldUnitPrice,NewUnitPrice,ChangedBy,Reason)
            VALUES (@BudgetItemId,@JobId,@RvNo,@CostCategoryId,@ItemId,@act,@oldQty,@Qty,@oldPrice,@UnitPrice,@who,@Reason);
        END

        COMMIT;
        SELECT @newId AS BudgetItemId;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_ImportJobBudgetItem
    @JobId        NVARCHAR(50),
    @RvNo         INT,
    @BudgetHeader NVARCHAR(200) = NULL,
    @ItemCode     NVARCHAR(50),
    @Qty          DECIMAL(18,4),
    @UnitPrice    DECIMAL(18,4) = 0,
    @By           NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    -- 2026-11-15a a closed job's budget cannot be changed
    EXEC proj.sp_AssertJobOpen @JobId;

    IF NOT EXISTS (SELECT 1 FROM proj.TBL_JOB WHERE JobId=@JobId AND ApprovalStatus='Approved')
        BEGIN SELECT 0 AS Success, 'The job must be approved before its budget can be edited.' AS Message; RETURN; END

    DECLARE @ItemId INT = (SELECT TOP 1 ItemId FROM proj.TBL_ITEM WHERE ItemCode = @ItemCode);
    IF @ItemId IS NULL BEGIN SELECT 0 AS Success, CONCAT('Item not found: ', @ItemCode) AS Message; RETURN; END
    IF ISNULL(@Qty,0) <= 0 BEGIN SELECT 0 AS Success, 'Qty must be greater than zero.' AS Message; RETURN; END

    DECLARE @Costing BIT, @JobCat INT;
    SELECT @Costing = ISNULL(jt.IsCostingRequired,1), @JobCat = j.BudgetCategoryId
    FROM proj.TBL_JOB j JOIN proj.TBL_JOBTYPE jt ON jt.JobTypeId = j.JobTypeId WHERE j.JobId = @JobId;

    DECLARE @CatId INT;
    -- The sheet's BudgetHeader always wins. A job with its own linked header
    -- (TBL_JOB.BudgetCategoryId) uses it only as the fallback for blank rows -
    -- a default, not a lock - so in-house jobs budget across as many headers as
    -- they need. @Costing is deliberately no longer part of this decision.
    IF NULLIF(LTRIM(RTRIM(ISNULL(@BudgetHeader, N''))), N'') IS NULL
        SET @CatId = @JobCat;
    ELSE
        SET @CatId = (SELECT TOP 1 ExpenseCategoryId FROM proj.TBL_JOB_EXPENSE_CATEGORY
                      WHERE IsActive=1 AND UsedForBudget=1 AND (CategoryCode=@BudgetHeader OR CategoryName=@BudgetHeader));

    IF @CatId IS NULL BEGIN SELECT 0 AS Success, CONCAT('Budget header not found: ', ISNULL(@BudgetHeader,'(blank)')) AS Message; RETURN; END

    BEGIN TRY
        BEGIN TRAN;
        IF EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET WHERE JobId=@JobId AND RvNo=@RvNo AND IsApproved=1)
            THROW 50720, 'Budget revision is approved and locked.', 1;

        DECLARE @Uom INT = (SELECT BaseUomId FROM proj.TBL_ITEM WHERE ItemId=@ItemId);
        DECLARE @existId INT = (SELECT TOP 1 BudgetItemId FROM proj.TBL_JOB_BUDGET_ITEM
            WHERE JobId=@JobId AND RvNo=@RvNo AND CostCategoryId=@CatId AND ItemId=@ItemId AND IsActive=1);
        DECLARE @oldQty DECIMAL(18,4), @oldPrice DECIMAL(18,4);
        IF @existId IS NOT NULL
        BEGIN
            -- 2026-12-01i a quantity is never added to a line kept in another unit
            DECLARE @UnitMsg NVARCHAR(400) =
                (SELECT CONCAT(N'Item ', i.ItemCode, N' is already on this budget in ', u.UomCode, N'. Edit that line, or use the same unit.')
                 FROM proj.TBL_JOB_BUDGET_ITEM b JOIN proj.TBL_ITEM i ON i.ItemId = b.ItemId
                 JOIN proj.TBL_ITEM_UOM u ON u.UomId = ISNULL(b.UomId, i.BaseUomId)
                 WHERE b.BudgetItemId = @existId AND u.UomId <> ISNULL(@Uom, i.BaseUomId));
            IF @UnitMsg IS NOT NULL THROW 50986, @UnitMsg, 1;
            SELECT @oldQty = Qty, @oldPrice = UnitPrice FROM proj.TBL_JOB_BUDGET_ITEM WHERE BudgetItemId=@existId;
            UPDATE proj.TBL_JOB_BUDGET_ITEM
            SET Qty = Qty + @Qty,
                UnitPrice = CASE WHEN ISNULL(@UnitPrice,0) > 0 THEN @UnitPrice ELSE UnitPrice END,
                ModifiedBy = @By, ModifiedDate = GETDATE()
            WHERE BudgetItemId = @existId;
            INSERT INTO proj.TBL_JOB_BUDGET_ITEM_LOG (BudgetItemId,JobId,RvNo,CostCategoryId,ItemId,Action,OldQty,NewQty,OldUnitPrice,NewUnitPrice,ChangedBy)
            VALUES (@existId,@JobId,@RvNo,@CatId,@ItemId,'INCREASE',@oldQty,@oldQty+@Qty,@oldPrice,
                    CASE WHEN ISNULL(@UnitPrice,0)>0 THEN @UnitPrice ELSE @oldPrice END,@By);
        END
        ELSE
        BEGIN
            INSERT INTO proj.TBL_JOB_BUDGET_ITEM (JobId, RvNo, CostCategoryId, ItemId, Qty, UomId, UnitPrice, CreatedBy)
            VALUES (@JobId, @RvNo, @CatId, @ItemId, @Qty, @Uom, @UnitPrice, @By);
            INSERT INTO proj.TBL_JOB_BUDGET_ITEM_LOG (BudgetItemId,JobId,RvNo,CostCategoryId,ItemId,Action,OldQty,NewQty,OldUnitPrice,NewUnitPrice,ChangedBy)
            VALUES (CAST(SCOPE_IDENTITY() AS INT),@JobId,@RvNo,@CatId,@ItemId,'ADD',NULL,@Qty,NULL,@UnitPrice,@By);
        END

        DECLARE @Sum DECIMAL(18,2) = ISNULL((SELECT SUM(Qty*UnitPrice) FROM proj.TBL_JOB_BUDGET_ITEM
            WHERE JobId=@JobId AND RvNo=@RvNo AND CostCategoryId=@CatId AND IsActive=1),0);
        EXEC proj.sp_SetJobBudget @JobId=@JobId, @CostCategoryId=@CatId, @RvNo=@RvNo, @BudgetedAmount=@Sum, @CreatedBy=@By;

        COMMIT;
        SELECT 1 AS Success, CASE WHEN @existId IS NOT NULL THEN 'Merged into existing item' ELSE 'Imported' END AS Message;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        SELECT 0 AS Success, ERROR_MESSAGE() AS Message;
    END CATCH
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ItemUomConversion_Valid ON proj.TBL_ITEM_UOM_CONVERSION AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': a conversion must lead to the item unit ', b.UomCode, N'.')
    FROM inserted n
    LEFT JOIN deleted o ON o.ConversionId = n.ConversionId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_UOM b ON b.UomId = i.BaseUomId
    WHERE ISNULL(n.IsActive, 1) = 1 AND n.ToUomId <> i.BaseUomId
      AND (o.ConversionId IS NULL OR o.ItemId <> n.ItemId OR o.FromUomId <> n.FromUomId OR o.ToUomId <> n.ToUomId
           OR o.ConversionFactor <> n.ConversionFactor OR ISNULL(o.IsActive, 1) = 0);
    IF @Msg IS NOT NULL THROW 50989, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ItemUomConversion_LineLock ON proj.TBL_ITEM_UOM_CONVERSION AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);

    -- a conversion that open lines depend on cannot be removed or pointed at other units
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': this unit conversion cannot be removed or changed. ', x.Doc, N' uses ', m.UomCode, N'.')
    FROM deleted o
    JOIN proj.TBL_ITEM i ON i.ItemId = o.ItemId AND i.BaseUomId = o.ToUomId AND o.FromUomId <> o.ToUomId
    CROSS APPLY proj.fn_ItemUnitUse(o.ItemId) x
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = x.UomId
    WHERE ISNULL(o.IsActive, 1) = 1 AND x.UomId = o.FromUomId
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = o.ItemId AND c.FromUomId = o.FromUomId AND c.ToUomId = o.ToUomId
                        AND ISNULL(c.IsActive, 1) = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50990, @Msg, 1;

    -- the factor of a posted stock receipt stays
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': this conversion factor cannot be changed. ', h.ReceiptNo, N' was posted with it.')
    FROM deleted o
    JOIN inserted n ON n.ConversionId = o.ConversionId AND n.ConversionFactor <> o.ConversionFactor
    JOIN proj.TBL_STOCK_RECEIPT_LINE l ON l.ItemId = o.ItemId AND l.UomId = o.FromUomId AND l.IsActive = 1
    JOIN proj.TBL_STOCK_RECEIPT h ON h.ReceiptId = l.ReceiptId AND h.IsActive = 1 AND h.Status IN ('Posted', 'Confirmed')
    JOIN proj.TBL_ITEM i ON i.ItemId = o.ItemId;
    IF @Msg IS NOT NULL THROW 50990, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ItemUom_UsedLock ON proj.TBL_ITEM_UOM AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Unit ', o.UomCode, N': its code and name cannot be changed because ', u.Used, N' use it. Add a new unit instead.')
    FROM inserted n
    JOIN deleted o ON o.UomId = n.UomId AND (ISNULL(o.UomCode, N'') <> ISNULL(n.UomCode, N'') OR ISNULL(o.UomName, N'') <> ISNULL(n.UomName, N''))
    CROSS APPLY proj.fn_UnitUsed(o.UomId) u;
    IF @Msg IS NOT NULL THROW 50991, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ItemUom_UsedDelete ON proj.TBL_ITEM_UOM INSTEAD OF DELETE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Unit ', o.UomCode, N' cannot be deleted because ', u.Used, N' use it. Make it inactive instead.')
    FROM deleted o CROSS APPLY proj.fn_UnitUsed(o.UomId) u;
    IF @Msg IS NOT NULL THROW 50992, @Msg, 1;
    DELETE t FROM proj.TBL_ITEM_UOM t JOIN deleted o ON o.UomId = t.UomId;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 24)
    PRINT 'Patch 0024 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.fn_UnitUsed') IS NOT NULL AND OBJECT_ID(N'proj.TR_IssueLine_UomCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_AdjustmentLine_UomCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_ReceiptLine_UomCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_BudgetItem_UomCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_TransferLine_UnitCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_IssueRequestLine_UnitCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_SubcontractComponent_UnitCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_SubcontractOrder_UnitCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_MaterialOutLine_UnitCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_BomDetail_RequestUnitLock') IS NOT NULL AND OBJECT_ID(N'proj.TR_IssueReturnLine_UnitCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_RtvLine_UnitCheck') IS NOT NULL AND OBJECT_ID(N'proj.TR_ItemUomConversion_Valid') IS NOT NULL AND OBJECT_ID(N'proj.TR_ItemUomConversion_LineLock') IS NOT NULL AND OBJECT_ID(N'proj.TR_ItemUom_UsedLock') IS NOT NULL AND OBJECT_ID(N'proj.TR_ItemUom_UsedDelete') IS NOT NULL AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_PostIssueReturnApproval')) LIKE N'%@StockQty%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SetJobBudgetItem')) LIKE N'%50986%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_ImportJobBudgetItem')) LIKE N'%50986%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.fn_ItemUnitUse')) LIKE N'%TBL_STOCK_RECEIPT_LINE%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (24, N'0024_unit_change_blocks.sql', N'A unit cannot be changed or mismatched once saved lines depend on it.');
    PRINT 'Patch 0024 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0024 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
