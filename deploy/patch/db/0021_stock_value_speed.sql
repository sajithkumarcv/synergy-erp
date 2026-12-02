/* 0021_stock_value_speed.sql
   Stock value from FIFO batches calculated once instead of once per item; same figures.
   Companies: India, UAE. Needs 0006 and 0007.  Source: 2026-12-01h_stock_value_speed.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0021 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 21)
BEGIN
    PRINT 'Patch 0021 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF OBJECT_ID(N'proj.VW_STOCK_BATCH') IS NULL
BEGIN
    RAISERROR('Run patches 0006 and 0007 first. Patch 0021 stopped.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- 2026-12-01h  Stock value from the FIFO batches: same figures, calculated once instead of once per item.
--
-- Fault: VW_STOCK_FIFO_ITEM, sp_GetJobStockItems and sp_GetTransferableJobStock (2026-11-15d/e) worked out all
--        receipt batches again for every item. On company data (about 1,250 items) the dashboard stock value
--        took about 200 seconds and the largest job stock list 28 seconds; the API stops waiting after 30.
-- Fix:   1 the view joins the batches, totalled once per item
--        2 Stock Balance and the two job stock lists first put the figures in a temporary table, then join it,
--          so the database cannot go back to calculating them row by row
--        No figure changes. Result columns are unchanged.
-- Order: after 2026-11-15d and e (patches 0006, 0007). SYNERP first, then each company database.
--        No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER VIEW proj.VW_STOCK_FIFO_ITEM
AS
SELECT b.ItemId,
       b.QtyOnHand,
       ISNULL(q.LayerQty, 0)   AS LayerQty,
       ISNULL(q.LayerValue, 0) AS LayerValue,
       CAST(CASE WHEN ISNULL(b.QtyOnHand, 0) <= 0 THEN ISNULL(b.QtyOnHand, 0) * ISNULL(b.AvgUnitCost, 0)
                 ELSE ISNULL(q.LayerValue, 0)
                      + CASE WHEN b.QtyOnHand > ISNULL(q.LayerQty, 0)
                             THEN (b.QtyOnHand - ISNULL(q.LayerQty, 0)) * ISNULL(b.AvgUnitCost, 0) ELSE 0 END
            END AS DECIMAL(18,4)) AS StockValue,
       CAST(CASE WHEN ISNULL(b.QtyOnHand, 0) = 0 THEN ISNULL(b.AvgUnitCost, 0)
                 WHEN b.QtyOnHand < 0 THEN ISNULL(b.AvgUnitCost, 0)
                 ELSE (ISNULL(q.LayerValue, 0)
                       + CASE WHEN b.QtyOnHand > ISNULL(q.LayerQty, 0)
                              THEN (b.QtyOnHand - ISNULL(q.LayerQty, 0)) * ISNULL(b.AvgUnitCost, 0) ELSE 0 END) / b.QtyOnHand
            END AS DECIMAL(18,4)) AS FifoUnitCost
FROM proj.TBL_STOCK_BALANCE b
LEFT JOIN (SELECT x.ItemId, SUM(x.QtyRemaining) AS LayerQty, SUM(x.RemainingValue) AS LayerValue
           FROM proj.VW_STOCK_BATCH x
           GROUP BY x.ItemId) q ON q.ItemId = b.ItemId;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
-- Stock Balance screen / report: value from the batches
CREATE OR ALTER PROCEDURE proj.sp_GetStockBalance
    @SearchText      NVARCHAR(100) = NULL,
    @CategoryId      INT           = NULL,
    @SubCategoryId   INT           = NULL,
    @ItemTypeId      INT           = NULL,
    @StockType       NVARCHAR(10)  = NULL,
    @DateFrom        DATE          = NULL,
    @DateTo          DATE          = NULL,
    @ZeroStock       BIT           = 0,
    @ItemId          INT           = NULL,
    @BudgetCategoryId INT          = NULL
AS
BEGIN
    SET NOCOUNT ON;

    -- 2026-12-01h batch values worked out once
    SELECT v.ItemId, v.StockValue, v.FifoUnitCost
    INTO #fifo
    FROM proj.VW_STOCK_FIFO_ITEM v
    WHERE @ItemId IS NULL OR v.ItemId = @ItemId
    OPTION (RECOMPILE);
    CREATE UNIQUE CLUSTERED INDEX IX_fifo ON #fifo (ItemId);

    SELECT
        b.BalanceId,
        i.ItemId,
        i.ItemCode, i.ItemName,
        c.CategoryName,
        t.TypeName  AS ItemTypeName,
        u.UomName   AS BaseUom,
        ISNULL(b.QtyOnHand,    0) AS QtyOnHand,
        ISNULL(b.QtyJobStock,  0) AS QtyJobStock,
        ISNULL(b.QtyStoreStock,0) AS QtyStoreStock,
        ISNULL(b.QtyReserved,  0) AS QtyReserved,
        ISNULL(b.QtyAvailable, 0) AS QtyAvailable,
        -- 2026-11-15d: unit cost = stock value / quantity on hand, the value taken from the FIFO batches left
        ISNULL(f.FifoUnitCost, ISNULL(b.AvgUnitCost, 0)) AS AvgUnitCost,
        CAST(ISNULL(f.StockValue, 0) AS DECIMAL(18,4))   AS StockValue,
        ISNULL(b.AvgUnitCost,  0) AS MovingAvgCost,
        b.LastReceiptDate, b.LastIssueDate, b.UpdatedDate
    FROM proj.TBL_ITEM i
    LEFT  JOIN proj.TBL_STOCK_BALANCE  b  ON b.ItemId     = i.ItemId
    LEFT  JOIN #fifo                   f  ON f.ItemId     = i.ItemId
    LEFT  JOIN proj.TBL_ITEM_CATEGORY  c  ON c.CategoryId = i.CategoryId
    LEFT  JOIN proj.TBL_ITEM_TYPE      t  ON t.ItemTypeId = i.ItemTypeId
    LEFT  JOIN proj.TBL_ITEM_UOM       u  ON u.UomId      = i.BaseUomId
    WHERE i.IsActive = 1
      AND (@ZeroStock = 1 OR ISNULL(b.QtyOnHand, 0) > 0)
      AND (@StockType IS NULL
           OR (@StockType = 'JOB'   AND ISNULL(b.QtyJobStock,  0) > 0)
           OR (@StockType = 'STORE' AND ISNULL(b.QtyStoreStock, 0) > 0))
      AND (@ItemId IS NULL OR i.ItemId = @ItemId)
      AND (
              (@CategoryId IS NULL AND @SubCategoryId IS NULL)
           OR (@SubCategoryId IS NOT NULL AND i.CategoryId = @SubCategoryId)
           OR (@SubCategoryId IS NULL AND @CategoryId IS NOT NULL AND (
                  i.CategoryId = @CategoryId
                  OR i.CategoryId IN (SELECT CategoryId FROM proj.TBL_ITEM_CATEGORY WHERE ParentCategoryId = @CategoryId)
               ))
          )
      AND (@ItemTypeId IS NULL OR i.ItemTypeId = @ItemTypeId)
      AND (@DateFrom IS NULL OR CAST(b.LastReceiptDate AS DATE) >= @DateFrom)
      AND (@DateTo   IS NULL OR CAST(b.LastReceiptDate AS DATE) <= @DateTo)
      AND (@SearchText IS NULL OR i.ItemCode LIKE N'%'+@SearchText+N'%'
                               OR i.ItemName LIKE N'%'+@SearchText+N'%')
      AND (@BudgetCategoryId IS NULL OR EXISTS (
              SELECT 1
              FROM proj.TBL_STOCK_LEDGER sl
              JOIN proj.TBL_JOB j ON j.JobId = sl.JobId
              WHERE sl.ItemId = i.ItemId
                AND j.BudgetCategoryId = @BudgetCategoryId
          ))
    ORDER BY i.ItemCode;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_GetJobStockItems
    @JobId      NVARCHAR(50),
    @SearchText NVARCHAR(200) = NULL,
    @PageSize   INT           = 20
AS
BEGIN
    SET NOCOUNT ON;

    -- 2026-12-01h the job's batches worked out once; FirstCost = the oldest batch still left
    SELECT z.ItemId, SUM(z.QtyRemaining) AS BatchQty, SUM(z.RemainingValue) AS BatchValue,
           MAX(CASE WHEN z.Seq = 1 THEN z.UnitCost END) AS FirstCost
    INTO #batch
    FROM (SELECT x.ItemId, x.QtyRemaining, x.RemainingValue, x.UnitCost,
                 ROW_NUMBER() OVER (PARTITION BY x.ItemId ORDER BY x.ReceiptDate, x.LedgerId) AS Seq
          FROM proj.VW_STOCK_BATCH x
          WHERE x.IsJobStock = 1 AND x.JobId = @JobId AND x.QtyRemaining > 0) z
    GROUP BY z.ItemId;
    CREATE UNIQUE CLUSTERED INDEX IX_batch ON #batch (ItemId);

    SELECT
        i.ItemId,
        i.ItemCode,
        i.ItemName,
        i.BaseUomId,
        c.CategoryName,
        u.UomCode   AS BaseUom,
        ISNULL(SUM(sl.QtyIn - sl.QtyOut), 0)                AS QtyBalance,
        ISNULL(SUM(CASE WHEN sl.QtyIn > sl.QtyOut THEN sl.QtyIn - sl.QtyOut ELSE 0 END), 0) AS AvailableQty,
        -- 2026-11-15e: cost from the job's own FIFO batches (average of what is left); fallback = item average
        CASE WHEN MAX(fb.BatchQty) > 0 THEN MAX(fb.BatchValue) / MAX(fb.BatchQty) ELSE ISNULL(sb.AvgUnitCost, 0) END AS AvgUnitCost,
        -- the price a "Not Include in Costing" line is filled in with = the oldest batch still left (FIFO)
        CASE WHEN MAX(fb.BatchQty) > 0 THEN MAX(fb.FirstCost)                         ELSE ISNULL(sb.AvgUnitCost, 0) END AS LastCost,
        CASE WHEN MAX(fb.BatchQty) > 0 THEN MAX(fb.BatchValue)
             ELSE ISNULL(SUM(sl.QtyIn - sl.QtyOut), 0) * ISNULL(sb.AvgUnitCost, 0) END                                  AS StockValue,
        MAX(sl.TransDate)                                    AS LastMovementDate
    FROM proj.TBL_STOCK_LEDGER sl
    JOIN  proj.TBL_ITEM           i  ON i.ItemId  = sl.ItemId
    LEFT JOIN proj.TBL_ITEM_CATEGORY c ON c.CategoryId = i.CategoryId
    LEFT JOIN proj.TBL_ITEM_UOM   u  ON u.UomId   = i.BaseUomId
    LEFT JOIN proj.TBL_STOCK_BALANCE sb ON sb.ItemId = sl.ItemId
    LEFT JOIN #batch              fb ON fb.ItemId = i.ItemId
    WHERE sl.JobId = @JobId
      AND (@SearchText IS NULL
           OR i.ItemName LIKE '%' + @SearchText + '%'
           OR i.ItemCode LIKE '%' + @SearchText + '%')
    GROUP BY i.ItemId, i.ItemCode, i.ItemName, i.BaseUomId, c.CategoryName, u.UomCode, sb.AvgUnitCost
    ORDER BY i.ItemCode, i.ItemName;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_GetTransferableJobStock
    @JobId NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;

    -- 2026-12-01h the job's batches worked out once
    SELECT x.ItemId, SUM(x.QtyRemaining) AS BatchQty, SUM(x.RemainingValue) AS BatchValue
    INTO #batch
    FROM proj.VW_STOCK_BATCH x
    WHERE x.IsJobStock = 1 AND x.JobId = @JobId AND x.QtyRemaining > 0
    GROUP BY x.ItemId;
    CREATE UNIQUE CLUSTERED INDEX IX_batch ON #batch (ItemId);

    SELECT
        i.ItemId,
        i.ItemCode,
        i.ItemName,
        i.BaseUomId                              AS UomId,
        u.UomName,
        u.UomCode,
        ISNULL(SUM(sl.QtyIn - sl.QtyOut), 0)   AS AvailableQty,
        -- 2026-11-15e: the cost the transfer carries = value / qty of the job's own batches (fallback: item average)
        CASE WHEN MAX(fb.BatchQty) > 0 THEN MAX(fb.BatchValue) / MAX(fb.BatchQty) ELSE ISNULL(sb.AvgUnitCost, 0) END AS AvgUnitCost
    FROM proj.TBL_STOCK_LEDGER sl
    JOIN  proj.TBL_ITEM        i  ON i.ItemId  = sl.ItemId
    LEFT JOIN proj.TBL_ITEM_UOM u  ON u.UomId   = i.BaseUomId
    LEFT JOIN proj.TBL_STOCK_BALANCE sb ON sb.ItemId = sl.ItemId
    LEFT JOIN #batch           fb ON fb.ItemId = i.ItemId
    WHERE sl.JobId = @JobId
    GROUP BY i.ItemId, i.ItemCode, i.ItemName, i.BaseUomId, u.UomName, u.UomCode, sb.AvgUnitCost
    HAVING ISNULL(SUM(sl.QtyIn - sl.QtyOut), 0) > 0
    ORDER BY i.ItemCode, i.ItemName;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 21)
    PRINT 'Patch 0021 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_DEFINITION(OBJECT_ID(N'proj.VW_STOCK_FIFO_ITEM')) LIKE N'%GROUP BY x.ItemId%'
        AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_GetStockBalance')) LIKE N'%2026-12-01h%'
        AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_GetJobStockItems')) LIKE N'%2026-12-01h%'
        AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_GetTransferableJobStock')) LIKE N'%2026-12-01h%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (21, N'0021_stock_value_speed.sql', N'Stock value from FIFO batches calculated once instead of once per item; same figures.');
    PRINT 'Patch 0021 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0021 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
