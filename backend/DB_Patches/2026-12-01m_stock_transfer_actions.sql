-- 2026-12-01m  Nobody could create or edit a stock transfer: the menu had no actions.
--
-- Fault: the screen shows "New Transfer" and the edit buttons only to a user who holds the ADD / EDIT action
--        of the menu /inventory-transfer. That menu had no actions at all (found in the screen test of 01 Dec,
--        on SYNERP and on both company databases), so not even Admin could use them.
-- Fix:   the three actions (Add, Edit, View) are added like on the other stock menus.
--        View: every role that can open the menu.  Add and Edit: ADMIN and the roles that can open the menu
--        and may add issue notes (PROC_OFF, PROC_MGR, SR_PROJ_MNGR_L2, DEPT_HEAD, STORE_01).
--        Change it later under Admin > role permissions. A grant already switched off is left as it is.
-- Order: any time. Only menu data. Safe to re-run.

SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @menu INT = (SELECT MenuId FROM proj.TBL_MENU WHERE MenuUrl = N'/inventory-transfer');
IF @menu IS NULL THROW 50995, N'The Stock Transfer menu was not found.', 1;
DECLARE @issue INT = (SELECT MenuId FROM proj.TBL_MENU WHERE MenuUrl = N'/inventory-issue');

BEGIN TRANSACTION;
INSERT proj.TBL_MENU_ACTIONS (MenuId, ActionName, ActionCode, IsActive)
SELECT @menu, v.n, v.c, 1 FROM (VALUES (N'Add', N'ADD'), (N'Edit', N'EDIT'), (N'View', N'VIEW')) v(n, c)
WHERE NOT EXISTS (SELECT 1 FROM proj.TBL_MENU_ACTIONS a WHERE a.MenuId = @menu AND a.ActionCode = v.c);

INSERT proj.TBL_ROLE_MENU_ACTION (RoleId, MenuId, ActionId, IsAllowed)
SELECT r.RoleId, @menu, a.ActionId, 1
FROM proj.TBL_ROLES r
JOIN proj.TBL_MENU_ACTIONS a ON a.MenuId = @menu AND a.IsActive = 1
WHERE EXISTS (SELECT 1 FROM proj.TBL_ROLE_MENU rm WHERE rm.RoleId = r.RoleId AND rm.MenuId = @menu AND rm.CanView = 1)
  AND (a.ActionCode = N'VIEW'
       OR r.RoleCode = N'ADMIN'
       OR EXISTS (SELECT 1 FROM proj.TBL_ROLE_MENU_ACTION x JOIN proj.TBL_MENU_ACTIONS ia ON ia.ActionId = x.ActionId
                  WHERE x.RoleId = r.RoleId AND x.MenuId = @issue AND x.IsAllowed = 1 AND ia.ActionCode = N'ADD'))
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_ROLE_MENU_ACTION y WHERE y.RoleId = r.RoleId AND y.MenuId = @menu AND y.ActionId = a.ActionId);
SELECT N'stock transfer actions' AS Fixed, (SELECT COUNT(*) FROM proj.TBL_MENU_ACTIONS WHERE MenuId = @menu) AS actions,
       (SELECT COUNT(*) FROM proj.TBL_ROLE_MENU_ACTION WHERE MenuId = @menu AND IsAllowed = 1) AS grants;
COMMIT;
