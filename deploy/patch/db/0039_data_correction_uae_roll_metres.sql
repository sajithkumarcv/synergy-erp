/* 0039_data_correction_uae_roll_metres.sql
   Data (UAE): 1 roll = 100 m for the 13 heat-shrink sleeve and ferrule tube items of PR-26-0015 (items 151096 to 151108).
   Adds the unit conversion MTR -> ROLL (1 MTR = 0.01 ROLL). Answer given by the UAE team on 07 Dec 2026.
   Companies: UAE only (refuses to run on any other database).
   Self-recording: the ledger row is written only if every batch ran without error and all 13 conversions are in place.
   Run the whole file (SSMS or sqlcmd -I). Safe to re-run. */
SET NOEXEC OFF;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
IF OBJECT_ID(N'tempdb..#patch_failed') IS NOT NULL DROP TABLE #patch_failed;
CREATE TABLE #patch_failed (x INT);
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NULL
BEGIN
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0039 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 39)
BEGIN
    PRINT 'Patch 0039 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPUAE'
BEGIN
    RAISERROR('Patch 0039 NOT run: this file is for SYNERPUAE only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @u TABLE (ItemCode NVARCHAR(50) PRIMARY KEY);
INSERT @u VALUES (N'151096'), (N'151097'), (N'151098'), (N'151099'), (N'151100'), (N'151101'), (N'151102'),
                 (N'151103'), (N'151104'), (N'151105'), (N'151106'), (N'151107'), (N'151108');

IF (SELECT COUNT(*) FROM @u x
    JOIN proj.TBL_ITEM i ON i.ItemCode = x.ItemCode
    JOIN proj.TBL_ITEM_UOM b ON b.UomId = i.BaseUomId AND b.UomCode = N'ROLL') <> 13
   OR NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM WHERE UomCode = N'MTR')
    THROW 50919, 'An item or unit of the list does not match the database. Nothing changed.', 1;

-- a conversion already entered by a user with another figure is not overwritten
IF EXISTS (SELECT 1 FROM @u x
           JOIN proj.TBL_ITEM i ON i.ItemCode = x.ItemCode
           JOIN proj.TBL_ITEM_UOM f ON f.UomCode = N'MTR'
           JOIN proj.TBL_ITEM_UOM_CONVERSION c ON c.ItemId = i.ItemId AND c.FromUomId = f.UomId AND c.ToUomId = i.BaseUomId
           WHERE c.ConversionFactor <> 0.01 OR c.IsActive <> 1)
    THROW 50920, 'One of these items already has a different or inactive MTR conversion. Check it on the item page. Nothing changed.', 1;

INSERT proj.TBL_ITEM_UOM_CONVERSION (ItemId, FromUomId, ToUomId, ConversionFactor, IsActive, CreatedBy, CreatedDate)
SELECT i.ItemId, f.UomId, i.BaseUomId, 0.01, 1, N'DATA_FIX_20261207', GETDATE()
FROM @u x
JOIN proj.TBL_ITEM i ON i.ItemCode = x.ItemCode
JOIN proj.TBL_ITEM_UOM f ON f.UomCode = N'MTR'
WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_UOM_CONVERSION c WHERE c.ItemId = i.ItemId AND c.FromUomId = f.UomId AND c.ToUomId = i.BaseUomId);
DECLARE @n INT = @@ROWCOUNT;

SELECT i.ItemCode, i.ItemName, N'1 ROLL = 100 MTR' AS Conversion, c.CreatedBy, @n AS RowsAddedNow
FROM @u x
JOIN proj.TBL_ITEM i ON i.ItemCode = x.ItemCode
JOIN proj.TBL_ITEM_UOM f ON f.UomCode = N'MTR'
JOIN proj.TBL_ITEM_UOM_CONVERSION c ON c.ItemId = i.ItemId AND c.FromUomId = f.UomId AND c.ToUomId = i.BaseUomId
ORDER BY i.ItemCode;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
SET XACT_ABORT OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 39)
    PRINT 'Patch 0039 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (SELECT COUNT(*) FROM proj.TBL_ITEM_UOM_CONVERSION c
         JOIN proj.TBL_ITEM i ON i.ItemId = c.ItemId
         JOIN proj.TBL_ITEM_UOM f ON f.UomId = c.FromUomId AND f.UomCode = N'MTR'
         WHERE i.ItemCode BETWEEN N'151096' AND N'151108' AND c.ConversionFactor = 0.01 AND c.IsActive = 1) = 13
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (39, N'0039_data_correction_uae_roll_metres.sql', N'Data (UAE): 1 roll = 100 m for the 13 sleeve and ferrule tube items of PR-26-0015.');
    PRINT 'Patch 0039 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0039 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
