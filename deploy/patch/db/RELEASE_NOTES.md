# Synergy release notes (newest first)

## Patch 0044, ELITE UAE only: new company (kit 20261212_ELITE, prepared, not delivered)
- ELITEUAEERP = SYNERPUAE (01 Dec backup) + all patches of live UAE, transactions, customers, suppliers and users cleared (Sajith + Prabhu kept); items, PO terms, roles, settings as UAE.
- Open: ELITE company details and logo, old data migration. Licence needs --reset-stamp.

## Patch 0043, USA only: new company Synergy USA (kit 20261211_USA, prepared, not delivered)
- **Request:** new Synergy branch in the USA, same system, only address and currency changed.
- **Done:** SYNERPUSA = copy of SYNERP (all general patches to 0037), transactions cleared, document and job numbers restarted (x00001), USD base currency with rates re-based from INR, users Sajith + Prabhu only, customers and suppliers cleared, items and PO terms kept, UAE logo, email sender SYNERGY USA, new theme USA Liberty (web build) and login branding synergy-usa.
- **Delivery:** database as a backup restored by `sql/01_restore_SYNERPUSA.sql`, sites by `scripts/Setup-SynergyUSA.ps1` (copies UAE settings, uae -> usa), then licence and nightly backup. India and UAE untouched.
- **Open:** company name, address, tax number, bank, tax label, man-hour rate and PO terms 2/4/6 still carry India wording until the USA details arrive.

## Patch 0038, UAE only: new roles (separate from the 2026-12-01 delivery)
- **Request (UAE):** roles Quality Engineer, Quality Manager, Admin Assistant, HR Coordinator, Admin Coordinator.
- **Done:** four new roles, each with the same menus, actions and dashboard as the role it copies: Quality Engineer = Engineer (ENG-L1), Quality Manager = Project Manager (PROJ_MNGR_L1), Admin Assistant and HR Coordinator = Admin Coordinator (ADMIN_CORD). Admin Coordinator already existed and is not touched.
- **Users notice:** the roles appear under Admin > Roles and can be given to users. They are not approvers until they are added to an approval policy. The budget password of a role is not copied.
- **File:** `0038_uae_new_roles.sql`, run in SSMS on SYNERPUAE only. Refuses any other database. Safe to re-run.
- **Tested:** SYNERP (rolled back): four roles created with the same menu, action and dashboard counts as their source roles; an existing role is left alone. Not run on the UAE restore.

## Delivery of 2026-12-01 (India and UAE) - prepared, not delivered

| | India | UAE |
|---|---|---|
| Database | SYNERPINDIA | SYNERPUAE |
| Last patch before | 0002 (on the 01 Dec backup) | 0002 (on the 01 Dec backup) |
| 1. company data file | `1_INDIA_data.sql`: 0013, 0022 | `1_UAE_data.sql`: 0014 |
| 2. general file `2_GENERAL_both.sql` | 0003-0012, 0015-0017, 0019-0021, 0024-0026, 0029, 0030, 0032, 0033, 0035, 0036, 0037 | the same |
| 3. company file | `3_INDIA_service_stock.sql`: 0018 | none |
| API build | not built yet | not built yet |
| Web build | not built yet | not built yet |

**Before running:** back up the database. The backup is the complete way to undo a patch.
**After running:** read `proj.TBL_DB_PATCH`, then run the read-only health check (`health_check.sql`).

### 0037 Change a job's customer while the job has no transactions (both)
- **Fault:** the Edit Job panel had no Customer field, so a job saved with the wrong customer could not be corrected.
- **Fix:** the Edit Job panel shows the Customer (search and pick, as on New Job). While the job has no transactions the customer can be changed. Once the job has purchase orders, purchase requests, invoices, a budget, expenses, BOM lines, goods or service receipts, stock transactions, deliveries or manhours, the field is locked and the database refuses the change too. Order value and advance alone do not lock it. Port of base WebERP patch 0060.
- **Users notice:** "The job already has purchase orders, so the customer cannot change." Database: "The customer of job ... cannot be changed: the job already has purchase orders."
- **Needs:** API and web build of this change; patch 0019.
- **Tested:** SYNERP 04 Dec, rolled back: unused job change allowed (also with order value and advance), used job same customer allowed, used job other customer refused, lock check right for both. API: save of a used job with another customer -> 400 with the message. Screen (Sajith): a typed but not picked customer is refused; OT26-900001 changed to GMMCO and back; EC26-300004 shows the locked field and saves unchanged. Both jobs are on their original customer.

### 0036 Service Receipt for services only; no double receipt (both)
- **Fault 1:** the database did not check the item type on a Service Receipt line, so a goods item could be put there (no stock would ever be added).
- **Fault 2 (found in the test of 03 Dec):** a PO line already confirmed on a Service Receipt could still be received on a GRN (PO showed 2 received of 1 ordered), also when the GRN was saved as a draft before the Service Receipt.
- **Fix:** a goods item on a Service Receipt line is refused ("... is received on a GRN, not on a Service Receipt"); the GRN line check counts Service Receipt quantities; receiving a GRN refuses a line beyond its ordered quantity. The Service Receipt import window says when the PO also has goods lines (received on a GRN).
- **Tested:** SYNERP 03 Dec, every case built on a test PO and rolled back: material only (GRN), service only (GRN), service only (Service Receipt), mixed (one GRN), Service Receipt on a Steel PO refused, goods line on a Service Receipt refused, GRN after a Service Receipt refused (line and receive), Service Receipt after a GRN refused, partial GRNs 6 + 4 of 10 accepted and the 11th refused.

### 0035 No automatic Service Receipt from a GRN (both)
- **Why:** the GRN and the automatic Service Receipt recorded the same receipt twice (decided 03 Dec). Other ERPs keep one receipt document.
- **Fix:** receiving a GRN no longer creates a Service Receipt. Goods lines add stock; service lines add no stock and the GRN is their receipt. Job cost still comes from the PO, so no job figure changes; the job's service total now counts service lines received on a GRN plus service receipts entered by hand.
- **Users notice:** one GRN covers a PO with goods and service lines. The Service Receipt screen stays for service POs that are not received on a GRN.
- **Tested:** SYNERP 03 Dec: GRN with a goods and a service line received: goods stocked, service no stock and no Service Receipt (rolled back).

### 0034 Data correction, India: units of unused items and unraised BOM lines (file 7)
- 12 items that never had stock and whose every line uses one other unit take that unit (7 copper wires NOS -> MTR, hose pipes 50016 / 50017 -> MTR, patch cord 1221 -> NOS, tarpaulin PKM1 -> NOS, bolt 139554 -> EA).
- BOM lines with nothing raised from them (no live PR line, no issue request, no PO quantity) in a unit without conversion take the item unit; the quantity number stays (on the 01 Dec copy: 1 line, DIN rail 11800139 on EC26-300020, 5 MTR -> 5 NOS).
- Open lines in a unit without conversion fall from 65 to 40 (they wait for the unit answers).
- **Tested:** rehearsal on a copy of the India restore: all India files recorded; second run changed nothing.

### 0033 Stock lines take goods only (both)
- **Fault:** a stock adjustment line (screen and Excel import) and a manual stock receipt line accepted a service, labour, subcontract or hire item; only posting refused it.
- **Fix:** the line is refused when it is added or its item changes, using the item type (TBL_ITEM_TYPE.IsStockable). An old service item that still holds stock can still be adjusted out to clear it.
- **Users notice:** "Item TRANS HYD is a Service item and is not kept in stock, so it cannot be put on a stock adjustment."
- **Tested:** SYNERP 03 Dec: adjustment import (procedure) and adjustment screen refused; goods allowed; receipt line refused / allowed; old service item with stock: out allowed, in refused. Rolled back, nothing left.

### 0032 Item type rules (both)
- **Fault:** Stockable was only a default from the item type. On the item screen and in the item import it could be ticked or unticked by hand, so goods were saved as not stockable (India 645, UAE 309 items on the 01 Dec copies) and services as stockable. An item's purchase and sales unit could be any unit, also one with no conversion to the base unit.
- **Fix:** Stockable is set from the item type on every save (screen and import). The database refuses any other write that leaves Stockable different from the type; an item of a non-stock type that still holds stock keeps Stockable until its stock is cleared. A purchase or sales unit that is new or changed must be the base unit or have a conversion; a conversion cannot be removed while it is the item's purchase or sales unit.
- **Users notice:** Stockable is shown read only ("from item type"). New item: purchase and sales unit follow the base unit; another unit is chosen on the item page after its conversion is added. Item import: a Stockable cell that contradicts the type, a purchase or sales unit other than the base unit, or a blank category is refused with the reason.
- **Data:** none changed. Existing purchase / sales units without a conversion (India 18 / 19 items) stay; they are not used by any document and are checked only when changed.
- **Tested:** SYNERP 03 Dec: 8 database cases (rolled back), item import through the API (5 refusals, 1 import), item screen (new and edit), conversion removal refused; the test item was deleted.

### 0031 Data correction, UAE: supplier country, rates, unit answers
- Supplier `AH-2117` (Al Hilal) set to the United Arab Emirates (address only said "S").
- Rates, AED for 1 unit: SAR 0.979333 and QAR 1.008929 (pegged to the dollar), INR 0.0385 and SGD 2.70 (as given on 02 Dec). They were 26.0 (INR), 0.0245 (SGD), 1.0 (SAR), 1.01 (QAR). No order, job or supplier uses these currencies yet.
- Six unit conversions: `112209` SET = EA 1 (27 sets = 27 plates, PR-26-0153), conduits `151064`-`151067` 1 MTR = 0.033333 ROLL (30 m roll), `151114` NOS = ROLL 1 (2 NOS = 2 rolls).
- Still blocked: 13 heat-shrink / ferrule-tube lines of PR-26-0015 until the metres in a roll are known (`Synergy_UAE_units_to_answer.xlsx`).
- File `3_UAE_supplier_rates_units.sql`. **Tested:** temporary copy of the UAE restore (dropped): applied, second run skipped; the list of open lines without a conversion fell from 19 to 13. Not run on the UAE copy itself.

### 0030 Stock transfer actions (both)
- **Fault:** the Stock Transfer menu had no Add / Edit / View actions in either company database (and on SYNERP), so no user, not even Admin, saw "New Transfer" or could edit a draft transfer.
- **Fix:** the three actions are added. Add and Edit go to ADMIN and to the roles that can open the menu and add issue notes (PROC_OFF, PROC_MGR, SR_PROJ_MNGR_L2, DEPT_HEAD, STORE_01); View to every role that opens the menu. A grant switched off by hand is not touched.
- **Tested:** SYNERP, 02 Dec: New Transfer and Edit / Delete on a draft transfer show for Sajith; a view-only user gets no Add.

### 0029 Saves that fail half way leave nothing behind (both)
- **Fault:** found in the screen test: a subcontract order saved with a refused component stayed as an empty draft order. The same pattern was in material out, BOM copy and BOM from budget.
- **Fix:** header and lines are saved in one transaction in `sp_SaveSubcontractOrder`, `sp_SaveMaterialOut`, `sp_CopyBom`, `sp_GenerateBomFromBudget`.
- **Tested:** subcontract order and BOM copy refused with nothing left behind; material out and BOM from budget use the same change, not exercised.

### 0028 Data correction, India: receipt prices (approved by accounts 03 Dec)
- **Fault:** five purchase orders were revised on 21 Sep after receipt; 7 receipt lines and the stock kept the old price.
- **Fix:** the system's revaluation moves stock value and, where already issued, job cost to the revised price: INR +26,098.98 in total. Receipt documents are not edited, so a comparison of receipt price with order price still lists them.
- **Tested:** script run on SYNERP with a trial line (revalued once; second run changed nothing), rolled back. Not run on the India copy.

### 0027 Data correction, India: goods items
- The two service items still flagged stockable (`5438`, `558455`) are cleared in `3_INDIA_service_stock.sql`.
- 35 items on the client sheet "Change to goods" become Material (33) or Equipment (2) and are marked stockable. 24 of them hold stock, which is not touched. New receipts of them add stock.
- **Tested:** script text run on SYNERP with trial items, rolled back. Not run on the India copy.

### 0026 Approval messages (both)
- A dash saved with the wrong encoding showed as strange characters in "Auto-approved - submitter cleared all levels."

### 0025 Inactive items (both)
- **Fault:** the database accepted an inactive item on new documents.
- **Fix:** a new line, a changed item or a higher quantity is refused on BOM, job budget, purchase request, purchase order, issue request, issue note, stock added by adjustment, manual stock receipt and subcontract. Receipt of an existing order, returns, transfers and write-off still work.
- **Tested:** 23 cases on SYNERP, rolled back.

### 0024 Unit changes blocked (both, needs 0016)
- **Fault:** several screens accepted a unit that the stock routines do not convert (transfer, reservation for issue requests, subcontract, approval of an issue return). The unit list, item conversions and job budget units could be changed in ways that re-read saved quantities.
- **Fix:** database checks on new lines and on lines whose unit or item changes.
  - issue note, adjustment, stock receipt, job budget: item unit, or a unit with a conversion
  - stock transfer, issue request, subcontract: item unit only
  - issue return = unit of the issue line; return to vendor = unit of the goods receipt line; material out = unit of the component
  - issue request from a BOM line: that line must be in the item unit, and its unit stays while requested
  - issue return approved on the approval screen now converts to the item unit
  - job budget: a quantity is no longer added to a line kept in another unit
  - conversion: only towards the item unit; cannot be removed while a line uses the unit; factor locked after a posted receipt, issue, adjustment, goods receipt or vendor return
  - unit list: a used unit keeps its code and name and cannot be deleted
- **Users notice:** such an entry is refused with the item and the unit to use. Existing lines can still be saved unchanged.
- **Data:** none changed. Checked 01 Dec on both company copies: no existing transfer, request, return or vendor return line breaks the new rules.
- **Tested:** 55 cases on SYNERP, rolled back (54 passed; the 55th, budget import of a line kept in another unit, gives the right message and fails only because the test wraps it in its own transaction). Screen test on SYNERP 01 Dec passed for stock adjustment, issue request, item conversion, unit list, issue note, issue return (line only) and return to vendor (line only). Not screen tested: BOM unit lock, job budget, stock transfer, subcontract, approval posting of an issue return.

### 0022 Data correction, India: item 10030
- "Flat Washer M20 HDG 10.9 Black" made active and saleable: it was inactive while approved request PR-26-0719 (240) waited to be ordered.
- **Undo:** set the item inactive again (changed row is marked `DATA_FIX_20261201`).

### 0021 Stock value speed (both, needs 0006 and 0007)
- **Why:** with 0006 / 0007 alone the dashboard stock value took about 200 seconds on India data and the largest job stock list 28 seconds; the app stops waiting after 30.
- **Fix:** the receipt batches are worked out once instead of once per item. Figures are unchanged.
- **Screens:** Dashboard, Stock Balance, Stock by Job, Stock Transfer, issue from job stock, stock alerts.
- **Check:** the dashboard and Stock Balance open within a few seconds.
- **Undo:** restore the view `VW_STOCK_FIFO_ITEM` and the three procedures from the backup.

### 0020 A new currency can be added (both)
- **Why:** adding a currency on the Admin screen always failed: the new row got no ID number.
- **Users notice:** a currency can be added. Name and code are required; a name or code already in use is refused with a message.
- **Check:** add a test currency, then set it inactive.
- **Undo:** restore `sp_AdminCurrencySave` from the backup.

### 0019 Job type, job currency, job type settings and base currency locked (both; screen test passed 01 Dec)
- **Why:** all four could be changed after records depended on them.
- **Users notice:** the job type is read only after the job is created. The job currency cannot change once the job has an order value, advance, amounts or documents (a wrong currency on a job with only an order value: save order value and advance as 0, then change). The three job type settings cannot change while jobs of that type exist. The base currency flag and code cannot change once documents exist.
- **Not locked:** exchange rates; names, symbols and other settings.
- **Screens:** job edit, job Overview finance, Admin currency and job type.
- **Check:** on a job with a purchase request, change the currency in the Overview finance edit - refused with a message.
- **Undo:** drop `TR_Job_UsedLock`, `TR_JobType_SettingLock`, `TR_Currency_BaseLock` and `fn_JobUse`.

### 0018 Data correction, India: service stock (after 0017; approved by accounts 03 Dec)
- Stock of 38 service and subcontract items taken out: INR 18,092,748 (ledger rows of type SVC-CORR; history stays).
- No Service Receipts are created (03 Dec, see 0035); PO quantities are not changed.
- **Accounts:** about INR 209,997 of this is on an in-house job and will then be in no job's cost.
- **Left as stock until the client answers:** items that look like goods or need confirmation (INR 1,131,932).
- **Undo:** backup.

### 0017 Service items add no stock (both)
- **Why:** GRN put service and subcontract work into inventory.
- **Users notice:** the GRN screen warns that no stock is added; receiving adds no stock for the service line (since 0035 no automatic Service Receipt); a manual Service Receipt cannot exceed the PO quantity left; a service item cannot be adjusted or transferred into stock.
- **Also:** an item's type can be corrected from service to goods at any time, goods to service only without stock. The GRN line warning for a missing unit conversion now reaches the screen.
- **Check:** receive a GRN with a service item: no stock is added for it.
- **Undo:** restore the changed procedures from the backup and drop `TR_StockLedger_NoServiceStock`.

### 0016 Item and unit data locked once used (both; screen test passed 01 Dec)
- **Why:** units and items could be changed after documents and stock used them, so old quantities read in another unit.
- **Users notice:** base unit change refused for a used item; PR, PO and GRN lines must keep the unit of the line they come from; a used conversion or item cannot be removed; BOM import does not merge another unit.
- **Screens:** Item, BOM, PR, PO, GRN.
- **Check:** change the base unit of an item on a PO - it must be refused.
- **Not changed:** item budget header. Job type and currency: see 0019.
- **Undo:** drop the six `*Lock` triggers and `fn_ItemUnitUse`; restore `sp_DeleteItem` and `sp_ImportBomDetail` from the backup.

### 0015 Wrong unit refused at entry (both)
- **Why:** a unit without conversion was accepted on BOM, PR and PO and refused only at GRN.
- **Users notice:** such a line is refused when added or when its unit or item is changed; existing lines can still be saved unchanged. A request or order cannot be raised from a wrong line, and a BOM holding one cannot be copied. In UAE this includes the lines of draft PR-26-0015 and the "Set" line on PR-26-0153. In India (after 0013): 33 BOM lines and 14 request lines need the unit or a conversion first.
- **Check:** add a PR line in a unit with no conversion - refused.
- **Undo:** drop `TR_BomDetail_UomCheck`, `TR_PrLine_UomCheck`, `TR_PoLine_UomCheck`.

### 0014 Data correction, UAE
| Correction | Rows on the 01 Dec backup |
|---|---|
| Goods items set to stockable | 309 |
| Wire items 161006-161027 made active, purchasable, saleable | 22 |
| Machine hire item set to not stockable | 1 |
| Counting-unit conversions EA / NOS / PCS (1 = 1) | 7 |
| Supplier countries corrected | 439 |
| Supplier addresses corrected | 440 |
- Confirmed on 2026-12-01: EA, NOS and PCS are the same counting unit (1 = 1).
- **Left for a decision:** 19 unit lines (see `SYNERPUAE_units_to_decide.csv`); supplier 2117 "Al Hilal".
- **Undo:** backup. Changed rows are marked `DATA_FIX_20261201`.

### 0013 Data correction, India
| Correction | Rows on the 01 Dec backup |
|---|---|
| Goods items set to stockable | 645 |
| Real services set to not stockable | 5 |
| PO-26-0096 and PO-26-0097 marked received (service receipts of 25 Aug) | 2 lines |
| Copper wire items changed from Numbers to metres (no stock) | 24 |
| Item 137580 back to metres (100 metres received) | 1 |
| Counting-unit conversions EA / NOS / PCS (1 = 1) | 57 |
| BOM lines given the same counting unit as their PR lines | 28 |
- Confirmed on 2026-12-01: EA, NOS and PCS are the same counting unit (1 = 1).
- **Left for a decision:** unit lines that need a true quantity (see `SYNERPINDIA_units_to_decide.csv`); GRN price against PO price on 24 old lines (INR 35,395.50).
- **Undo:** backup. Changed rows are marked `DATA_FIX_20261201`.

### 0012 Budget header on in-house jobs
- Several open in-house jobs may use one budget header. Screen: job edit (header now optional). Needs 0011.

### 0011 Issue takes stock from the job that holds it
- **Why:** stock showed Available 0 when bought under another in-house job.
- **Users notice:** quantity held in two in-house jobs needs one issue note per job.
- **Check:** open an issue note and pick an item bought under an in-house job - the quantity shows.

### 0010 GRN invoice date
- Invoice date required when an invoice number is entered. Older GRNs stay editable.

### 0009 / 0008 / 0007 / 0006 / 0005 Issue and stock value by FIFO batch
- Issue item list (Include in Costing) shows only items with stock.
- A job's own stock is no longer reduced by store issues.
- Stock value, job stock cost, transfer list and stock alerts use FIFO receipt batches; an issue line is split by batch.
- **Users notice:** stock values on Stock Balance and the dashboard can differ from before (batch cost instead of one average).

### 0004 Supplier approval task
- Finance gets a task when a supplier needs approval. A bulk supplier import makes one task per finance user per supplier.

### 0003 Closed-job budgets
- Budget changes on closed jobs are refused; the Budget tab is read only there.

### API and web changes (same delivery)
- Items: the API now checks the Add / Edit / Delete rights; the item page hides Edit and Add buttons without the right. Tested 02 Dec with a view-only user (`shamal.walunj`, SYNERP): edit, add, import, delete, conversion and spec all refused with a message; reading works; no Edit or Add button shown. India 6 and UAE 2 active users lose item editing.
- Issue note Overview shows the total cost.
- Refusal pop-ups are titled "Not Saved" instead of "Required Information Missing".
- Stock adjustment lines: long messages wrap and the Save button stays visible.
- Item screen and item import: "Stockable" follows the item type; blank flags in the import mean Yes.
- Supplier and customer address: country starts blank.
- Job edit: budget header optional; job type read only.
- Admin currency and job type: the refusal reason is shown (0019).
- Service Receipt status change: the refusal reason is shown instead of "Error changing status." (0017).
- GRN screens: invoice date; Supplier list: approval filter; Job page: approval strip.
- Issue note and stock screens for the FIFO patches above.
- Import templates (item, BOM, budget, opening stock): a "How to fill" sheet and, for items, the live item types with Kept in stock Yes / No; IsStockable left blank (follows the type); purchase / sales unit = base unit.
- Item screen and import (0032): Stockable read only from the item type; purchase / sales unit limited to the base unit and converted units; import refuses a contradicting Stockable, another purchase / sales unit on a new item, or a blank category.
- Unit picker (BOM, PR, PO, Issue, Issue Request, Stock Adjustment): shows "Item unit: ROLL"; a unit with no conversion is BLOCKED with the reason ("The item unit is ROLL. There is no conversion from MTR, so MTR cannot be used yet"); a user with item Edit right enters the conversion in either direction (1 ROLL = __ MTR or 1 MTR = __ ROLL) and the unit can then be used. Screen test passed 03 Dec on the BOM line.
- Unit on a line (PR, PO, Issue, Issue Request, Stock Adjustment, Job Materials): only the item's own unit and units that have a conversion are offered; the item's unit is filled in. Users with the item Edit right can add a missing unit on the spot ("1 SET = ? EA"). Screen test passed 03 Dec on SYNERP (Job Materials compiled, not clicked).

## Patch 0039, UAE only: metres in a roll (separate from the 2026-12-01 delivery)

- 1 roll = 100 m for the 13 heat-shrink sleeve and ferrule tube items (151096 to 151108), so the metre lines of PR-26-0015 can go to a purchase order.

## Patch 0040, UAE only: supplier country (separate from the 2026-12-01 delivery)

- Suppliers loaded from the old system showed Afghanistan or another wrong country (the old country numbers were copied). Suppliers and their addresses now carry the right country. Suppliers added by users are not changed.

## Patch 0041, India only: service items received after 01 Dec (follow-up to 0018)
Stock of ITM-0384916, 155011 and 1275 (three services) is taken out with ledger rows SVC-CORR-20261209. Items 1276, 1277, 1278, 1279 (PVC pipe, PVC elbow, copper pipe, ODU stand) change from Service to Material and keep their stock. Service-type items still marked stockable (ITM-038507, ITM-038508, ITM-038551) are no longer marked stockable. Refuses to run on any database except SYNERPINDIA. Run the whole file once; safe to re-run.

## Patch 0042, India only: attenuator items are not stock (client answer 2026-12-10)
Stock of the 13 attenuator subcontract items held back in 0018 (10005, 10006, 10007, 10008, 10009, 10011, 10012, 10013, 10014, 10015, 10016, 10017, 155002) is taken out with ledger rows SVC-CORR-20261210, and they are no longer marked stockable. Needs 0041. Refuses to run on any database except SYNERPINDIA. Run the whole file once; safe to re-run.

## Patch 0042, India and UAE: tasks for suppliers already waiting for approval
Patch 0004 creates the finance task "Approve supplier X" only when a supplier is added unapproved, loses approval or is made active again. Suppliers that were already waiting before 0004 got no task. This patch creates the same task (same text, same finance users, same log entry) for each active unapproved supplier that has no open task. Run once in each company database; safe to re-run.
