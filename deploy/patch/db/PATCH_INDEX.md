# Synergy patch register (matches proj.TBL_DB_PATCH)

From 2026-11-18 only: every new DB patch is a numbered file in this folder, records itself in ``proj.TBL_DB_PATCH`` (number, date, user), and is listed here. No old data is back-filled in any database.
SYNERP's ledger holds 0000-0012, 0015-0017, 0019-0021 and 0024-0026, 0029, 0030, 0032, 0033, 0035 and 0036 (0032-0036 on 2026-12-03); UAE data 0031 is not run on dev; the next number is 0037 (0034 is India data, not run on dev).

## Procedure for every delivery
1. Next free number, ``NNNN_short_name.sql``. First batch fails if the ledger table is missing; last batch inserts the ledger row (pattern: ``template_patch.sql``). From 0003 the row is written only if no batch failed and the patch's own check passes.
2. List it in the table below in the same commit; run the same file on SYNERP.
3. Every delivery has a release note (``RELEASE_NOTES.md``: delivery date, database, last patch before and after, builds, plain-words changes). Layout: the base repo's ``deploy/patch/RELEASE_NOTE_TEMPLATE.md``.
4. Data corrections are a separate patch for each company database.
5. After a delivery to India / UAE: read their ledger, check the level, add the line to the deployments table.

## Patches
| No | File | What it does | India | UAE |
|----|------|--------------|-------|-----|
| 0001 | 0001_guard_order_value_below_budget.sql | block reducing a job's order value below its budget | live | live |
| 0002 | 0002_whole_job_budget_check.sql | sp_GetPOBudgetCheck: whole-job check | live | live |
| 0003 | 0003_job_budget_closed_job_guard.sql | no budget changes on closed jobs | run | run |
| 0004 | 0004_supplier_approval_finance_task.sql | task for finance when a supplier needs approval | run | run |
| 0005 | 0005_issue_fifo_layers.sql | issue line split by FIFO batch | run | run |
| 0006 | 0006_stock_value_fifo_batches.sql | stock value by FIFO batch | run | run |
| 0007 | 0007_fifo_cost_job_stock_alerts.sql | FIFO cost on job stock, transfer list, alerts | run | run |
| 0008 | 0008_own_job_stock_ignore_store_issues.sql | own job stock not reduced by store issues | run | run |
| 0009 | 0009_issue_item_search_in_stock.sql | issue item list shows only items with stock | run | run |
| 0010 | 0010_grn_invoice_date_required.sql | invoice date required with an invoice number | run | run |
| 0011 | 0011_issue_stock_from_holding_job.sql | issue takes stock from the in-house job holding it | run | run |
| 0012 | 0012_job_budget_header_not_unique.sql | one-open-job-per-budget-header rule removed | run | run |
| 0013 | 0013_data_correction_india.sql | data correction, India | run | never |
| 0014 | 0014_data_correction_uae.sql | data correction, UAE | never | run |
| 0015 | 0015_unit_conversion_check.sql | wrong unit refused at entry | run | run |
| 0016 | 0016_lock_item_unit_after_use.sql | item and unit data locked once used | run | run |
| 0017 | 0017_service_items_no_stock.sql | service items received without stock, with an automatic service receipt | run | run |
| 0018 | 0018_data_correction_india_service_stock.sql | data correction, India: service stock taken out (needs 0017; no service receipts since 03 Dec) | run | never |
| 0019 | 0019_lock_job_type_currency_base.sql | job type, job currency, job type settings and base currency locked | run | run |
| 0020 | 0020_add_currency.sql | a new currency can be added from the Admin screen | run | run |
| 0021 | 0021_stock_value_speed.sql | stock value calculated once, same figures (needs 0006, 0007) | run | run |
| 0022 | 0022_data_correction_india_item_10030.sql | data correction, India: item 10030 active and saleable | run | never |
| 0023 | (not used) | India job renumber, dropped on 01 Dec: no correction required. Number not reused. | never | never |
| 0024 | 0024_unit_change_blocks.sql | a unit cannot be changed or mismatched once saved lines depend on it (needs 0016) | run | run |
| 0025 | 0025_block_inactive_items.sql | an inactive item cannot be put to new use | run | run |
| 0026 | 0026_garbled_messages.sql | strange characters removed from two approval messages | run | run |
| 0040 | 0040_data_correction_uae_supplier_country.sql | data correction, UAE: supplier and address country (country part of 0014 and AH-2117 of 0031, on its own) | never | run |
| 0041 | 0041_data_correction_india_service_items_after_0018.sql | data correction, India: stock of 3 service items taken out, 4 goods from Service to Material, service items not stockable (follow-up to 0018 for items received after 01 Dec) | never | run live India 2026-12-09 23:41 |
| 0042 | 0042_data_correction_supplier_approval_tasks_waiting.sql | data correction, India + UAE: finance tasks for suppliers already waiting for approval before 0004 | never | built, tested on a copy, not run live |
| 0042 | 0042_data_correction_india_attenuator_stock.sql | data correction, India: stock of the 13 attenuator subcontract items (10005-10017, 155002) taken out, not stockable (client 2026-12-10: not stock) | never | not run yet |
| 0044 | ../../new-company/ELITE/01_clear_transactions_ELITEUAEERP.sql, 02_clear_masters_ELITEUAEERP.sql | ELITE UAE only, new company ELITEUAEERP: copy of SYNERPUAE at the live UAE patch level, transactions, customers, suppliers and users cleared (Sajith + Prabhu kept). Ships as a backup with 0044 recorded (kit _synergy_delivery/20261212_ELITE) | never | never (ELITE: in the backup) |
| 0043 | ../../new-company/USA (01_clear_transactions_SYNERPUSA.sql, 02_usd_base_currency_SYNERPUSA.sql + direct setup) | USA only, new company SYNERPUSA: transactions cleared, USD base, users Sajith + Prabhu, customers/suppliers cleared, theme usa-liberty, logo png, email sender SYNERGY USA. Not a file to run: SYNERPUSA ships as a backup with 0043 recorded (kit _synergy_delivery/20261211_USA) | never | never (USA: in the backup) |
| 0039 | 0039_data_correction_uae_roll_metres.sql | data correction, UAE: 1 roll = 100 m for the 13 sleeve and ferrule tube items of PR-26-0015 | never | run |
| 0038 | 0038_uae_new_roles.sql | UAE only: new roles Quality Engineer, Quality Manager, Admin Assistant, HR Coordinator, copied from Engineer, Project Manager and Admin Coordinator (refuses any other database) | never | run |
| 0037 | 0037_job_customer_change.sql | a job's customer can be changed on the edit panel while the job has no transactions; refused after that (needs 0019) | run | run |
| 0036 | 0036_service_receipt_services_only.sql | Service Receipt lines take service items only; a PO line cannot be received beyond its ordered quantity by GRN and Service Receipt together | run | run |
| 0035 | 0035_no_automatic_service_receipt.sql | a service line on a GRN no longer creates an automatic Service Receipt; the GRN is the one receipt | run | run |
| 0034 | 0034_data_correction_india_bom_units.sql | data correction, India: unused items take the unit all their lines use; BOM lines with nothing raised take the item unit | run | never |
| 0033 | 0033_stock_lines_goods_only.sql | stock adjustment and manual stock receipt lines refuse items that are not kept in stock | run | run |
| 0032 | 0032_item_type_rules.sql | Stockable follows the item type; purchase / sales unit must be the base unit or have a conversion | run | run |
| 0031 | 0031_data_correction_uae_supplier_rates_units.sql | data correction, UAE: supplier AH-2117 country, rates, 6 unit answers | never | run |
| 0030 | 0030_stock_transfer_actions.sql | Stock Transfer menu gets Add / Edit / View actions and grants | run | run |
| 0029 | 0029_all_or_nothing_saves.sql | a save that fails half way leaves nothing behind | run | run |
| 0027 | 0027_data_correction_india_goods_items.sql | data correction, India: 35 goods items leave the service type | run | never |
| 0028 | 0028_data_correction_india_po_price.sql | data correction, India: 7 receipt lines to the revised order price (approved by accounts 03 Dec) | run | never |

From 2026-12-01 the delivery runs joined files (D:\Projects\_synergy_delivery\20261201\db): company data first (India 0013, 0022; UAE 0014), then all general patches (0015, 0024, 0025, 0026, 0029, 0030, 0032, 0033, 0035, 0036, 0037 included), then India 0018, 0027, 0028, 0034 and UAE 0031. The company data patches (0013, 0014, 0018, 0022) refuse to run on any other database, including SYNERP, so SYNERP's ledger has no row for them.
India's ledger will have a gap at 0014 (0023 is not used; 0018, 0027, 0028 until they are run), UAE's at 0013, 0018, 0022 and 0023: read the rows, not only the highest number.

## Deployments
| Date | Database | Level before | Level after | Build | Notes |
|------|----------|--------------|-------------|-------|-------|
| 2026-12-09 | SYNERPINDIA | 0-2 | 0-13, 15-22, 24-30, 32-37 (14 and 23 not used; 31 UAE only) | API + web 20261207_all (main.6bd88dcf.js) | Service stock removed INR 2,06,51,112 (approved 1,80,92,748 + 25,58,373 received since 01 Dec). Items received after 01 Dec were handled by patch 0041 (next row). |
| 2026-12-09 | SYNERPUAE | 0-2, 38, 39, 40 | 0-12, 14-17, 19-21, 24-26, 29-33, 35-40 | API + web 20261207_all (main.6bd88dcf.js) | Health check: 0 failures. Old nested folder C:\ERP\SynergyUAE\api\api removed by the apply (backed up). |
| 2026-12-09 | SYNERPINDIA | 0-13, 15-22, 24-30, 32-37 | 0-13, 15-22, 24-30, 32-37, 41 | SQL only (0041_data_correction_india_service_items_after_0018.sql) | 3 service items' stock out, 4 goods to Material, 3 service items not stockable. 13 attenuator items still wait for the client. |
