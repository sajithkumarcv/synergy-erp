/* 0027_data_correction_india_goods_items.sql
   Data (India): 35 physical goods changed from a service type to Material or Equipment.
   Companies: India only.  Source: SYNERPINDIA_goods_items_correction.sql.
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
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0027 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 27)
BEGIN
    PRINT 'Patch 0027 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPINDIA'
BEGIN
    RAISERROR('Patch 0027 is for SYNERPINDIA only. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
-- INDIA data correction (SYNERPINDIA only): 35 physical goods that carry a service type become goods.
-- Their item type is changed to Material or Equipment and they are marked stockable.
-- Stock, receipts and prices are not touched. One transaction. Safe to re-run.
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
IF DB_NAME() <> N'SYNERPINDIA'
    THROW 50903, 'This script is for SYNERPINDIA only. Nothing changed.', 1;

DECLARE @t TABLE (ItemCode NVARCHAR(50) PRIMARY KEY, TypeName NVARCHAR(100));
INSERT @t (ItemCode, TypeName) VALUES
    (N'16000095', N'Material'),  -- was Commission / Agency Fee: C Clamp 6"
    (N'30023', N'Material'),  -- was Subcontract: Heat shrink cover 335x190x170
    (N'30024', N'Material'),  -- was Subcontract: Heat shrink cover 166x190x170
    (N'30025', N'Material'),  -- was Subcontract: Heat shrink cover 210x190x135
    (N'30026', N'Material'),  -- was Subcontract: Heat shrink cover 185x190x166
    (N'30027', N'Material'),  -- was Subcontract: Heat shrink cover 178x170x135
    (N'30028', N'Material'),  -- was Subcontract: Heat shrink cover 460x163x35
    (N'30029', N'Material'),  -- was Subcontract: Inspection window 90x52
    (N'30030', N'Material'),  -- was Subcontract: Pine wood blocks 149x4x2
    (N'30031', N'Material'),  -- was Subcontract: Pine wood blocks 134x4x1
    (N'30032', N'Material'),  -- was Subcontract: Pine wood blocks 166x4x2
    (N'30033', N'Material'),  -- was Subcontract: Pine wood blocks 163x4x1
    (N'30034', N'Material'),  -- was Subcontract: Pine wood blocks 62x32x32
    (N'30035', N'Material'),  -- was Subcontract: Pine wood frame 192x100
    (N'30036', N'Material'),  -- was Subcontract: Corrugated 2 ply roll
    (N'30037', N'Material'),  -- was Subcontract: PE Fome 1.5 mtr x150mtr
    (N'30038', N'Material'),  -- was Subcontract: HDPE TAPE WHITE
    (N'50001', N'Equipment'),  -- was Service: Servo stabilizer
    (N'50022', N'Material'),  -- was Service: Aluminum Lug 35 mm
    (N'50023', N'Material'),  -- was Service: MIG MACHINE EARTHING CLAMP
    (N'50024', N'Material'),  -- was Service: Wire Controller
    (N'50025', N'Material'),  -- was Service: Pipe clip Hose 3/4"
    (N'50026', N'Material'),  -- was Service: Welding Torch
    (N'50027', N'Material'),  -- was Service: Tourch switch
    (N'50032', N'Material'),  -- was Service: 4'' Grinder Machine Coil (Bosch) Model No - GWS-700-100
    (N'50033', N'Material'),  -- was Service: 4'' Grinder Pinion Gear ( Bosch )
    (N'50034', N'Material'),  -- was Service: 4'' Grinder Spiral Gear Bosch
    (N'50036', N'Material'),  -- was Service: 4'' Grinder Switch (Bosch )
    (N'50041', N'Material'),  -- was Service: 5" grinder ball bearing
    (N'50042', N'Material'),  -- was Service: 5" grinder Piner gear
    (N'50043', N'Material'),  -- was Service: 5" grinder Spiral gear
    (N'50044', N'Material'),  -- was Service: 5" grinder Hub Set
    (N'50045', N'Material'),  -- was Service: 5" grinder switch
    (N'90006', N'Equipment'),  -- was Equipment Hire: HEAVY DUTY ALUMINIUM MOBILE SELF SUPPORTING A FRAM PLATFORM 
    (N'ITM-038404', N'Material');  -- was Service: loewr packing set

IF EXISTS (SELECT 1 FROM @t x WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM i WHERE i.ItemCode = x.ItemCode))
    THROW 50904, 'An item of the list was not found. Nothing changed.', 1;
IF EXISTS (SELECT 1 FROM @t x WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM_TYPE t WHERE t.TypeName = x.TypeName AND t.IsStockable = 1))
    THROW 50904, 'A target item type is missing or keeps no stock. Nothing changed.', 1;

BEGIN TRANSACTION;
UPDATE i
SET i.ItemTypeId = tn.ItemTypeId, i.IsStockable = 1, i.ModifiedBy = N'DATA_FIX_20261201', i.ModifiedDate = GETDATE()
FROM proj.TBL_ITEM i
JOIN @t x ON x.ItemCode = i.ItemCode
JOIN proj.TBL_ITEM_TYPE o ON o.ItemTypeId = i.ItemTypeId AND ISNULL(o.IsStockable, 0) = 0
CROSS APPLY (SELECT TOP 1 ItemTypeId FROM proj.TBL_ITEM_TYPE WHERE TypeName = x.TypeName AND IsStockable = 1 ORDER BY ItemTypeId) tn;
SELECT N'items changed to a goods type' AS Correction, @@ROWCOUNT AS RowsChanged;
COMMIT;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 27)
    PRINT 'Patch 0027 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (NOT EXISTS (SELECT 1 FROM proj.TBL_ITEM i JOIN proj.TBL_ITEM_TYPE t ON t.ItemTypeId = i.ItemTypeId AND ISNULL(t.IsStockable, 0) = 0 WHERE i.ItemCode IN (N'16000095', N'30023', N'30024', N'30025', N'30026', N'30027', N'30028', N'30029', N'30030', N'30031', N'30032', N'30033', N'30034', N'30035', N'30036', N'30037', N'30038', N'50001', N'50022', N'50023', N'50024', N'50025', N'50026', N'50027', N'50032', N'50033', N'50034', N'50036', N'50041', N'50042', N'50043', N'50044', N'50045', N'90006', N'ITM-038404')))
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (27, N'0027_data_correction_india_goods_items.sql', N'Data (India): 35 physical goods changed from a service type to Material or Equipment.');
    PRINT 'Patch 0027 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0027 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
