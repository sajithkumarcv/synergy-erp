/* 0032_item_type_rules.sql
   Stockable follows the item type; an item purchase or sales unit must be the base unit or have a conversion.
   Companies: India, UAE.  Source: 2026-12-03a_item_type_rules.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0032 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 32)
BEGIN
    PRINT 'Patch 0032 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-03a  Stockable always follows the item type; an item's purchase and sales unit must be its base unit
--              or have a conversion to it.
--
-- Fault: Stockable was only a default from the item type. On the item screen and in the item import a user could
--        tick or untick it by hand, so goods were saved as not stockable (India 645, UAE 309 items on the 01 Dec
--        copies) and services as stockable. The purchase and sales unit of an item could be any unit, also one
--        with no conversion to the base unit (India 18 / 19 items).
-- Fix:   1 sp_SetItem sets Stockable from the item type on every save. The flag sent by the screen or the import
--          is not used. One exception: an item of a non-stock type that still holds stock keeps Stockable = Yes
--          until its stock is cleared (the existing rule refuses switching it off while there is stock).
--        2 TR_Item_TypeRules refuses, on any other write path, a new item or a change of type or Stockable that
--          leaves Stockable different from the type, and a purchase or sales unit (new or changed) that is not
--          the base unit and has no active conversion to it.
--        3 TR_ItemUomConversion_ItemUnitLock: a conversion cannot be removed, switched off or turned around while
--          it is the item's purchase or sales unit.
-- Existing items are not changed here. An item saved unchanged stays as it is, except that a save through the
-- item screen or import corrects its Stockable flag to the type.
SET NOCOUNT ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE proj.sp_SetItem
    @ItemId INT=NULL, @ItemCode NVARCHAR(50)=NULL, @ItemName NVARCHAR(200),
    @ItemNameAr NVARCHAR(200)=NULL, @ShortDescription NVARCHAR(500)=NULL,
    @CategoryId INT=NULL, @ItemTypeId INT=NULL,
    @BaseUomId INT=NULL, @PurchaseUomId INT=NULL, @SalesUomId INT=NULL,
    @Barcode NVARCHAR(100)=NULL, @HSCode NVARCHAR(50)=NULL,
    @IsStockable BIT=1, @IsSaleable BIT=1, @IsPurchasable BIT=1, @IsActive BIT=1,
    @BudgetCategoryId INT=NULL,
    @CreatedBy NVARCHAR(50)=NULL, @ModifiedBy NVARCHAR(50)=NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @BudgetCategoryId IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM proj.TBL_JOB_EXPENSE_CATEGORY
        WHERE ExpenseCategoryId = @BudgetCategoryId AND UsedForBudget = 1)
    BEGIN
        RAISERROR('The selected budget header is invalid or not flagged for budgeting.', 16, 1);
        RETURN;
    END

    -- 2026-11-07a item code: typed code kept and unique, blank on a new item generated, blank on an edit keeps the old code
    SET @ItemCode = NULLIF(LTRIM(RTRIM(ISNULL(@ItemCode, N''))), N'');
    IF @ItemCode IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_ITEM WHERE ItemCode = @ItemCode AND ItemId <> ISNULL(@ItemId, 0))
    BEGIN
        DECLARE @DupName NVARCHAR(200) = (SELECT TOP 1 ItemName FROM proj.TBL_ITEM WHERE ItemCode = @ItemCode AND ItemId <> ISNULL(@ItemId, 0));
        DECLARE @DupMsg NVARCHAR(500) = CONCAT(N'Item Code ', @ItemCode, N' is already used by item ', @DupName, N'. Use a different code, or leave it blank to generate one.');
        RAISERROR(@DupMsg, 16, 1); RETURN;
    END
    IF (@ItemId IS NULL OR @ItemId = 0) AND @ItemCode IS NULL SET @ItemCode = N'ITM-TEMP-' + CONVERT(NVARCHAR(36), NEWID());
    IF @ItemId > 0 AND @ItemCode IS NULL SET @ItemCode = (SELECT ItemCode FROM proj.TBL_ITEM WHERE ItemId = @ItemId);

    -- 2026-12-03a Stockable follows the item type (the flag sent in is not used)
    DECLARE @TypeStock BIT = (SELECT IsStockable FROM proj.TBL_ITEM_TYPE WHERE ItemTypeId = @ItemTypeId);
    IF @TypeStock IS NOT NULL
        SET @IsStockable = CASE
            WHEN @TypeStock = 1 THEN 1
            -- a non-stock type that still holds stock keeps the flag until the stock is cleared
            WHEN @ItemId > 0 AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_BALANCE b WHERE b.ItemId = @ItemId AND b.QtyOnHand > 0)
                 THEN ISNULL((SELECT IsStockable FROM proj.TBL_ITEM WHERE ItemId = @ItemId), 0)
            ELSE 0 END;

    IF @ItemId IS NULL OR @ItemId = 0
    BEGIN
        INSERT INTO proj.TBL_ITEM
            (ItemCode,ItemName,ItemNameAr,ShortDescription,CategoryId,ItemTypeId,
             BaseUomId,PurchaseUomId,SalesUomId,Barcode,HSCode,
             IsStockable,IsSaleable,IsPurchasable,IsActive,BudgetCategoryId,CreatedBy,CreatedDate)
        VALUES
            (@ItemCode,@ItemName,@ItemNameAr,@ShortDescription,@CategoryId,@ItemTypeId,
             @BaseUomId,@PurchaseUomId,@SalesUomId,@Barcode,@HSCode,
             @IsStockable,@IsSaleable,@IsPurchasable,@IsActive,@BudgetCategoryId,@CreatedBy,GETDATE());
        DECLARE @NewItemId INT = SCOPE_IDENTITY();
        IF @ItemCode LIKE N'ITM-TEMP-%'
        BEGIN
            DECLARE @GenCode NVARCHAR(50) = N'ITM-' + RIGHT(N'000000' + CAST(@NewItemId AS NVARCHAR(20)), 6);
            IF EXISTS (SELECT 1 FROM proj.TBL_ITEM WHERE ItemCode = @GenCode AND ItemId <> @NewItemId) SET @GenCode = @GenCode + N'-A';
            UPDATE proj.TBL_ITEM SET ItemCode = @GenCode WHERE ItemId = @NewItemId;
        END
        SELECT CAST(@NewItemId AS NVARCHAR(20));
    END
    ELSE
    BEGIN
        UPDATE proj.TBL_ITEM SET
            ItemCode=@ItemCode, ItemName=@ItemName, ItemNameAr=@ItemNameAr,
            ShortDescription=@ShortDescription, CategoryId=@CategoryId,
            ItemTypeId=@ItemTypeId, BaseUomId=@BaseUomId,
            PurchaseUomId=@PurchaseUomId, SalesUomId=@SalesUomId,
            Barcode=@Barcode, HSCode=@HSCode,
            IsStockable=@IsStockable, IsSaleable=@IsSaleable,
            IsPurchasable=@IsPurchasable, IsActive=@IsActive,
            BudgetCategoryId=@BudgetCategoryId,
            ModifiedBy=@ModifiedBy, ModifiedDate=GETDATE()
        WHERE ItemId=@ItemId;
        SELECT CAST(@ItemId AS NVARCHAR(20));
    END
END;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_Item_TypeRules ON proj.TBL_ITEM AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);

    -- 1 Stockable must follow the item type (new item, or type or Stockable changed)
    SELECT TOP 1 @Msg = CONCAT(N'Item ', CASE WHEN n.ItemCode LIKE N'ITM-TEMP-%' THEN n.ItemName ELSE n.ItemCode END, N': Stockable must follow the item type. ', t.TypeName,
                               CASE WHEN t.IsStockable = 1 THEN N' items are always stockable.' ELSE N' items are never stockable.' END)
    FROM inserted n
    LEFT JOIN deleted o ON o.ItemId = n.ItemId
    JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = n.ItemTypeId
    WHERE ISNULL(n.IsStockable, 0) <> ISNULL(t.IsStockable, 0)
      AND (o.ItemId IS NULL OR ISNULL(o.IsStockable, 0) <> ISNULL(n.IsStockable, 0) OR ISNULL(o.ItemTypeId, 0) <> ISNULL(n.ItemTypeId, 0))
      -- a non-stock type that still holds stock may stay stockable until the stock is cleared
      AND NOT (ISNULL(n.IsStockable, 0) = 1 AND EXISTS (SELECT 1 FROM proj.TBL_STOCK_BALANCE b WHERE b.ItemId = n.ItemId AND b.QtyOnHand > 0));
    IF @Msg IS NOT NULL THROW 50996, @Msg, 1;

    -- 2 purchase and sales unit: the base unit, or a unit with an active conversion to it (when new or changed)
    SELECT TOP 1 @Msg = CONCAT(N'Item ', CASE WHEN n.ItemCode LIKE N'ITM-TEMP-%' THEN n.ItemName ELSE n.ItemCode END, N': the ', x.Kind, N' unit ', u.UomCode, N' has no conversion to the base unit ',
                               b.UomCode, N'. Use ', b.UomCode, N', or add the conversion on the item page (UOM Conversions) first.')
    FROM inserted n
    LEFT JOIN deleted o ON o.ItemId = n.ItemId
    CROSS APPLY (VALUES (N'purchase', n.PurchaseUomId, o.PurchaseUomId), (N'sales', n.SalesUomId, o.SalesUomId)) x(Kind, NewUom, OldUom)
    JOIN proj.TBL_ITEM_UOM u ON u.UomId = x.NewUom
    JOIN proj.TBL_ITEM_UOM b ON b.UomId = n.BaseUomId
    WHERE x.NewUom <> n.BaseUomId
      AND (o.ItemId IS NULL OR ISNULL(x.OldUom, 0) <> x.NewUom OR ISNULL(o.BaseUomId, 0) <> ISNULL(n.BaseUomId, 0))
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = n.ItemId AND c.FromUomId = x.NewUom AND c.ToUomId = n.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50997, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER TRIGGER proj.TR_ItemUomConversion_ItemUnitLock ON proj.TBL_ITEM_UOM_CONVERSION AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Msg NVARCHAR(500);
    -- a conversion that was active and is now gone, off, or points elsewhere, while it is the item's purchase or sales unit
    SELECT TOP 1 @Msg = CONCAT(N'Item ', i.ItemCode, N': this conversion cannot be removed or changed. ', u.UomCode,
                               N' is the item''s purchase or sales unit. Change that unit on the item first.')
    FROM deleted o
    LEFT JOIN inserted n ON n.ConversionId = o.ConversionId
    JOIN proj.TBL_ITEM i ON i.ItemId = o.ItemId
    JOIN proj.TBL_ITEM_UOM u ON u.UomId = o.FromUomId
    WHERE o.IsActive = 1 AND o.ToUomId = i.BaseUomId
      AND (i.PurchaseUomId = o.FromUomId OR i.SalesUomId = o.FromUomId) AND o.FromUomId <> i.BaseUomId
      AND (n.ConversionId IS NULL OR ISNULL(n.IsActive, 0) = 0 OR ISNULL(n.ConversionFactor, 0) = 0
           OR n.FromUomId <> o.FromUomId OR n.ToUomId <> o.ToUomId OR n.ItemId <> o.ItemId)
      AND NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c
                      WHERE c.ItemId = i.ItemId AND c.FromUomId = o.FromUomId AND c.ToUomId = i.BaseUomId
                        AND c.IsActive = 1 AND c.ConversionFactor <> 0);
    IF @Msg IS NOT NULL THROW 50998, @Msg, 1;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 32)
    PRINT 'Patch 0032 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_ID(N'proj.TR_Item_TypeRules') IS NOT NULL AND OBJECT_ID(N'proj.TR_ItemUomConversion_ItemUnitLock') IS NOT NULL AND OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SetItem')) LIKE N'%2026-12-03a%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (32, N'0032_item_type_rules.sql', N'Stockable follows the item type; an item purchase or sales unit must be the base unit or have a conversion.');
    PRINT 'Patch 0032 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0032 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
