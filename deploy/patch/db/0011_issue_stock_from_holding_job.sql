/* 0011_issue_stock_from_holding_job.sql
   Issue takes in-house stock from the job that holds it.
   Companies: India, UAE.  Source: 2026-12-01a_issue_stock_from_holding_job.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0011 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 11)
BEGIN
    PRINT 'Patch 0011 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-01a  Stock issue takes in-house stock from the job that holds it.
--
-- Fault: the source was the newest open in-house job with the item's budget header, whether or not it held the item.
--        In-house jobs now carry several budget headers, so stock bought under another job showed Available 0.
--        Items whose header has no in-house job were issued, but recorded against the receiving job, so the in-house
--        job and the In-house Stock report never went down.
-- Fix:   new function proj.fn_IssueSourceInHouseJob; used by availability, confirm and the issue item search.
-- Needs: the 2026-11-15c..g batch (this replaces procedures it changed). No table or data change.
-- Order: SYNERP first, then each company database. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER FUNCTION proj.fn_IssueSourceInHouseJob
    (@ItemId INT, @QtyNeeded DECIMAL(18,4))
RETURNS NVARCHAR(50)
AS
BEGIN
    -- The in-house job an issue takes an item from: a job that HOLDS the item.
    -- Order: a job that can cover the quantity; among those, the item's budget header job; then the largest holding.
    -- NULL = no in-house job holds it, or store stock outside in-house jobs is the bigger pool.
    DECLARE @CatId INT = (SELECT BudgetCategoryId FROM proj.TBL_ITEM WHERE ItemId = @ItemId);
    DECLARE @JobId NVARCHAR(50) = NULL, @JobQty DECIMAL(18,4) = 0;
    DECLARE @H TABLE (JobId NVARCHAR(50), Qty DECIMAL(18,4), CatMatch BIT);

    INSERT INTO @H (JobId, Qty, CatMatch)
    SELECT l.JobId, SUM(l.QtyIn - l.QtyOut),
           CASE WHEN j.BudgetCategoryId = @CatId THEN 1 ELSE 0 END
    FROM proj.TBL_STOCK_LEDGER l
    JOIN proj.TBL_JOB     j  ON j.JobId      = l.JobId
    JOIN proj.TBL_JOBTYPE jt ON jt.JobTypeId = j.JobTypeId AND ISNULL(jt.IsBudgetHeaderLinked,0) = 1
    WHERE l.ItemId = @ItemId
    GROUP BY l.JobId, j.BudgetCategoryId
    HAVING SUM(l.QtyIn - l.QtyOut) > 0;

    SELECT TOP 1 @JobId = JobId, @JobQty = Qty
    FROM @H
    ORDER BY CASE WHEN Qty >= @QtyNeeded THEN 0 ELSE 1 END,
             CASE WHEN Qty >= @QtyNeeded AND CatMatch = 1 THEN 0 ELSE 1 END,
             Qty DESC, JobId;

    DECLARE @Outside DECIMAL(18,4) =
          ISNULL((SELECT QtyStoreStock FROM proj.TBL_STOCK_BALANCE WHERE ItemId = @ItemId), 0)
        - ISNULL((SELECT SUM(Qty) FROM @H), 0);
    IF @Outside > @JobQty AND @JobQty < @QtyNeeded SET @JobId = NULL;

    RETURN @JobId;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
/* - 1. sp_GetStockAvailability - what may this document draw on? -
   Original body preserved; the only changes are @RequestId, the own-hold
   add-back, and Reserved/Available on the projection.                       */
CREATE OR ALTER PROCEDURE proj.sp_GetStockAvailability
    @ItemId      INT,
    @JobId       NVARCHAR(50)  = NULL,
    @CostingType NVARCHAR(20)  = 'INC_COSTING',
    @RequestId   INT           = NULL   -- NEW: issuing against this request
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @AvailableQty DECIMAL(18,4) = 0,
            @JobStock     DECIMAL(18,4) = 0,
            @StoreStock   DECIMAL(18,4) = 0,
            @Reserved     DECIMAL(18,4) = 0,
            @OwnHold      DECIMAL(18,4) = 0;

    SELECT @JobStock   = ISNULL(QtyJobStock,   0),
           @StoreStock = ISNULL(QtyStoreStock, 0),
           @Reserved   = ISNULL(QtyReserved,   0)
    FROM   proj.TBL_STOCK_BALANCE
    WHERE  ItemId = @ItemId;

    -- What THIS request already holds for this item - it is not competition,
    -- it is the whole point of having reserved.
    IF @RequestId IS NOT NULL
        SELECT @OwnHold = ISNULL(SUM(l.ReservedQty), 0)
        FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE l
        WHERE l.RequestId = @RequestId AND l.ItemId = @ItemId AND l.IsActive = 1;

    -- 2026-12-01a: the open in-house job of the item's budget header (only decides who may use in-house stock)
    DECLARE @CatJobId NVARCHAR(50) = NULL;
    SELECT TOP 1 @CatJobId = j.JobId
    FROM proj.TBL_ITEM it
    JOIN proj.TBL_JOB        j  ON j.BudgetCategoryId = it.BudgetCategoryId
    JOIN proj.TBL_JOBTYPE    jt ON jt.JobTypeId = j.JobTypeId AND ISNULL(jt.IsBudgetHeaderLinked,0) = 1
    JOIN proj.TBL_JOB_STATUS js ON js.JobStatusId = j.JobStatusId AND ISNULL(js.IsClosed,0) = 0
    WHERE it.ItemId = @ItemId AND it.BudgetCategoryId IS NOT NULL
    ORDER BY j.JobCreatedDate DESC;

    -- 2026-12-01a: the stock itself comes from the in-house job that holds it (largest holding)
    DECLARE @SourceJobId NVARCHAR(50) = proj.fn_IssueSourceInHouseJob(@ItemId, 99999999999999);

    -- 2026-11-02e own job stock before the in-house rule
    DECLARE @OwnJobStock DECIMAL(18,4) = 0;
    IF @CostingType = 'EXC_COSTING' AND @JobId IS NOT NULL
        SELECT @OwnJobStock =
            ISNULL(SUM(CASE WHEN QtyIn  > 0 AND IsJobStock = 1 AND JobId = @JobId THEN QtyIn  ELSE 0 END), 0)
          - ISNULL(SUM(CASE WHEN QtyOut > 0 AND IsJobStock = 1 /* 2026-11-15f */ AND JobId = @JobId THEN QtyOut ELSE 0 END), 0)
        FROM proj.TBL_STOCK_LEDGER WHERE ItemId = @ItemId;

    -- Exclude in Costing reaches in-house stock only as before: the budget header has an in-house job
    -- and the issuing job has none of its own
    IF @CostingType = 'EXC_COSTING' AND (@CatJobId IS NULL OR @OwnJobStock > 0) SET @SourceJobId = NULL;

    IF @SourceJobId IS NOT NULL
    BEGIN
        -- In-house stock is IsJobStock=0; filter by JobId only
        SELECT @AvailableQty = ISNULL(SUM(QtyIn - QtyOut), 0)
        FROM  proj.TBL_STOCK_LEDGER
        WHERE ItemId = @ItemId AND JobId = @SourceJobId;

        -- 2026-12-01a: never more than the store holds free of other requests' reservations
        IF @AvailableQty > @StoreStock - @Reserved + @OwnHold SET @AvailableQty = @StoreStock - @Reserved + @OwnHold;
        IF @AvailableQty < 0 SET @AvailableQty = 0;
    END
    ELSE IF @CostingType = 'EXC_COSTING' AND @JobId IS NOT NULL
    BEGIN
        SELECT @AvailableQty =
            ISNULL(SUM(CASE WHEN QtyIn  > 0 AND IsJobStock = 1 AND JobId = @JobId THEN QtyIn  ELSE 0 END), 0)
          - ISNULL(SUM(CASE WHEN QtyOut > 0                    AND IsJobStock = 1 /* 2026-11-15f */ AND JobId = @JobId THEN QtyOut ELSE 0 END), 0)
        FROM  proj.TBL_STOCK_LEDGER
        WHERE ItemId = @ItemId;
    END
    ELSE
    BEGIN
        -- Store stock, net of everyone else's holds, plus this request's own.
        SET @AvailableQty = @StoreStock - @Reserved + @OwnHold;
        IF @AvailableQty < 0 SET @AvailableQty = 0;
    END

    SELECT
        @ItemId       AS ItemId,
        @JobId        AS JobId,
        @CostingType  AS CostingType,
        ISNULL(@AvailableQty, 0) AS AvailableQty,
        @JobStock     AS JobStock,
        @StoreStock   AS StoreStock,
        @Reserved     AS ReservedQty,        -- NEW: held for other requests too
        @OwnHold      AS OwnReservedQty,     -- NEW: of which, held by @RequestId
        @SourceJobId  AS SourceInHouseJobId;
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_ConfirmStockIssue
    @IssueId    INT,
    @ModifiedBy NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRANSACTION;
    BEGIN TRY
        IF NOT EXISTS (
            SELECT 1 FROM proj.TBL_STOCK_ISSUE
            WHERE IssueId = @IssueId AND Status = 'Draft' AND IsActive = 1)
            THROW 50300, 'Issue Note not found or already confirmed.', 1;

        IF NOT EXISTS (
            SELECT 1 FROM proj.TBL_STOCK_ISSUE_LINE
            WHERE IssueId = @IssueId AND IsActive = 1)
            THROW 50301, 'Cannot confirm an Issue Note with no lines.', 1;

        DECLARE @IssueNo NVARCHAR(30), @JobId NVARCHAR(50), @CostingType NVARCHAR(20);
        SELECT @IssueNo = IssueNo, @JobId = JobId, @CostingType = CostingType
        FROM proj.TBL_STOCK_ISSUE WHERE IssueId = @IssueId;

        -- - NEW (a): the request gate -
        DECLARE @NoteRequestId INT, @RequiresRequest BIT = 0, @ReqStatus NVARCHAR(20);

        SELECT @NoteRequestId   = si.RequestId,
               @RequiresRequest = CASE WHEN it.IssueTypeCode IS NOT NULL AND CHARINDEX(N',' + it.IssueTypeCode + N',', N',' + REPLACE(ISNULL((SELECT TOP 1 SettingValue FROM proj.TBL_APP_SETTINGS WHERE SettingKey = N'Inventory.IssueRequest.RequiredFor'), N''), N' ', N'') + N',') > 0 THEN 1 ELSE 0 END
        FROM proj.TBL_STOCK_ISSUE si
        LEFT JOIN proj.TBL_ISSUE_TYPE it
               ON it.IssueTypeId = si.IssueTypeId
               OR (si.IssueTypeId IS NULL AND it.IssueTypeCode = si.CostingType)
        WHERE si.IssueId = @IssueId;

        IF @RequiresRequest = 1 AND @NoteRequestId IS NULL
            THROW 50320, 'This issue type requires an approved Issue Request. Raise one and get it approved, or pull this note from an existing request.', 1;

        IF @NoteRequestId IS NOT NULL
        BEGIN
            SELECT @ReqStatus = Status FROM proj.TBL_STOCK_ISSUE_REQUEST
            WHERE RequestId = @NoteRequestId AND IsActive = 1;

            IF @ReqStatus IS NULL
                THROW 50321, 'The linked Issue Request no longer exists.', 1;

            IF @ReqStatus NOT IN ('Approved', 'PartiallyIssued')
            BEGIN
                DECLARE @ReqMsg NVARCHAR(300) =
                    'Issue Request is ' + @ReqStatus + '. Only an approved request can be issued against.';
                THROW 50322, @ReqMsg, 1;
            END
        END

        -- - NEW (b): over-issue block, decision 2 -
        DECLARE @OverMsg NVARCHAR(500);

        SELECT TOP 1 @OverMsg =
            'Item ' + ISNULL(i.ItemCode, CAST(rl.ItemId AS NVARCHAR(20))) +
            ': requested ' + CAST(rl.RequestedQty AS NVARCHAR(30)) +
            ', already issued ' + CAST(rl.IssuedQty AS NVARCHAR(30)) +
            ', cannot issue ' + CAST(x.QtyOnNote AS NVARCHAR(30)) +
            '. Edit the request or raise a new one.'
        FROM (
            SELECT l.RequestLineId, SUM(l.Qty) AS QtyOnNote
            FROM proj.TBL_STOCK_ISSUE_LINE l
            WHERE l.IssueId = @IssueId AND l.IsActive = 1 AND l.RequestLineId IS NOT NULL
            GROUP BY l.RequestLineId
        ) x
        JOIN proj.TBL_STOCK_ISSUE_REQUEST_LINE rl ON rl.RequestLineId = x.RequestLineId
        LEFT JOIN proj.TBL_ITEM i ON i.ItemId = rl.ItemId
        WHERE x.QtyOnNote > (rl.RequestedQty - rl.IssuedQty);

        IF @OverMsg IS NOT NULL
            THROW 50323, @OverMsg, 1;

        DECLARE @ItemId INT, @Qty DECIMAL(18,4), @UnitCost DECIMAL(18,4), @UomId INT,
                @BaseUomId INT, @ConvFactor DECIMAL(18,6),
                @StockQty DECIMAL(18,4), @StockUnitCost DECIMAL(18,4),
                @ConvErrMsg NVARCHAR(400),
                @SourceJobId NVARCHAR(50), @SrcBal DECIMAL(18,4), @ShortMsg NVARCHAR(400);

        DECLARE cur CURSOR FOR
            SELECT ItemId, Qty, UnitCost, UomId
            FROM proj.TBL_STOCK_ISSUE_LINE
            WHERE IssueId = @IssueId AND IsActive = 1;

        OPEN cur;
        FETCH NEXT FROM cur INTO @ItemId, @Qty, @UnitCost, @UomId;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SELECT @BaseUomId = BaseUomId FROM proj.TBL_ITEM WHERE ItemId = @ItemId;
            SET @ConvFactor = NULL;
            IF @UomId IS NOT NULL AND @BaseUomId IS NOT NULL AND @UomId <> @BaseUomId
            BEGIN
                SELECT @ConvFactor = ConversionFactor
                FROM proj.TBL_ITEM_UOM_CONVERSION
                WHERE ItemId=@ItemId AND FromUomId=@UomId AND ToUomId=@BaseUomId AND IsActive=1;
                IF @ConvFactor IS NULL OR @ConvFactor = 0
                BEGIN
                    SET @ConvErrMsg = 'No UOM conversion defined for item ' +
                        ISNULL((SELECT ItemCode FROM proj.TBL_ITEM WHERE ItemId=@ItemId), CAST(@ItemId AS NVARCHAR(20))) +
                        ' (' + ISNULL((SELECT UomCode FROM proj.TBL_ITEM_UOM WHERE UomId=@UomId), '?') +
                        ' to ' + ISNULL((SELECT UomCode FROM proj.TBL_ITEM_UOM WHERE UomId=@BaseUomId), '?') +
                        '). Configure it in Item master > UOM Conversions.';
                    RAISERROR(@ConvErrMsg, 16, 1);
                END
                SET @StockQty      = @Qty * @ConvFactor;
                SET @StockUnitCost = @UnitCost / @ConvFactor;
            END
            ELSE
            BEGIN
                SET @StockQty      = @Qty;
                SET @StockUnitCost = @UnitCost;
            END

            -- 2026-12-01a: the open in-house job of the item's budget header (only decides who may use in-house stock)
            DECLARE @CatJobId NVARCHAR(50);
            SET @CatJobId = NULL;
            SELECT TOP 1 @CatJobId = j.JobId
            FROM proj.TBL_ITEM it
            JOIN proj.TBL_JOB        j  ON j.BudgetCategoryId = it.BudgetCategoryId
            JOIN proj.TBL_JOBTYPE    jt ON jt.JobTypeId = j.JobTypeId AND ISNULL(jt.IsBudgetHeaderLinked,0) = 1
            JOIN proj.TBL_JOB_STATUS js ON js.JobStatusId = j.JobStatusId AND ISNULL(js.IsClosed,0) = 0
            WHERE it.ItemId = @ItemId AND it.BudgetCategoryId IS NOT NULL
            ORDER BY j.JobCreatedDate DESC;

            -- 2026-12-01a: take the stock from the in-house job that holds it.
            -- One source job per item on a note, because a return goes back to one job.
            SET @SourceJobId = NULL;
            SELECT TOP 1 @SourceJobId = l.JobId
            FROM proj.TBL_STOCK_LEDGER l
            JOIN proj.TBL_JOB     j  ON j.JobId      = l.JobId
            JOIN proj.TBL_JOBTYPE jt ON jt.JobTypeId = j.JobTypeId AND ISNULL(jt.IsBudgetHeaderLinked,0) = 1
            WHERE l.TransType = 'ISSUE' AND l.RefId = @IssueId AND l.ItemId = @ItemId
              AND l.IsJobStock = 0 AND l.QtyOut > 0;

            IF @SourceJobId IS NULL
            BEGIN
                DECLARE @NoteQty DECIMAL(18,4);
                SELECT @NoteQty = SUM(l.Qty * CASE WHEN l.UomId IS NULL OR l.UomId = @BaseUomId THEN 1
                                                   ELSE ISNULL(c.ConversionFactor, 1) END)
                FROM proj.TBL_STOCK_ISSUE_LINE l
                LEFT JOIN proj.TBL_ITEM_UOM_CONVERSION c
                       ON c.ItemId = l.ItemId AND c.FromUomId = l.UomId AND c.ToUomId = @BaseUomId AND c.IsActive = 1
                WHERE l.IssueId = @IssueId AND l.ItemId = @ItemId AND l.IsActive = 1;

                SET @SourceJobId = proj.fn_IssueSourceInHouseJob(@ItemId, @NoteQty);
            END

            -- 2026-11-02e own job stock before the in-house rule
            DECLARE @OwnJobStk DECIMAL(18,4);
            SET @OwnJobStk = 0;
            IF @CostingType = 'EXC_COSTING' AND @JobId IS NOT NULL
                SELECT @OwnJobStk =
                    ISNULL(SUM(CASE WHEN QtyIn  > 0 AND IsJobStock = 1 AND JobId = @JobId THEN QtyIn  ELSE 0 END), 0)
                  - ISNULL(SUM(CASE WHEN QtyOut > 0 AND IsJobStock = 1 /* 2026-11-15f */ AND JobId = @JobId THEN QtyOut ELSE 0 END), 0)
                FROM proj.TBL_STOCK_LEDGER WHERE ItemId = @ItemId;

            IF @CostingType = 'EXC_COSTING' AND (@CatJobId IS NULL OR @OwnJobStk > 0) SET @SourceJobId = NULL;

            IF @SourceJobId IS NOT NULL
            BEGIN
                -- In-house GRN receipts are stored with IsJobStock=0 (store stock).
                -- Balance check uses JobId only (no IsJobStock filter) to handle
                -- both new receipts and any legacy IsJobStock=1 entries.
                SELECT @SrcBal = ISNULL(SUM(QtyIn - QtyOut), 0)
                FROM proj.TBL_STOCK_LEDGER
                WHERE ItemId = @ItemId AND JobId = @SourceJobId;

                -- 2026-12-01a: never more than the store holds
                SELECT @SrcBal = CASE WHEN ISNULL(QtyStoreStock,0) < @SrcBal THEN ISNULL(QtyStoreStock,0) ELSE @SrcBal END
                FROM proj.TBL_STOCK_BALANCE WHERE ItemId = @ItemId;

                IF @SrcBal < @StockQty
                BEGIN
                    SET @ShortMsg = 'Insufficient in-house stock for item ' +
                        ISNULL((SELECT ItemCode FROM proj.TBL_ITEM WHERE ItemId=@ItemId), CAST(@ItemId AS NVARCHAR(20))) +
                        ' in job ' + @SourceJobId + ' (have ' + CAST(@SrcBal AS NVARCHAR(30)) +
                        ', need ' + CAST(@StockQty AS NVARCHAR(30)) + '). Issue the rest on a separate note.';
                    THROW 50304, @ShortMsg, 1;
                END

                -- Only QtyOnHand decreases; QtyStoreStock (computed = QtyOnHand - QtyJobStock)
                -- auto-decreases. QtyJobStock is NOT touched for in-house stock.
                UPDATE proj.TBL_STOCK_BALANCE
                SET QtyOnHand     = QtyOnHand - @StockQty,
                    LastIssueDate = GETDATE(),
                    UpdatedDate   = GETDATE()
                WHERE ItemId = @ItemId;

                INSERT INTO proj.TBL_STOCK_LEDGER
                    (ItemId, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, IsJobStock, JobId, CreatedBy)
                VALUES
                    (@ItemId, 'ISSUE', @IssueId, @IssueNo, 0, @StockQty, @StockUnitCost,
                     0, @SourceJobId, @ModifiedBy);
            END
            ELSE IF @CostingType = 'EXC_COSTING'
            BEGIN
                -- 2026-11-14b a job can only issue its own job stock
                DECLARE @OwnJobQty DECIMAL(18,4);
                SET @OwnJobQty = 0;
                SELECT @OwnJobQty = ISNULL(SUM(QtyIn - QtyOut), 0)
                FROM   proj.TBL_STOCK_LEDGER
                WHERE  ItemId = @ItemId AND IsJobStock = 1 AND JobId = @JobId;

                IF @OwnJobQty < @StockQty
                BEGIN
                    SET @ShortMsg = 'Insufficient job stock for item ' +
                        ISNULL((SELECT ItemCode FROM proj.TBL_ITEM WHERE ItemId=@ItemId), CAST(@ItemId AS NVARCHAR(20))) +
                        ' in job ' + ISNULL(@JobId, '(none)') + ' (have ' + CAST(@OwnJobQty AS NVARCHAR(30)) +
                        ', need ' + CAST(@StockQty AS NVARCHAR(30)) + ').';
                    THROW 50305, @ShortMsg, 1;
                END

                UPDATE proj.TBL_STOCK_BALANCE
                SET QtyJobStock   = QtyJobStock - @StockQty,
                    QtyOnHand     = CASE WHEN QtyOnHand - @StockQty < 0 THEN 0 ELSE QtyOnHand - @StockQty END,
                    LastIssueDate = GETDATE(), UpdatedDate = GETDATE()
                WHERE ItemId = @ItemId AND ISNULL(QtyJobStock,0) >= @StockQty;

                IF @@ROWCOUNT = 0
                    THROW 50302, 'Insufficient job stock for one or more items.', 1;

                INSERT INTO proj.TBL_STOCK_LEDGER
                    (ItemId, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, IsJobStock, JobId, CreatedBy)
                VALUES
                    (@ItemId, 'ISSUE', @IssueId, @IssueNo, 0, @StockQty, @StockUnitCost, 1, @JobId, @ModifiedBy);
            END
            ELSE
            BEGIN
                UPDATE proj.TBL_STOCK_BALANCE
                SET QtyOnHand     = QtyOnHand - @StockQty,
                    LastIssueDate = GETDATE(), UpdatedDate = GETDATE()
                WHERE ItemId = @ItemId AND ISNULL(QtyOnHand,0) >= @StockQty;

                IF @@ROWCOUNT = 0
                    THROW 50303, 'Insufficient stock for one or more items.', 1;

                INSERT INTO proj.TBL_STOCK_LEDGER
                    (ItemId, TransType, RefId, RefNo, QtyIn, QtyOut, UnitCost, IsJobStock, JobId, CreatedBy)
                VALUES
                    (@ItemId, 'ISSUE', @IssueId, @IssueNo, 0, @StockQty, @StockUnitCost, 0, @JobId, @ModifiedBy);
            END

            FETCH NEXT FROM cur INTO @ItemId, @Qty, @UnitCost, @UomId;
        END
        CLOSE cur; DEALLOCATE cur;

        -- - NEW (c): write the issued quantity back onto the request -
        -- Held in the request line's own unit, which is why sp_SetStockIssueLine
        -- refuses a line whose UOM differs from the request line's.
        IF @NoteRequestId IS NOT NULL
        BEGIN
            /* - NEW (d): give the hold back -
               Done BEFORE IssuedQty moves, so the amounts read cleanly. Keyed
               on RequestLineId, never on which stock branch ran: an
               EXC_COSTING note takes job stock while its request holds store
               stock, and a release keyed on the movement would never fire. */
            DECLARE @rel TABLE (RequestLineId INT, ItemId INT, Qty DECIMAL(18,4));

            INSERT INTO @rel (RequestLineId, ItemId, Qty)
            SELECT rl.RequestLineId, rl.ItemId,
                   -- the hold can be smaller than the issue when only part of
                   -- the request could be reserved
                   CASE WHEN x.QtyOnNote < rl.ReservedQty THEN x.QtyOnNote ELSE rl.ReservedQty END
            FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE rl
            JOIN (
                SELECT l.RequestLineId, SUM(l.Qty) AS QtyOnNote
                FROM proj.TBL_STOCK_ISSUE_LINE l
                WHERE l.IssueId = @IssueId AND l.IsActive = 1 AND l.RequestLineId IS NOT NULL
                GROUP BY l.RequestLineId
            ) x ON x.RequestLineId = rl.RequestLineId
            WHERE rl.ReservedQty > 0;

            IF EXISTS (SELECT 1 FROM @rel WHERE Qty > 0)
            BEGIN
                UPDATE b
                SET b.QtyReserved = CASE WHEN b.QtyReserved - y.Qty < 0 THEN 0 ELSE b.QtyReserved - y.Qty END,
                    b.UpdatedDate = GETDATE()
                FROM proj.TBL_STOCK_BALANCE b
                JOIN (SELECT ItemId, SUM(Qty) AS Qty FROM @rel GROUP BY ItemId) y ON y.ItemId = b.ItemId;

                UPDATE rl
                SET rl.ReservedQty = CASE WHEN rl.ReservedQty - r.Qty < 0 THEN 0 ELSE rl.ReservedQty - r.Qty END
                FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE rl
                JOIN @rel r ON r.RequestLineId = rl.RequestLineId;
            END

            UPDATE rl
            SET rl.IssuedQty    = rl.IssuedQty + x.QtyOnNote,
                rl.ModifiedBy   = @ModifiedBy,
                rl.ModifiedDate = SYSDATETIME()
            FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE rl
            JOIN (
                SELECT l.RequestLineId, SUM(l.Qty) AS QtyOnNote
                FROM proj.TBL_STOCK_ISSUE_LINE l
                WHERE l.IssueId = @IssueId AND l.IsActive = 1 AND l.RequestLineId IS NOT NULL
                GROUP BY l.RequestLineId
            ) x ON x.RequestLineId = rl.RequestLineId;

            -- Line status, derived from BOTH quantities. Recomputed here rather
            -- than by a trigger watching only the fulfilled side - that is the
            -- blind spot TR_BOM_RecalcStatus has on the BOM line.
            UPDATE rl
            SET rl.LineStatus = CASE
                    WHEN rl.IssuedQty >= rl.RequestedQty THEN 'FullyIssued'
                    WHEN rl.IssuedQty >  0               THEN 'PartiallyIssued'
                    ELSE 'Pending' END
            FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE rl
            WHERE rl.RequestId = @NoteRequestId AND rl.IsActive = 1;

            -- Header follows its lines. Guarded to Approved/PartiallyIssued so a
            -- Closed or Cancelled request is never silently reopened.
            UPDATE r
            SET r.Status = CASE
                    WHEN NOT EXISTS (SELECT 1 FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE l
                                     WHERE l.RequestId = r.RequestId AND l.IsActive = 1
                                       AND l.IssuedQty < l.RequestedQty)          THEN 'FullyIssued'
                    WHEN EXISTS     (SELECT 1 FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE l
                                     WHERE l.RequestId = r.RequestId AND l.IsActive = 1
                                       AND l.IssuedQty > 0)                       THEN 'PartiallyIssued'
                    ELSE r.Status END,
                -- NEW (d): the inactivity clock restarts on every partial issue.
                -- A fixed window from approval would expire exactly the healthy
                -- requests that are part-issued and waiting on a purchase order.
                r.ReservationExpiryDate = CASE
                    WHEN r.ReservationExpiryDate IS NULL THEN NULL   -- expiry disabled
                    ELSE DATEADD(DAY,
                         ISNULL(TRY_CAST((SELECT SettingValue FROM proj.TBL_APP_SETTINGS
                                          WHERE SettingKey = 'Inventory.IssueRequest.ReservationDays') AS INT), 14),
                         CAST(GETDATE() AS DATE)) END,
                r.ModifiedBy   = @ModifiedBy,
                r.ModifiedDate = SYSDATETIME()
            FROM proj.TBL_STOCK_ISSUE_REQUEST r
            WHERE r.RequestId = @NoteRequestId
              AND r.Status IN ('Approved', 'PartiallyIssued');
        END

        UPDATE proj.TBL_STOCK_ISSUE
        SET Status = N'Confirmed', ModifiedBy = @ModifiedBy, ModifiedDate = GETDATE()
        WHERE IssueId = @IssueId;

        -- Auto-advance job stage: first confirmed issue note -> STAGE3
        IF NOT EXISTS (
            SELECT 1 FROM proj.TBL_STOCK_ISSUE
            WHERE JobId = @JobId AND Status = 'Confirmed' AND IssueId <> @IssueId AND IsActive = 1
        )
        BEGIN
            UPDATE proj.TBL_JOB
            SET JobStageId = 'STAGE3'
            WHERE JobId = @JobId AND JobStageId IN ('STAGE1', 'STAGE2');
        END

        COMMIT;
        SELECT @IssueNo AS IssueNo, N'Confirmed' AS Status;

    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        IF CURSOR_STATUS('global','cur') >= 0 BEGIN CLOSE cur; DEALLOCATE cur; END;
        THROW;
    END CATCH
END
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
        -- 2026-12-01a: the in-house job that holds the item
        SELECT proj.fn_IssueSourceInHouseJob(i.ItemId, 99999999999999) AS JobId
    ) src
    CROSS APPLY (
        -- store stock free of other requests' reservations, and not more than the source job holds
        SELECT CASE WHEN f.Free < 0 THEN 0
                    WHEN src.JobId IS NOT NULL AND h.Held < f.Free THEN h.Held
                    ELSE f.Free END AS Qty
        FROM (SELECT ISNULL(b.QtyStoreStock, 0) - ISNULL(b.QtyReserved, 0)
                     + ISNULL((SELECT SUM(rl.ReservedQty) FROM proj.TBL_STOCK_ISSUE_REQUEST_LINE rl
                               WHERE @RequestId IS NOT NULL AND rl.RequestId = @RequestId
                                 AND rl.ItemId = i.ItemId AND rl.IsActive = 1), 0) AS Free) f
        CROSS APPLY (SELECT ISNULL(SUM(l.QtyIn - l.QtyOut), 0) AS Held FROM proj.TBL_STOCK_LEDGER l
                     WHERE l.ItemId = i.ItemId AND l.JobId = src.JobId) h
    ) av
    WHERE i.IsActive = 1
      AND ISNULL(i.IsStockable, 1) = 1
      AND ISNULL(b.QtyStoreStock, 0) > 0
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
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 11)
    PRINT 'Patch 0011 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.fn_IssueSourceInHouseJob') IS NOT NULL AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_GetStockAvailability')) LIKE N'%2026-12-01a%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_ConfirmStockIssue')) LIKE N'%2026-12-01a%' AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SearchIssueItemsInStock')) LIKE N'%2026-12-01a%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (11, N'0011_issue_stock_from_holding_job.sql', N'Issue takes in-house stock from the job that holds it.');
    PRINT 'Patch 0011 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0011 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
