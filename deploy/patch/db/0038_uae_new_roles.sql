/* 0038_uae_new_roles.sql
   UAE only: five role requests - Quality Engineer, Quality Manager, Admin Assistant, HR Coordinator (four new roles)
   and Admin Coordinator (already exists as ADMIN_CORD, not touched).
   Each new role gets the same menus, actions and dashboard as the role it is copied from:
     QUAL_ENG   Quality Engineer   = ENG-L1        (Engineer)
     QUAL_MGR   Quality Manager    = PROJ_MNGR_L1  (Project Manager)
     ADMIN_ASST Admin Assistant    = ADMIN_CORD    (Admin Coordinator)
     HR_CORD    HR Coordinator     = ADMIN_CORD    (Admin Coordinator)
   The copy is taken from the database it runs on, at the moment it runs.
   Not copied: the budget password of a role (TBL_ROLE_SECRET); set it under Admin if a new role needs it.
   Companies: UAE only (refuses to run on any other database).
   Self-recording: the ledger row is written only if the roles and their permissions are in place.
   Run the whole file (SSMS or sqlcmd -I). Safe to re-run: a role that already exists is left as it is. */
SET NOEXEC OFF;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
IF OBJECT_ID(N'tempdb..#patch_failed') IS NOT NULL DROP TABLE #patch_failed;
CREATE TABLE #patch_failed (x INT);
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NULL
BEGIN
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0038 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 38)
BEGIN
    PRINT 'Patch 0038 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF DB_NAME() <> N'SYNERPUAE'
BEGIN
    RAISERROR('Patch 0038 NOT run: this file is for SYNERPUAE only.', 16, 1);
    INSERT #patch_failed VALUES (4);
    SET NOEXEC ON;
END
GO
-- 2026-12-06  New roles for UAE, copied from existing roles.
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @Def TABLE (RoleCode NVARCHAR(50), RoleName NVARCHAR(100), SrcCode NVARCHAR(50));
INSERT @Def VALUES
    (N'QUAL_ENG',   N'Quality Engineer', N'ENG-L1'),
    (N'QUAL_MGR',   N'Quality Manager',  N'PROJ_MNGR_L1'),
    (N'ADMIN_ASST', N'Admin Assistant',  N'ADMIN_CORD'),
    (N'HR_CORD',    N'HR Coordinator',   N'ADMIN_CORD');
DECLARE @New TABLE (RoleId INT, RoleCode NVARCHAR(50));
BEGIN TRY
    IF EXISTS (SELECT 1 FROM @Def d WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_ROLES r WHERE r.RoleCode = d.SrcCode AND r.IsActive = 1))
        THROW 50902, 'Patch 0038 stopped: a role to copy from (ENG-L1, PROJ_MNGR_L1 or ADMIN_CORD) is missing or inactive.', 1;

    BEGIN TRANSACTION;

    INSERT proj.TBL_ROLES (RoleName, RoleCode, Description, IsActive, IsEngineerRole, CreatedBy, CreatedDate)
    OUTPUT inserted.RoleId, inserted.RoleCode INTO @New (RoleId, RoleCode)
    SELECT d.RoleName, d.RoleCode, CONCAT(N'Same menus as ', s.RoleName, N' (copied 2026-12-06)'), 1, s.IsEngineerRole, N'PATCH-0038', GETDATE()
    FROM @Def d
    JOIN proj.TBL_ROLES s ON s.RoleCode = d.SrcCode
    WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_ROLES x WHERE x.RoleCode = d.RoleCode OR x.RoleName = d.RoleName);

    INSERT proj.TBL_ROLE_MENU (RoleId, MenuId, CanView)
    SELECT n.RoleId, m.MenuId, m.CanView
    FROM @New n
    JOIN @Def d ON d.RoleCode = n.RoleCode
    JOIN proj.TBL_ROLES s ON s.RoleCode = d.SrcCode
    JOIN proj.TBL_ROLE_MENU m ON m.RoleId = s.RoleId;

    INSERT proj.TBL_ROLE_MENU_ACTION (RoleId, MenuId, ActionId, IsAllowed)
    SELECT n.RoleId, a.MenuId, a.ActionId, a.IsAllowed
    FROM @New n
    JOIN @Def d ON d.RoleCode = n.RoleCode
    JOIN proj.TBL_ROLES s ON s.RoleCode = d.SrcCode
    JOIN proj.TBL_ROLE_MENU_ACTION a ON a.RoleId = s.RoleId;

    INSERT proj.TBL_DASHBOARD_ROLE_CONFIG (RoleId, ItemType, ItemKey, IsVisible, CreatedBy, CreatedDate)
    SELECT n.RoleId, c.ItemType, c.ItemKey, c.IsVisible, N'PATCH-0038', GETDATE()
    FROM @New n
    JOIN @Def d ON d.RoleCode = n.RoleCode
    JOIN proj.TBL_ROLES s ON s.RoleCode = d.SrcCode
    JOIN proj.TBL_DASHBOARD_ROLE_CONFIG c ON c.RoleId = s.RoleId;

    -- every new role must hold exactly what its source role holds
    IF EXISTS (
        SELECT 1 FROM @New n
        JOIN @Def d ON d.RoleCode = n.RoleCode
        JOIN proj.TBL_ROLES s ON s.RoleCode = d.SrcCode
        WHERE (SELECT COUNT(*) FROM proj.TBL_ROLE_MENU        WHERE RoleId = n.RoleId) <> (SELECT COUNT(*) FROM proj.TBL_ROLE_MENU        WHERE RoleId = s.RoleId)
           OR (SELECT COUNT(*) FROM proj.TBL_ROLE_MENU_ACTION WHERE RoleId = n.RoleId) <> (SELECT COUNT(*) FROM proj.TBL_ROLE_MENU_ACTION WHERE RoleId = s.RoleId)
           OR (SELECT COUNT(*) FROM proj.TBL_DASHBOARD_ROLE_CONFIG WHERE RoleId = n.RoleId) <> (SELECT COUNT(*) FROM proj.TBL_DASHBOARD_ROLE_CONFIG WHERE RoleId = s.RoleId))
        THROW 50903, 'Patch 0038 stopped: a new role does not hold the same permissions as its source role. Nothing was saved.', 1;

    -- result: what was created, and what was left because it already existed
    SELECT d.RoleCode, d.RoleName, d.SrcCode AS CopiedFrom,
           CASE WHEN n.RoleId IS NOT NULL THEN N'created' ELSE N'already existed - not touched' END AS Result,
           (SELECT COUNT(*) FROM proj.TBL_ROLE_MENU        WHERE RoleId = r.RoleId AND CanView = 1) AS MenusVisible,
           (SELECT COUNT(*) FROM proj.TBL_ROLE_MENU_ACTION WHERE RoleId = r.RoleId AND IsAllowed = 1) AS ActionsAllowed
    FROM @Def d
    JOIN proj.TBL_ROLES r ON r.RoleCode = d.RoleCode
    LEFT JOIN @New n ON n.RoleCode = d.RoleCode
    ORDER BY d.RoleCode;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @Msg NVARCHAR(2048) = ERROR_MESSAGE();
    RAISERROR(@Msg, 16, 1);
END CATCH
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
SET XACT_ABORT OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 38)
    PRINT 'Patch 0038 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (SELECT COUNT(*) FROM proj.TBL_ROLES WHERE RoleCode IN (N'QUAL_ENG', N'QUAL_MGR', N'ADMIN_ASST', N'HR_CORD')) = 4
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (38, N'0038_uae_new_roles.sql', N'UAE: new roles Quality Engineer, Quality Manager, Admin Assistant, HR Coordinator, copied from Engineer, Project Manager and Admin Coordinator.');
    PRINT 'Patch 0038 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0038 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
