-- ELITE UAE: remove Synergy UAE's customers, suppliers and users (Sajith and Prabhu stay). ELITEUAEERP only.
-- Run after 01. Items, PO terms, roles, approval rules and settings are kept.
USE ELITEUAEERP;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF DB_NAME() <> N'ELITEUAEERP' THROW 50001, 'Wrong database.', 1;
IF EXISTS (SELECT 1 FROM proj.TBL_PURCHASE_ORDER) OR EXISTS (SELECT 1 FROM proj.TBL_JOB) THROW 50002, 'Transactions exist. Nothing was changed.', 1;

DECLARE @keep TABLE (UserId INT PRIMARY KEY);
INSERT INTO @keep SELECT UserId FROM proj.TBL_USERS WHERE UserName IN (N'Sajith', N'Prabhu') AND IsActive = 1;
IF (SELECT COUNT(*) FROM @keep) <> 2 THROW 50003, 'Sajith and Prabhu not found. Nothing was changed.', 1;
IF NOT EXISTS (SELECT 1 FROM proj.TBL_USER_ROLES ur JOIN proj.TBL_ROLES r ON r.RoleId = ur.RoleId JOIN @keep k ON k.UserId = ur.UserId WHERE r.RoleCode = 'ADMIN')
    THROW 50004, 'Neither kept user is ADMIN. Nothing was changed.', 1;

BEGIN TRAN;
DELETE FROM proj.TBL_CUSTOMER_CONTACT;
DELETE FROM proj.TBL_CUSTOMER_ADDRESS;
DELETE FROM proj.TBL_CUSTOMER;          PRINT CONCAT('customers deleted: ', @@ROWCOUNT);
DELETE FROM proj.TBL_ITEM_SUPPLIER;
DELETE FROM proj.TBL_SUPPLIER_CONTACT;
DELETE FROM proj.TBL_SUPPLIER_ADDRESS;
DELETE FROM proj.TBL_SUPPLIER_BANK;
DELETE FROM proj.TBL_SUPPLIER;          PRINT CONCAT('suppliers deleted: ', @@ROWCOUNT);
DELETE FROM proj.TBL_ENGINEER WHERE UserId IS NULL OR UserId NOT IN (SELECT UserId FROM @keep); PRINT CONCAT('engineers deleted: ', @@ROWCOUNT);
DELETE FROM proj.TBL_USER_GROUP_DETAIL WHERE UserId NOT IN (SELECT UserId FROM @keep);
DELETE FROM proj.TBL_USER_ROLES        WHERE UserId NOT IN (SELECT UserId FROM @keep);
DELETE FROM proj.TBL_USER_SECRET       WHERE UserId NOT IN (SELECT UserId FROM @keep);
DELETE FROM proj.TBL_USER_BRANCH       WHERE UserId NOT IN (SELECT UserId FROM @keep);
DELETE FROM proj.TBL_USERS             WHERE UserId NOT IN (SELECT UserId FROM @keep); PRINT CONCAT('users deleted: ', @@ROWCOUNT);

DECLARE @sql NVARCHAR(MAX) = N'';
SELECT @sql += N'DBCC CHECKIDENT (''proj.' + OBJECT_NAME(object_id) + N''', RESEED, 0) WITH NO_INFOMSGS; '
FROM sys.identity_columns
WHERE last_value IS NOT NULL AND OBJECT_SCHEMA_NAME(object_id) = 'proj'
  AND OBJECT_NAME(object_id) IN ('TBL_CUSTOMER','TBL_CUSTOMER_ADDRESS','TBL_CUSTOMER_CONTACT','TBL_SUPPLIER','TBL_SUPPLIER_ADDRESS','TBL_SUPPLIER_BANK','TBL_SUPPLIER_CONTACT','TBL_ITEM_SUPPLIER');
EXEC (@sql);
COMMIT;

SELECT (SELECT COUNT(*) FROM proj.TBL_CUSTOMER) AS Customers, (SELECT COUNT(*) FROM proj.TBL_SUPPLIER) AS Suppliers,
       (SELECT COUNT(*) FROM proj.TBL_ITEM) AS Items, (SELECT COUNT(*) FROM proj.TBL_PO_TERMS) AS PoTerms;
SELECT u.UserId, u.UserName, r.RoleCode FROM proj.TBL_USERS u LEFT JOIN proj.TBL_USER_ROLES ur ON ur.UserId = u.UserId LEFT JOIN proj.TBL_ROLES r ON r.RoleId = ur.RoleId;
GO
