/* 0042_data_correction_supplier_approval_tasks_waiting.sql
   Data (India, UAE): finance tasks "Approve supplier X" for suppliers that were already waiting for approval
   before patch 0004 was installed (the trigger of 0004 only reacts to a change, so these got no task).
   Same text, same people (active users with role FIN_MGR or FIN_OFFCR) and same task log entry as the trigger.
   A supplier that already has an open task is skipped. Nothing else is changed.
   Needs patch 0004 recorded. Self-recording. Run the whole file (SSMS or sqlcmd -I). Safe to re-run. */
SET NOEXEC OFF;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
IF OBJECT_ID(N'tempdb..#patch_failed') IS NOT NULL DROP TABLE #patch_failed;
CREATE TABLE #patch_failed (x INT);
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NULL
BEGIN
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0042 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 42)
BEGIN
    PRINT 'Patch 0042 already applied - skipping.';
    SET NOEXEC ON;
END
GO
IF NOT EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 4)
BEGIN
    RAISERROR('Patch 0042 NOT run: patch 0004 (supplier approval task) is not recorded here. Nothing changed.', 16, 1);
    INSERT #patch_failed VALUES (2);
    SET NOEXEC ON;
END
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
BEGIN TRANSACTION;

DECLARE @Need TABLE (SupplierId INT PRIMARY KEY, SupplierCode NVARCHAR(50), SupplierName NVARCHAR(200), CreatedBy NVARCHAR(100));
INSERT INTO @Need (SupplierId, SupplierCode, SupplierName, CreatedBy)
SELECT s.SupplierId, s.SupplierCode, s.SupplierName, ISNULL(NULLIF(ISNULL(s.ModifiedBy, s.CreatedBy), ''), 'System')
FROM proj.TBL_SUPPLIER s
WHERE s.IsActive = 1 AND ISNULL(s.IsApprovedVendor, 0) = 0
  AND NOT EXISTS (SELECT 1 FROM proj.TBL_MOM_TASK t
                  WHERE t.RefModuleCode = 'SUP' AND t.RefDocumentId = s.SupplierId AND t.IsActive = 1
                    AND t.Status IN ('Open', 'InProgress', 'Reassigned'));

DECLARE @Assignees TABLE (UserName NVARCHAR(100) PRIMARY KEY);
INSERT INTO @Assignees (UserName)
SELECT DISTINCT u.UserName
FROM proj.TBL_ROLES r
JOIN proj.TBL_USER_ROLES ur ON ur.RoleId = r.RoleId
JOIN proj.TBL_USERS u ON u.UserId = ur.UserId AND u.IsActive = 1
WHERE r.RoleCode IN ('FIN_MGR', 'FIN_OFFCR') AND r.IsActive = 1;

DECLARE @Inserted TABLE (MomTaskId INT, AssignedTo NVARCHAR(100));

INSERT INTO proj.TBL_MOM_TASK
    (MomId, JobId, Description, DueDate, Priority, AssignedTo, Status, Remarks,
     RefModuleCode, RefDocumentId, RefDocumentNo, IsActive, CreatedBy, CreatedDate)
OUTPUT inserted.MomTaskId, inserted.AssignedTo INTO @Inserted (MomTaskId, AssignedTo)
SELECT NULL, '',
       N'Approve supplier ' + CASE WHEN ISNULL(n.SupplierCode, '') = '' THEN N'' ELSE n.SupplierCode + N' - ' END + n.SupplierName,
       NULL, 'Medium', a.UserName, 'Open', NULL,
       'SUP', n.SupplierId, n.SupplierCode, 1, n.CreatedBy, GETDATE()
FROM @Need n CROSS JOIN @Assignees a;
DECLARE @tasks INT = @@ROWCOUNT;

INSERT INTO proj.TBL_MOM_TASK_LOG (MomTaskId, Action, ToUser, NewStatus, Remarks, ActionBy, ActionDate)
SELECT MomTaskId, 'Assigned', AssignedTo, 'Open', 'Auto-created: supplier needs finance approval', 'System', GETDATE()
FROM @Inserted;

COMMIT;

SELECT (SELECT COUNT(*) FROM @Need) AS waiting_suppliers,
       (SELECT COUNT(*) FROM @Assignees) AS finance_users,
       @tasks AS tasks_created;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
SET XACT_ABORT OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 42)
    PRINT 'Patch 0042 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND NOT EXISTS (SELECT 1 FROM proj.TBL_SUPPLIER s WHERE s.IsActive = 1 AND ISNULL(s.IsApprovedVendor, 0) = 0
                    AND NOT EXISTS (SELECT 1 FROM proj.TBL_MOM_TASK t WHERE t.RefModuleCode = 'SUP' AND t.RefDocumentId = s.SupplierId
                                    AND t.IsActive = 1 AND t.Status IN ('Open', 'InProgress', 'Reassigned')))
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (42, N'0042_data_correction_supplier_approval_tasks_waiting.sql', N'Data: finance tasks for suppliers already waiting for approval before patch 0004.');
    PRINT 'Patch 0042 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0042 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
