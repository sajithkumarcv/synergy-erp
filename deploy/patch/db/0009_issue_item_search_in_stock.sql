/* 0009_issue_item_search_in_stock.sql
   Include in Costing item list shows only items with stock.
   Companies: India, UAE.  Source: 2026-11-15g_issue_item_search_in_stock.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0009 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 9)
BEGIN
    PRINT 'Patch 0009 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-11-15g: the item list of an "Include in Costing" Issue Note shows only items that have stock to issue.
--
-- Before: the item search listed every item matching the text; the stock check ("Available: 0") only ran after the item
-- was picked. Now sp_SearchIssueItemsInStock lists only items whose available quantity is above zero, using the same rule as
-- sp_GetStockAvailability for an Including-Costing note:
--   * the item belongs to a budget category that has an open in-house job -> that in-house job's stock balance (ledger);
--   * otherwise -> store stock minus the quantity held for other Issue Requests (plus this request's own hold when
--     @RequestId is given), never below zero.
-- Returns the same columns the item picker uses (ItemId, ItemCode, ItemName, BaseUomId) plus AvailableQty.
-- "Not Include in Costing" is unchanged: it uses the job's own items (sp_GetJobStockItems).
-- Read only. Idempotent (CREATE OR ALTER). Apply to: SYNERP, then each company DB. Run with sqlcmd -I.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOCOUNT ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_SearchIssueItemsInStock
    @SearchText NVARCHAR(200) = NULL,
    @RequestId  INT           = NULL,
    @PageSize   INT           = 20
AS
BEGIN
    SET NOCOUNT ON;
    IF @PageSize IS NULL OR @PageSize < 1 OR @PageSize > 200 SET @PageSize = 20;

    SELECT TOP (@PageSize)
           i.ItemId, i.ItemCode, i.ItemName, i.BaseUomId,
           CAST(av.Qty AS DECIMAL(18,4)) AS AvailableQty
    FROM proj.TBL_ITEM i
    LEFT JOIN proj.TBL_STOCK_BALANCE b ON b.ItemId = i.ItemId
    OUTER APPLY (
        SELECT TOP 1 j.JobId
        FROM proj.TBL_JOB j
        JOIN proj.TBL_JOBTYPE    jt ON jt.JobTypeId = j.JobTypeId AND ISNULL(jt.IsBudgetHeaderLinked, 0) = 1
        JOIN proj.TBL_JOB_STATUS js ON js.JobStatusId = j.JobStatusId AND ISNULL(js.IsClosed, 0) = 0
        WHERE i.BudgetCategoryId IS NOT NULL AND j.BudgetCategoryId = i.BudgetCategoryId
        ORDER BY j.JobCreatedDate DESC
    ) src
    CROSS APPLY (
        SELECT CASE
                 WHEN src.JobId IS NOT NULL
                   THEN (SELECT ISNULL(SUM(l.QtyIn - l.QtyOut), 0) FROM proj.TBL_STOCK_LEDGER l
                         WHERE l.ItemId = i.ItemId AND l.JobId = src.JobId)
                 ELSE (SELECT CASE WHEN x.v < 0 THEN 0 ELSE x.v END
                       FROM (SELECT ISNULL(b.QtyStoreStock, 0) - ISNULL(b.QtyReserved, 0)
                                    + ISNULL((SELECT SUM(rl.ReservedQty) FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE rl
                                              WHERE @RequestId IS NOT NULL AND rl.RequestId = @RequestId
                                                AND rl.ItemId = i.ItemId AND rl.IsActive = 1), 0) AS v) x)
               END AS Qty
    ) av
    WHERE i.IsActive = 1
      AND ISNULL(i.IsStockable, 1) = 1
      AND av.Qty > 0
      AND (@SearchText IS NULL
           OR i.ItemCode LIKE N'%' + @SearchText + N'%'
           OR i.ItemName LIKE N'%' + @SearchText + N'%')
    ORDER BY i.ItemCode, i.ItemName;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 9)
    PRINT 'Patch 0009 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.sp_SearchIssueItemsInStock') IS NOT NULL)
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (9, N'0009_issue_item_search_in_stock.sql', N'Include in Costing item list shows only items with stock.');
    PRINT 'Patch 0009 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0009 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
