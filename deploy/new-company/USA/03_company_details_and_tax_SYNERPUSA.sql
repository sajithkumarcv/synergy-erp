-- Synergy USA: company name, address, tax label and default tax rate. SYNERPUSA only. Safe to run again.
USE SYNERPUSA;
SET NOCOUNT ON;
SET XACT_ABORT ON;
BEGIN TRAN;

UPDATE proj.TBL_COMPANY
SET    CompanyName = N'Synergy Infratech Power Systems, LLC', GSTNo = '',
       ModifiedBy = 'NEW-COMPANY-USA', ModifiedDate = GETDATE();
IF @@ROWCOUNT <> 1 THROW 50001, 'Expected 1 company row. Nothing was changed.', 1;

UPDATE proj.TBL_COMPANY_BRANCH_ADDRESS
SET    AddressLine1 = N'6850 TPC Drive, Suite 210', AddressLine2 = N'McKinney, TX 75070',
       City = NULL, State = NULL, Country = N'USA';
IF @@ROWCOUNT <> 1 THROW 50002, 'Expected 1 address row. Nothing was changed.', 1;

UPDATE proj.TBL_APP_SETTINGS
SET    SettingValue = CASE SettingKey WHEN 'Biz.Print.TAXLABEL' THEN 'Sales Tax' ELSE '0' END,
       ModifiedBy = 'NEW-COMPANY-USA', ModifiedDate = GETDATE()
WHERE  SettingKey IN ('Biz.Print.TAXLABEL', 'Biz.Tax.DefaultVatRate');
IF @@ROWCOUNT <> 2 THROW 50003, 'Expected 2 tax settings. Nothing was changed.', 1;

COMMIT;

SELECT c.CompanyName, c.GSTNo, a.AddressLine1, a.AddressLine2, a.Country,
       (SELECT SettingValue FROM proj.TBL_APP_SETTINGS WHERE SettingKey = 'Biz.Print.TAXLABEL')     AS TaxLabel,
       (SELECT SettingValue FROM proj.TBL_APP_SETTINGS WHERE SettingKey = 'Biz.Tax.DefaultVatRate') AS DefaultTaxRate
FROM   proj.TBL_COMPANY c
JOIN   proj.TBL_COMPANY_BRANCH_ADDRESS a ON a.CompanyId = c.CompanyId;
