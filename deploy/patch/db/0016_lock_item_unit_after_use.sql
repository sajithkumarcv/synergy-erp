/* 0016_lock_item_unit_after_use.sql
   Item and unit data cannot be changed once in use.
   Companies: India, UAE (after screen test).  Source: 2026-12-01d_lock_item_and_unit_after_use.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0016 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 16)
BEGIN
    PRINT 'Patch 0016 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-01d  Item and unit data cannot be changed once it is in use.
--
-- Fault: an item's base unit, type and stockable flag, the unit on BOM / PR / PO / GRN lines, unit conversions
--        and the item itself could be changed or deleted after documents and stock already used them.
--        Old quantities then read in another unit, and BOM / PR / PO quantity totals mix units.
-- Fix:   checks in the database, so every screen and import is covered.
--        1 base unit: changeable only when every line already using the item is in the new unit
--        2 goods -> service type and "stockable off": refused while there is stock
--        3 BOM unit locked once a PR uses the line;  PR = BOM unit;  PO = PR unit;  GRN = PO unit
--        4 a unit conversion used by posted stock cannot be changed or removed
--        5 an item used anywhere cannot be deleted (before: half of it was deleted, then the delete failed)
--        6 BOM import does not add a quantity in another unit onto an existing line
--        Existing lines that are already inconsistent can still be saved when their unit and links stay the same.
-- Order: SYNERP first, then each company database. No table or data change. Safe to re-run.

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
    WHERE c.ItemId = @ItemId AND c.IsActive = 1 AND s.IsActive = 1 AND s.Status <> 'Cancelled' AND c.UomId IS NOT NULL;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_Item_UsedLock ON proj.TBL_ITEM AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);

    -- 1 base unit: every line already using the item must be in the new unit
    SELECT TOP 1 @Msg = CONCAT(N'Item ', n.ItemCode, N': the base unit cannot be changed. ', x.Doc, N' already uses ', m.UomCode,
                               N'. Add a unit conversion instead.')
    FROM inserted n
    JOIN deleted o ON o.ItemId = n.ItemId AND o.BaseUomId IS NOT NULL AND ISNULL(n.BaseUomId, 0) <> o.BaseUomId
    CROSS APPLY proj.fn_ItemUnitUse(n.ItemId) x
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = x.UomId
    WHERE x.UomId <> ISNULL(n.BaseUomId, 0);
    IF @Msg IS NOT NULL THROW 50961, @Msg, 1;

    -- stock that no line explains, or stock that was converted from another unit
    SELECT TOP 1 @Msg = CONCAT(N'Item ', n.ItemCode, N': the base unit cannot be changed because it has stock history in the present unit.')
    FROM inserted n
    JOIN deleted o ON o.ItemId = n.ItemId AND o.BaseUomId IS NOT NULL AND ISNULL(n.BaseUomId, 0) <> o.BaseUomId
    WHERE EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER s WHERE s.ItemId = n.ItemId)
      AND (NOT EXISTS (SELECT 1 FROM proj.fn_ItemUnitUse(n.ItemId))
           OR EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = n.ItemId));
    IF @Msg IS NOT NULL THROW 50962, @Msg, 1;

    -- 2 goods -> service only without stock (service -> goods is a correction and is allowed)
    SELECT TOP 1 @Msg = CONCAT(N'Item ', n.ItemCode, N': it has stock, so its type cannot change to a service type.')
    FROM inserted n
    JOIN deleted o ON o.ItemId = n.ItemId AND ISNULL(n.ItemTypeId, 0) <> ISNULL(o.ItemTypeId, 0)
    JOIN proj.TBL_ITEM_TYPE tn ON tn.ItemTypeId = n.ItemTypeId AND ISNULL(tn.IsStockable, 0) = 0
    JOIN proj.TBL_ITEM_TYPE t0 ON t0.ItemTypeId = o.ItemTypeId AND ISNULL(t0.IsStockable, 0) = 1
    JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = n.ItemId AND b.QtyOnHand > 0;
    IF @Msg IS NOT NULL THROW 50963, @Msg, 1;

    -- stockable cannot be switched off while there is stock
    SELECT TOP 1 @Msg = CONCAT(N'Item ', n.ItemCode, N': it has stock, so it cannot be set to not stockable.')
    FROM inserted n
    JOIN deleted o ON o.ItemId = n.ItemId AND o.IsStockable = 1 AND ISNULL(n.IsStockable, 0) = 0
    JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = n.ItemId AND b.QtyOnHand > 0;
    IF @Msg IS NOT NULL THROW 50964, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_BomDetail_UnitLock ON proj.TBL_BOM_DETAILS AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': the BOM unit cannot be changed. ', p.PrNumber, N' already requests this line in ', m.UomCode, N'.')
    FROM inserted n
    JOIN deleted o ON o.BomId = n.BomId AND o.ItemId = n.ItemId AND ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0)
    JOIN proj.TBL_PURCHASE_REQUEST_LINE l ON l.BomDetailId = n.BomId AND l.ItemId = n.ItemId AND l.IsActive = 1
                                         AND ISNULL(l.LineStatus, '') <> 'Cancelled' AND l.UomId <> n.UomId
    JOIN proj.TBL_PURCHASE_REQUEST p ON p.PrId = l.PrId AND p.IsActive = 1 AND p.Status NOT IN ('Cancelled', 'Rejected')
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = l.UomId
    WHERE n.IsActive = 1;
    IF @Msg IS NOT NULL THROW 50965, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_PrLine_UnitLock ON proj.TBL_PURCHASE_REQUEST_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    DECLARE @c TABLE (PrLineId INT, ItemId INT, UomId INT, BomDetailId INT);
    INSERT INTO @c
    SELECT n.PrLineId, n.ItemId, n.UomId, n.BomDetailId
    FROM inserted n LEFT JOIN deleted o ON o.PrLineId = n.PrLineId
    WHERE n.IsActive = 1 AND (o.PrLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0)
          OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.BomDetailId, 0) <> ISNULL(n.BomDetailId, 0));
    IF NOT EXISTS (SELECT 1 FROM @c) RETURN;

    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': use the unit of the BOM line (', m.UomCode, N'). To correct it, change the unit on the BOM first.')
    FROM @c c
    JOIN proj.TBL_BOM_DETAILS d ON d.BomId = c.BomDetailId AND d.ItemId = c.ItemId AND d.UomId <> c.UomId
    JOIN proj.TBL_ITEM i ON i.ItemId = c.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = d.UomId;
    IF @Msg IS NOT NULL THROW 50966, @Msg, 1;

    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': the unit cannot differ from ', p.PoNumber, N', which already orders this line in ', m.UomCode, N'.')
    FROM @c c
    JOIN proj.TBL_PURCHASE_ORDER_LINE l ON l.PrLineId = c.PrLineId AND l.ItemId = c.ItemId AND l.IsActive = 1
                                       AND ISNULL(l.LineStatus, '') <> 'Cancelled' AND l.UomId <> c.UomId
    JOIN proj.TBL_PURCHASE_ORDER p ON p.PoId = l.PoId AND p.IsActive = 1 AND p.Status NOT IN ('Cancelled', 'Rejected')
    JOIN proj.TBL_ITEM i ON i.ItemId = c.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = l.UomId;
    IF @Msg IS NOT NULL THROW 50966, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_PoLine_UnitLock ON proj.TBL_PURCHASE_ORDER_LINE AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    DECLARE @c TABLE (PoLineId INT, ItemId INT, UomId INT, PrLineId INT);
    INSERT INTO @c
    SELECT n.PoLineId, n.ItemId, n.UomId, n.PrLineId
    FROM inserted n LEFT JOIN deleted o ON o.PoLineId = n.PoLineId
    WHERE n.IsActive = 1 AND (o.PoLineId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0)
          OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.PrLineId, 0) <> ISNULL(n.PrLineId, 0));
    IF NOT EXISTS (SELECT 1 FROM @c) RETURN;

    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': use the unit of the PR line (', m.UomCode, N').')
    FROM @c c
    JOIN proj.TBL_PURCHASE_REQUEST_LINE r ON r.PrLineId = c.PrLineId AND r.ItemId = c.ItemId AND r.UomId <> c.UomId
    JOIN proj.TBL_ITEM i ON i.ItemId = c.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = r.UomId;
    IF @Msg IS NOT NULL THROW 50967, @Msg, 1;

    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': the unit cannot differ from ', h.GrnNumber, N', which already received this line in ', m.UomCode, N'.')
    FROM @c c
    JOIN proj.TBL_GRN_DETAIL d ON d.PoLineId = c.PoLineId AND d.ItemId = c.ItemId AND d.IsActive = 1 AND d.UomId <> c.UomId
    JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId AND h.IsActive = 1 AND h.Status <> 'Cancelled'
    JOIN proj.TBL_ITEM i ON i.ItemId = c.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = d.UomId;
    IF @Msg IS NOT NULL THROW 50967, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_GrnDetail_UnitLock ON proj.TBL_GRN_DETAIL AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': use the unit of the PO line (', m.UomCode, N').')
    FROM inserted n
    LEFT JOIN deleted o ON o.GrnDetailId = n.GrnDetailId
    JOIN proj.TBL_PURCHASE_ORDER_LINE l ON l.PoLineId = n.PoLineId AND l.ItemId = n.ItemId AND l.UomId <> n.UomId
    JOIN proj.TBL_ITEM i ON i.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_UOM m ON m.UomId = l.UomId
    WHERE n.IsActive = 1 AND (o.GrnDetailId IS NULL OR ISNULL(o.UomId, 0) <> ISNULL(n.UomId, 0)
          OR ISNULL(o.ItemId, 0) <> ISNULL(n.ItemId, 0) OR ISNULL(o.PoLineId, 0) <> ISNULL(n.PoLineId, 0));
    IF @Msg IS NOT NULL THROW 50968, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ItemUomConversion_UsedLock ON proj.TBL_ITEM_UOM_CONVERSION AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    ;WITH changed AS (
        SELECT o.ItemId, o.FromUomId
        FROM deleted o LEFT JOIN inserted n ON n.ConversionId = o.ConversionId
        WHERE n.ConversionId IS NULL OR n.ItemId <> o.ItemId OR n.FromUomId <> o.FromUomId OR n.ToUomId <> o.ToUomId
           OR n.ConversionFactor <> o.ConversionFactor OR (ISNULL(o.IsActive, 1) = 1 AND ISNULL(n.IsActive, 1) = 0)),
    posted AS (
        SELECT d.ItemId, d.UomId, h.GrnNumber AS Doc FROM proj.TBL_GRN_DETAIL d JOIN proj.TBL_GRN_HEADER h ON h.GrnId = d.GrnId
        WHERE d.IsActive = 1 AND h.IsActive = 1 AND h.Status IN ('Received', 'Invoiced')
        UNION ALL
        SELECT l.ItemId, l.UomId, h.IssueNo FROM proj.TBL_STOCK_ISSUE_LINE l JOIN proj.TBL_STOCK_ISSUE h ON h.IssueId = l.IssueId
        WHERE l.IsActive = 1 AND h.IsActive = 1 AND h.Status = 'Confirmed'
        UNION ALL
        SELECT l.ItemId, l.UomId, h.AdjustmentNo FROM proj.TBL_STOCK_ADJUSTMENT_LINE l JOIN proj.TBL_STOCK_ADJUSTMENT h ON h.AdjustmentId = l.AdjustmentId
        WHERE l.IsActive = 1 AND h.IsActive = 1 AND h.Status = 'Posted'
        UNION ALL
        SELECT l.ItemId, l.UomId, h.RtvNumber FROM proj.TBL_RETURN_TO_VENDOR_LINE l JOIN proj.TBL_RETURN_TO_VENDOR h ON h.RtvId = l.RtvId
        WHERE l.IsActive = 1 AND h.IsActive = 1 AND h.Status = 'Posted')
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': this unit conversion cannot be changed or removed. ', p.Doc, N' was posted with it.')
    FROM changed c
    JOIN posted p ON p.ItemId = c.ItemId AND p.UomId = c.FromUomId
    JOIN proj.TBL_ITEM i ON i.ItemId = c.ItemId;
    IF @Msg IS NOT NULL THROW 50969, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_DeleteItem @ItemId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM WHERE ItemId = @ItemId) BEGIN SELECT 'NotExists'; RETURN; END

    -- 2026-12-01d: an item that appears anywhere, even on a cancelled document, is never deleted
    IF EXISTS (SELECT 1 FROM proj.TBL_BOM_DETAILS            WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_REQUEST_LINE  WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER_LINE    WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_GRN_DETAIL             WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_LEDGER           WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_BALANCE          WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE_LINE       WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE_RETURN_LINE  WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_RECEIPT_LINE     WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_ADJUSTMENT_LINE  WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_STOCK_TRANSFER_LINE    WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_RETURN_TO_VENDOR_LINE  WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_SRV_LINE               WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_JOB_BUDGET_ITEM        WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_MATERIAL_OUT_LINE      WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_SUBCONTRACT_COMPONENT  WHERE ItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_SUBCONTRACT_ORDER      WHERE OutputItemId = @ItemId)
    OR EXISTS (SELECT 1 FROM proj.TBL_SUPPLIER_INVOICE_LINE  WHERE ItemId = @ItemId)
        THROW 50970, 'This item is used on documents and cannot be deleted. Make it inactive instead.', 1;

    BEGIN TRANSACTION;
    DELETE FROM proj.TBL_ITEM_SPECIFICATION WHERE ItemId = @ItemId;
    DELETE FROM proj.TBL_ITEM_UOM_CONVERSION WHERE ItemId = @ItemId;
    DELETE ip FROM proj.TBL_ITEM_PRICE ip JOIN proj.TBL_ITEM_DETAIL d ON d.ItemDetailId = ip.ItemDetailId WHERE d.ItemId = @ItemId;
    DELETE isu FROM proj.TBL_ITEM_SUPPLIER isu JOIN proj.TBL_ITEM_DETAIL d ON d.ItemDetailId = isu.ItemDetailId WHERE d.ItemId = @ItemId;
    DELETE FROM proj.TBL_ITEM_DETAIL WHERE ItemId = @ItemId;
    DELETE FROM proj.TBL_ITEM WHERE ItemId = @ItemId;
    COMMIT;
    SELECT 'Deleted';
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_ImportBomDetail
    @BomHeaderId INT,
    @Section     NVARCHAR(200) = NULL,
    @ItemCode    NVARCHAR(50),
    @Qty         DECIMAL(18,4),
    @Uom         NVARCHAR(50)  = NULL,
    @UnitPrice   DECIMAL(18,4) = 0,
    @ReqDate     DATE          = NULL,
    @IsCritical  BIT           = 0,
    @Remarks     NVARCHAR(500) = NULL,
    @By          NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
        DECLARE @JobId NVARCHAR(50), @JobTypeId NVARCHAR(50), @BomStatus NVARCHAR(20);
        SELECT @JobId     = h.JobId,
               @BomStatus = h.BomStatus,
               @JobTypeId = ISNULL(j.JobTypeId, h.JobTypeId)
        FROM   proj.TBL_BOM_HEADER h
        LEFT JOIN proj.TBL_JOB j ON j.JobId = h.JobId
        WHERE  h.BomHeaderId = @BomHeaderId AND h.IsActive = 1;

        IF @JobId IS NULL
        BEGIN SELECT 0 AS Success, 'BOM not found.' AS Message; RETURN; END

        IF @BomStatus = 'Approved'
        BEGIN SELECT 0 AS Success, 'Cannot import into an Approved BOM. Revise it first.' AS Message; RETURN; END

        EXEC proj.sp_AssertJobOpen @JobId;

        DECLARE @ItemId INT, @BaseUom INT;
        SELECT TOP 1 @ItemId = ItemId, @BaseUom = BaseUomId
        FROM   proj.TBL_ITEM
        WHERE  ItemCode = @ItemCode AND ISNULL(IsActive, 1) = 1;

        IF @ItemId IS NULL
        BEGIN SELECT 0 AS Success, CONCAT('Item not found or inactive: ', @ItemCode) AS Message; RETURN; END

        IF ISNULL(@Qty, 0) <= 0
        BEGIN SELECT 0 AS Success, 'Qty must be greater than zero.' AS Message; RETURN; END

        IF NULLIF(LTRIM(RTRIM(ISNULL(@Section, ''))), '') IS NULL
        BEGIN SELECT 0 AS Success, 'Section is required.' AS Message; RETURN; END

        DECLARE @SectionId INT;
        SELECT TOP 1 @SectionId = BomSectionId
        FROM   proj.TBL_BOM_SECTION
        WHERE  JobTypeId = @JobTypeId
          AND  ISNULL(IsActive, 1) = 1
          AND  (SectionCode = @Section OR SectionName = @Section);

        IF @SectionId IS NULL
        BEGIN
            SELECT 0 AS Success,
                   CONCAT('Unknown Section "', @Section, '" for job type ', @JobTypeId, '.') AS Message;
            RETURN;
        END

        DECLARE @UomId INT;
        IF NULLIF(LTRIM(RTRIM(ISNULL(@Uom, ''))), '') IS NULL
            SET @UomId = @BaseUom;
        ELSE
            SELECT TOP 1 @UomId = UomId
            FROM   proj.TBL_ITEM_UOM
            WHERE  ISNULL(IsActive, 1) = 1 AND (UomCode = @Uom OR UomName = @Uom);

        IF @UomId IS NULL
        BEGIN SELECT 0 AS Success, CONCAT('Unknown UOM "', ISNULL(@Uom, '(blank)'), '".') AS Message; RETURN; END

        DECLARE @JobCurrencyId INT = (SELECT JobCurrencyId FROM proj.TBL_JOB WHERE JobId = @JobId);

        DECLARE @ExistingId INT;
        SELECT TOP 1 @ExistingId = BomId
        FROM   proj.TBL_BOM_DETAILS
        WHERE  BomHeaderId  = @BomHeaderId
          AND  BomSectionId = @SectionId
          AND  ItemId       = @ItemId
          AND  IsActive     = 1;

        -- 2026-12-01d: never add a quantity in another unit onto an existing line
        IF @ExistingId IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_BOM_DETAILS WHERE BomId = @ExistingId AND UomId <> @UomId)
        BEGIN
            SELECT 0 AS Success, CONCAT('Item ', @ItemCode, ' is already on this BOM section in another unit. Use that unit or edit the line.') AS Message;
            RETURN;
        END

        IF @ExistingId IS NOT NULL
        BEGIN
            DECLARE @NewQty DECIMAL(18,4) =
                (SELECT BomRequestedQty + @Qty FROM proj.TBL_BOM_DETAILS WHERE BomId = @ExistingId);

            UPDATE proj.TBL_BOM_DETAILS
            SET    BomRequestedQty = @NewQty,
                   BomPrice        = CASE WHEN ISNULL(@UnitPrice, 0) > 0 THEN @UnitPrice ELSE BomPrice END,
                   UomId           = @UomId,
                   ItemReqDate     = ISNULL(@ReqDate, ItemReqDate),
                   IsCritical      = CASE WHEN @IsCritical = 1 THEN 1 ELSE IsCritical END,
                   Remarks         = ISNULL(NULLIF(@Remarks, ''), Remarks),
                   -- Raising the requested qty can demote a line that a PR/PO
                   -- already fully covered (PRRaised -> PRPartial). Same CASE
                   -- sp_SetBomDetail uses; TR_BOM_RecalcStatus does NOT cover
                   -- this because it only fires on PR/PO/received qty changes.
                   BomStatus       = CASE
                       WHEN ISNULL(BomReceivedQty,0) >= @NewQty THEN 'FullyReceived'
                       WHEN ISNULL(BomReceivedQty,0)  > 0       THEN 'PartialReceived'
                       WHEN ISNULL(PoCreatedQty,0)   >= @NewQty THEN 'PORaised'
                       WHEN ISNULL(PoCreatedQty,0)    > 0       THEN 'POPartial'
                       WHEN ISNULL(PrCreatedQty,0)   >= @NewQty THEN 'PRRaised'
                       WHEN ISNULL(PrCreatedQty,0)    > 0       THEN 'PRPartial'
                       ELSE 'Pending' END,
                   ModifiedBy      = @By,
                   ModifiedDate    = GETDATE()
            WHERE  BomId = @ExistingId;

            SELECT 1 AS Success,
                   CONCAT('Merged into existing line (qty now ', CAST(@NewQty AS NVARCHAR(30)), ')') AS Message;
            RETURN;
        END

        DECLARE @SortOrder INT =
            (SELECT ISNULL(MAX(SortOrder), 0) + 10
             FROM   proj.TBL_BOM_DETAILS
             WHERE  BomHeaderId = @BomHeaderId AND BomSectionId = @SectionId);

        INSERT INTO proj.TBL_BOM_DETAILS
            (BomHeaderId, JobId, BomSectionId, ItemId, SortOrder,
             BomRequestedQty, BomReceivedQty, PrCreatedQty, PoCreatedQty,
             UomId, BomPrice, CurrencyId, ExchangeRate,
             ItemReqDate, BomStatus, IsCritical, IsSubstituteAllowed, Remarks,
             IsActive, CreatedBy, CreatedDate)
        VALUES
            (@BomHeaderId, @JobId, @SectionId, @ItemId, @SortOrder,
             @Qty, 0, 0, 0,
             @UomId, ISNULL(@UnitPrice, 0), @JobCurrencyId, 1,
             @ReqDate, 'Pending', ISNULL(@IsCritical, 0), 0, NULLIF(@Remarks, ''),
             1, ISNULL(@By, 'SYSTEM'), GETDATE());

        SELECT 1 AS Success, 'Imported' AS Message;
    END TRY
    BEGIN CATCH
        SELECT 0 AS Success, ERROR_MESSAGE() AS Message;
    END CATCH
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 16)
    PRINT 'Patch 0016 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.fn_ItemUnitUse') IS NOT NULL AND OBJECT_ID(N'proj.TR_Item_UsedLock') IS NOT NULL AND OBJECT_ID(N'proj.TR_BomDetail_UnitLock') IS NOT NULL AND OBJECT_ID(N'proj.TR_PrLine_UnitLock') IS NOT NULL AND OBJECT_ID(N'proj.TR_PoLine_UnitLock') IS NOT NULL AND OBJECT_ID(N'proj.TR_GrnDetail_UnitLock') IS NOT NULL AND OBJECT_ID(N'proj.TR_ItemUomConversion_UsedLock') IS NOT NULL)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (16, N'0016_lock_item_unit_after_use.sql', N'Item and unit data cannot be changed once in use.');
    PRINT 'Patch 0016 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0016 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
