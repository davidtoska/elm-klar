# Ledger: build plan

Plan task TB8. Directory `apps/ledger`, port 8801, Go module `klar-ledger`. First written
Mon 14 Dec 2026 at `ccb5eed`; revised the same night after two reviews, against
`elm-klar-auto-b` at `0da9e0c` (track A is merged: `Settings.encodePreferences`,
`Settings.preferencesDecoder`, `Rule.valuesOf`, `website/RECIPES.md` recipe 10 and
`ai/icons.md` are all in the tree; use them directly). Revised a third time after the cross-app review (`INDEX.md`):
section 0 is re-measured at `defc261`, and `Klar.Indicator` and `Klar.Budget`, both in the
tree (`elm.json`, `ai/modules/`), are now used. Read `COMMON.md` and
`KLAR-CAPABILITIES.md` first: this plan follows both and states only what is specific to
Ledger or differs. "COMMON 1.12" means section 1.12 of `COMMON.md`; "CAP 2.9" means section
2.9 of `KLAR-CAPABILITIES.md`.

Slice board (COMMON 3.5: a lane changes only the mark on its own line; details in section 10):

- [x] K1 b583a47e: server onto klar-go (B17 orchestrator: gofmt, vet, go -short ok, build, browser 20/20 alone; L14 lane: server 5881 -> 5093, migration 9 klar_tables with TestMigrationNineKeepsTheAuditTrail, export via Ctx.All; handlers keep c.db/c.say shims over klar.Ctx; changed: sign-out 204, pageSize>200 422, throttle clock step removed; KLAR-GO GAPs: throttle ignores Config.Now, List.From without args, no audit write outside a request; docs not yet updated)
- [x] S1 6899087: SPEC, schema, seed, server with 37 routes and 12 Go tests
- [x] S2 6899087: shell, sign-in, accounts list, journal list, settings
- [x] S2b f3bc9d6: run B3 lane from the old two-line plan: detail pages for accounts, journal entries, customers and invoices (issue, payment, credit note), forms for accounts, customers and journal entries, customers and invoices lists; 4 936 lines added (file table in section 0). Not a slice to take; S3 starts from it.
- [x] S2c ee8e904: run B4 lane from the old plan: dashboard (Stat tiles, line and bar charts), invoice list filters in the address, period close in a ConfirmDialog, audit log page. Not a slice to take; S18, S21 and S22 absorb or replace it.

Core, in this order (22 feature slices):

- [x] S3 e7374be (B12: browser file green alone twice, 4/4 incl. C1; in apps.json) B5 a7b12c4, B6 981ee3f (partial, committed; red for INDEX 5.2: next run finishes it first): harness (server.mjs, browser.test.mjs C1 C3 C4 + Not found), path routes, Context, Copy functions, Api split, four list pages with the query in the address, SignIn/Settings/NotFound/NoAccess pages, Main under 700 lines; B6 lane: Main 593 lines, Api.elm transport only, Copy.Legacy read only by the five S2b pages (new Copy/Reports.elm, Flags.elm), build and klar-lint green; left: browser file not seen green (run 1 C1 passed, C3 failed on a test bug since fixed - C1 leaves Anna signed in; runs 2 and 3: Chromium did not start under load), re-run it alone, then confirm FINDINGS 13-15; B9 lane: browser file run alone 3 times: list pages looped (fromQueryString re-asked the address follow wrote; fixed with ListKit.written, FINDINGS 14), test fixes (visit waits for the path, navigation byRole); run 3: C1, C4, Not found pass, C3 failed only on Form's aria-hidden submit button (checkPage now skips aria-hidden, not re-run: the three-run limit), Copy.Legacy pruned 803 -> 559 lines; left: one browser run to see C3 green. needs: - **B9 orchestrator: 815c6d8 (build, klar-lint); still [~]: one browser run alone to see C3 green.** **B11: 705b671 tests start the server with --seed-scale 25 (full demo seed took >150 s under load; S5 --seed-size replaces the flag; ensureSeed now unused); run 3: C3, C4, Not found green, C1 "Timed out: Page.navigate" on first load. Left: C1 once on a quiet machine, then tick.**
- [x] S4 83def15, f30b683 (B13 L4: eight-user browser loop + Switch demo user case. B12 L4: route table, 5 roles/30 permissions, hashed sessions, throttle, headers, migration 3, demo-session + user menu; orchestrator: go test -short ok 13 s, browser 4/4; left: Done-when "C1 passes for all eight active demo users" is only a Go test (TestPermissionMatrix): add the browser loop, and a case that clicks Switch demo user; invoices.go 714 and server_test.go 710 lines go to S5) Server frame I: route table, permissions, roles, users, sessions. needs: S3
- [x] S5 ccc0e58, f30b683 (B13 L4: writes send Accept-Language (GETs still browser language), stmtTx, oneOf 422 on every enum filter, 51 nb messages + patterns, README/SPEC flags; go test -short ok, browser 7/7. B12 L14: migration 4, idempotency per user + body hash, list.go with 422 on sort/dir/page/pageSize/from/to and bad query, DisallowUnknownFields, nb messages (table keyed by English text in the error writer), --seed-size empty/small/full, --clock, template harness, invoices.go/server_test.go split, --seed-scale removed; 11 Frame II tests pass; orchestrator: go test -short ok 5 s, browser 4/4; left: client Accept-Language from settings, stmtTx, oneOf on each list enum filter (unknown filter values not yet 422), remaining untranslated fail() texts, README/SPEC for the flags) Server frame II: idempotency, lists, messages, seed sizes, test harness. needs: S4
- [x] S6 f30b683, b97999e (B13 L11 finished: density, savePreferences port, Pages.elm (Main 493), elm-test 40, C2 C10 C12, sign-out 415 bug fixed; browser 10/10. Left optional: Accept-Language on GETs.) B13 L4 (partly: migration 5 preferences table, PUT /api/preferences, preferences in GET /api/session and sign-in, client applies at session start and saves on change, TestPreferencesPerUser, browser C9/C10 language case green; left: density on the settings page and in C10, savePreferences port name of COMMON 1.14 (still saveSettings), C2, C12, tests/RouteTest.elm and tests/ApiTest.elm with elm.json test deps, verify runs test:elm) Preferences, settings page, elm-test, common cases C2 C9 C10 C12. needs: S5
- [x] S7 190d7c5 (B14 orchestrator: build, lint, elm-test 43, go -short ok, browser 14/14; not done: saved-view default on entry, view stores no table query, list keeps SegmentedControl+Switch instead of FilterBar) B14 L2 lane: done, all of the left list: Customer page rebuilt (tabs, tiles, bar chart, invoices, statement with date range, timeline, notes in InlineEdit, credit-limit Alert) off Copy.Legacy, CustomerForm on Copy.Customers + LeaveGuard (wired in Main) + MaskedInput + Check.roundTrip, saved views client (SavedViews, GET/PUT /api/views/customers), CSV link through Link.serverFile (marker removed), C6 C7 + S7 customer page browser cases, C3 sweeps five customer addresses, SPEC Patterns, S2b Page/Customer.elm replaced; browser 14/14, elm-test 43, go -short ok; deviation: the list keeps its two own filter controls (no FilterBar), view rule = active + overdue; for the orchestrator to tick after its checks. 347ee8c (orchestrator: go ok, elm-test 40, browser 11/11; left: detail page rebuild with tabs/tiles/chart/statement/timeline/InlineEdit/LeaveGuard, SavedViews client, C6 C7 cases, Patterns, drop Copy.Legacy) B13 L24 lane: server done (migration 6, filters, figures, detail, statement, CSV export, saved views API, org no MOD11 + unique, 7 Go tests), list with filters in the address, form with the new fields, 1 browser case (12/12 green incl. it); left: Customer detail page rebuilt (tabs, tiles, chart, statement, history, InlineEdit) and off Copy.Legacy, form on Copy.Customers/LeaveGuard/Check.roundTrip, saved views client (SavedViews), server CSV link (KLAR GAP), C6/C7 on the customer form, "Patterns" section in SPEC, delete S2b Page/Customer.elm. needs: S6
- [x] S8 82d7bc6 (orchestrator: go -short ok, browser 14/14; 13th VAT code 7 added; old 2050/2080 codes kept) B14 L18 lane: server done (migration 7, 112-account chart in two languages, 13 VAT codes, system_key, period_balances kept by postEntry, toBase fix, ensurePeriod, meta, tree at date, account lines + CSV, 8 Go tests); client unchanged (decoders ignore new fields); go -short ok, browser 14/14; left: nothing known, for the orchestrator to tick. Ledger foundation on the server: chart, VAT codes, period balances. needs: S5
- [x] S9 717e812 (B16 orchestrator: build, elm-test 46, go -short ok, browser 16/16 alone; B16 L5 lane finished B15's dead lane diff: screen 3 tree + detail pane + sparkline, screen 4 account ledger on ServerList with Stat totals and counterparty filter, screen 5 account form with TreeSelect parent, 409 resolver, LeaveGuard, system-account locks on the server, /trend, 3 Go tests, 2 browser cases; left: Page/AccountForm.elm 854 lines > 800, split it in S10; Norwegian Spec labels (HANDOFF-B)) Chart of accounts, account ledger, account form. needs: S7, S8
- [x] S10 02b5982 (B16 orchestrator: build, elm-test 46, go -short ok, browser 17/17 alone; L12 lane: AccountForm split 854 -> 764 (AccountMeta), migration 8 exchange_rates + reversed_by_id, rates seeded per day, /api/rates, /rates/on, journal export.csv, VAT on lines (gross in, net + generated VAT lines, reverse charge), 1500/2400 refused for manual posting, reversal 403 sameUser, list filters, vat.go + 6 vectors, 12 Go tests, Page/JournalEntry replaces Page/Entry; left: 409 vatTermFiled waits for S20, journal row menu and author/number-range controls, reversal as ConfirmDialog, Copy.Legacy unused keys (S12 deletes)) Journal: posting rules, rates, list, entry page, reversal. needs: S9
- [x] S11 700e47b8 (B17 orchestrator: build, elm-test 95, go -short ok, browser 20/20 alone; L6 lane: Page.JournalNew 798 + JournalHeader/Lines/Sums, Ledger.Vat/Balance with 14 vectors in Go and Elm, Mod+Enter/Mod+Shift+Enter/Mod+Shift+L, copy to new, J1 J2; FINDINGS 27-32; KLAR GAP swallowedSave (DataGrid prevents Mod+Enter); left: reversal as ConfirmDialog, 409 vatTermFiled waits for S20) Journal entry grid. needs: S10
- [x] S12 e4f35085 + 1d025f73 (B18 orchestrator: gofmt, vet, go -short 5 s, build, elm-test 103, lint 0 warnings, browser 20/20 + invoices 8/8; left for S13: Page/Invoice.elm 905 lines > 800, split first) B18 L8 lane: partly. Done: migration 10 (company row 1, kid, base_claim/base_settled backfilled, line vat_code/account_id, payments.rate_ppm), issueCore/payCore (invariant 4b, fx base-only line) with VAT per rate group by largest remainder and revenue/VAT lines carrying VAT codes, KID (MOD10), /api/invoices/summary, /export.csv, POST /bulk/issue (ids or query+except), GET /api/company, company in meta, 9 new Go tests (go -short ok), Page/Invoice rewritten off Copy/Invoice (Copy.Legacy deleted, grep empty), KID and VAT code shown, Print button, /print/invoice/:id (customer language, light, no shell, printPage port, print.css), scripts/browser-invoices.test.mjs 4/4 (issue, print, bulk by ids, J4 credit) and browser.test.mjs 20/20, elm-test 96, klar-lint 0 warnings (missing-settings fixed, 9 -> 0). B18 L14 lane: done: four Stat tiles from /summary (own retry), bulk "Issue drafts" on Page/Invoices (Table.selectable + bulkActions, picked ids or all matching with exceptions, ConfirmDialog, per-invoice result alert), Ledger/Actions.elm (availability, Tooltip.wrap on aria-disabled actions, read-only StateMachine lifecycle diagram with no enabled button, 7 elm-test cases), issue ConfirmDialog listing the posting, payment Modal with bank account (server bankAccountId, active 19xx, default 1920, TestPaymentToChosenBankAccount), Copy.Invoices, README/SPEC; browser-invoices.test.mjs 8/8 (actions, payment modal, C4 on invoices, tiles + bulk over all matching minus one), browser.test.mjs 20/20, elm-test 103, go -short ok, klar-lint ok. Left: the number is only known after issue (the confirmation says it is assigned then), seed still posts all VAT to 2700 and per-payment bases (S17), C4 journal case kept in browser.test.mjs (not removed), browser-invoices.test.mjs must be added to apps.json (orchestrator), bank accounts are the chart's 19xx until S14. needs: S10
- [x] S13 750d2512 + 29a1dc99 (B19 orchestrator: gofmt, vet, go -short 5 s, build, elm-test 113, browser 20/20 + invoices 8/8 + editor 6/6; quantity stays whole by plan correction). Earlier: 750d2512 (gofmt, vet, go -short 12 s, build, elm-test 107, browser 20/20 + invoices 8/8 + editor 3/3); LEFT: Page/InvoiceEditor.elm 1001 lines > 800 (split), new-customer Modal, quantity_milli, J11 (Norwegian + dark), seeded lines using products, client/server totals agreement test, Delete draft. B19 L11 lane: done: Page/Invoice 905 -> 748 split (InvoiceParts, InvoiceForms), migration 11 (products, unit/discount_bp/product_id on lines), GET /api/products, seed 30/320 products (own rng), draft create/update with product, discount, account and VAT code rules (sales: product/default only; VAT default 52 outside Norway + warnings; notYours 403 on PUT/DELETE), 5 Go tests, /invoices/new and /:id/edit (InvoiceEditor + InvoiceForm), Api/Products, New invoice on list and customer page, Edit and Copy to new draft on invoice page, browser-editor.test.mjs 3/3 (J3, Sara sees no account/VAT, C6 on draft), elm-test 107 (roundTrip), go -short ok, klar-lint ok, browser.test 20/20, browser-invoices 8/8; left: new-customer Modal, quantity_milli (whole quantities), seeded lines do not use products, J11 (Norwegian and dark) not written, InvoiceEditor.elm 1001 lines > 800, side totals not on Ledger.Vat, delete draft button, browser-editor.test.mjs to apps.json (orchestrator). needs: S12 B19 L21 lane: done: Page/InvoiceEditor 1001 -> 792 lines (split: Ledger/InvoiceTotals pure + Page/InvoiceSide, InvoiceLines, InvoiceForm helpers), totals agree with the server (6 shared vectors: Go TestInvoiceVatPerRateGroupVectors + elm-test InvoiceTotalsTest), J11 (nb + dark, card total = saved gross), Delete draft (Page/InvoiceDelete, ConfirmDialog, DELETE route and Go test existed; browser case incl. Sara refused), new-customer Modal (Page/InvoiceCustomer, Select.creatable; browser case), seeded lines name a product (description, unit; price/VAT/account kept); browser-editor 6/6, browser 20/20, invoices 8/8, elm-test 113, go -short ok, lint ok. Left: seeded prices/accounts do not follow the product (S17), quantity stays whole (plan correction below), Page/Invoice.elm 761 lines, browser-editor.test.mjs to apps.json (orchestrator).
- [x] RA 5055f7a2 (B21 L8: InvoiceEditor 409 on Api.current, reversal ConfirmDialog, default customer view on entry, FINDINGS triage (16 answered), browser-narrow 390 px + nb 2/2; elm-test 113; leftovers moved to RB: S7 view stores the Table query + FilterBar swap (finding 19), S10 journal row menu and author/number filters, browser.test.mjs 832 lines to split; vatTermFiled waits for S20, seed VAT items for S17). B20 orchestrator: 9ca43d3e (build, elm-test 113, browser 20/20 + invoices 8/8 + editor 6/6 alone; ListKit.written gone, Api.current for 409, Remote.map3); LEFT: InvoiceEditor 409 to Api.current, the left items of S7/S10-S13, 390 px + Norwegian sweep, FINDINGS triage. B20 lane: partly (ListKit.written removed, Api.current + withBody at boundary, 409 of account and customer forms read current, map3 in InvoicePrint; build, lint, elm-test 113, browser 20/20 x2 + invoices 8/8; left: S7/S10/S11/S12/S13 "left:" items, route sweep 390 px and nb, InvoiceEditor 409). Repair and catch-up 1. needs: S13
- [x] S14 Bank I: accounts, statements, CSV import. needs: S12. b8921eeb (B22 L8: migration 12 bank tables, csvparse, import routes on App.Upload, Bank + Import + Mapping pages; go -short 6 s, elm-test 115, lint for me; browser 20+8+6+2+3 alone per lane; browser-narrow red in run 36 fixed: C14 left a 500 px window; apps.json browser-bank)
- [x] S15 Bank II: matching engine and reconciliation workbench. needs: S14. 93a11a7c (B22 L17: migration 13 bank_matches, match engine + API, accept-exact batches with undo, Reconcile workbench with j k m 1-5 i u; also unmatch/ignore/restore from S16; go -short 9 s, elm-test 129, lint, build for me; 6 browser files green alone per lane (reconcile flaked once in 6 runs); apps.json browser-reconcile; 100 ms suggestions not timed at full seed)
- [x] e39ad56b S16 Bank III: create entry, split, find, transfers, matched and ignored lines. needs: S15
- [x] 7b3dbbd0 + 620e222a + ba45f9ee (B27: TestSeedFullVolumes 7.2 s / 41.8 MB on a quiet machine with klar-go b5726b07, was 55.5 s; credit_of index, head/detail load split, seed connection cache) (B25: zero/due-yesterday invoices, JE-000240 (240 lines), second deactivated user, VAT-payable check, partial indexes documented; go -short 11 s for me, browser 20/20 + invoices 8/8 + reconcile 3/3 per lane; LEFT: TestSeedFullVolumes 73.5 s / 42.8 MB under 8 lanes vs 15 s: measure on an idle machine, then profile issueCore/matchCore/payCore or apply the plan's cuts) (B23: InvoiceEditor 801->796; small seed through issueCore/matchCore/matchOtherPart/transfer, bank difference 0, 14 open lines, edge customers; LEFT: TestSeedFullVolumes under 15 s/80 MB on a quiet machine, zero/due-yesterday invoices, JE-000240, second deactivated user, partial indexes, VAT-payable check, full-size counts) S17 The seed: volumes, habits, ratios, speed. needs: S13, S16
- [x] ccb29976 (B25 L20: 11 tile routes, one Remote per tile, aged bars open invoices by due range, cash forecast, empty-company state, Sales view; go -short 8 s for me; browser 20/20 + dashboard 4/4, elm-test 135 per lane; old GET /api/reports/dashboard still used by 3 Go tests; small seed shows a negative revenue month in May: check in S17's rest) S18 Dashboard. needs: S17
- [x] 1b0eeced (B25 L26: trial balance, P&L with compare, balance sheet, CSV, print, every amount links to the account ledger for the range; go -short 7 s, browser + dashboard + invoices 32/32 for me; statements 4/4, elm-test 140 per lane; no monthly P&L chart; May's negative revenue is a correct credit note, not a seed fault) S19 Statements with drill-down. needs: S9, S12
- [x] 73d80f32 (B26 L3: seed files and pays earlier terms, /print/vat/:term, Norwegian reasons; go -short 12 s, twelve files 63/63 for me) + 33c9bdd2 (B25 L31: migration 14 vat_returns, terms, return by code from journal lines, filing with settlement entry and term lock (409 vatTermFiled), score-75 payment match, dashboard tile to the term page; go -short 8 s, bank + parts + vat 6/6 for me; browser 20/20, dashboard 4/4, reconcile 3/3, elm-test 143 per lane; LEFT: seed files and pays earlier terms (before closePeriods; seed_s17_test VAT check must skip source vat), /print/vat/:term, Norwegian blocked reasons) S20 VAT return per term. needs: S16, S19
- [x] 73d80f32 (B26 L3 + L11: migration 15, checklist incl. bank identity, approvals due 15th, reject/reopen, dashboard close card, For you link) S21 Period close workspace. needs: S16, S20
- [x] e0958b45 (B26 L25: FilterBar rule in the address for journal + customers, invoice list refresh fix, demo run steps 1-7 found export VAT code and closed-period text; twelve files 65/65 for me; TestSeedFullVolumes still over budget under load) + 73d80f32 (B26 L17 part 1: S10 author/number filters, S7 views keep the table query, browser.test split, filter-refresh bug in Journal/Customers; L25 on the rest) RB Repair and catch-up 2. needs: S21 [B21: absorbs RA leftovers: S7 saved view stores the Table query (SavedViews.withQuery/currentQuery) and the FilterBar swap (finding 19), S10 journal row menu and author/number-range filters, split scripts/browser.test.mjs (832 lines) by area.]
- [x] 73d80f32 (B26 L11: migration 16 role_permissions, users/roles/profile, audit drawer diff + CSV; audit-drawer case race fixed by L17) S22 Administration: audit log, users, roles, profile. needs: S7
- [x] 291bcd05 (B27 L18: migration 18 notifications, /api/changes, notifications routes, permission-gated search, --simulate ticker with a lazy System user; Ledger/Live.elm 10 s poll refreshing dashboard and invoice list; C16 on the cash tile, search-focus case on the invoice list (dashboard has no search field); go -short 11 s, live 3/3 + browser 17/17 alone for me) S23 Live data on the server: ticker, changes, notifications, search. needs: S16, S21
- [x] 892ef38b (B28 L8: palette + search page, shortcuts, bell, Live mark with pause, notifications page, C13 draft kept after 401; Main split into Ledger/Chrome, Content; go -short 9 s, shell 7/7 alone for me) S24 Shell: palette, shortcuts, bell, Live mark. needs: S23

Tail, in this order (taken only while the closing rule below allows):

- [x] 222e71b8 (B29 L6: migration 19 budgets, budget.go, monthBudget, compare=budget in P&L + CSV, Page/Budget with two Budget sheets; go -short 10 s, budget 4/4, statements 4/4, browser 17/17 alone for me; Klar.Budget gaps in FINDINGS) S24b Budget per account (a tail slice, taken first). needs: S9, S19
- [x] 222e71b8 + 185f836d + 3dfecfe6 (B30 L4: filter bar + saved views, default-account Select, ConflictResolver, supplier bills card + history timeline (bills only)) (B29 L6: migration 20 suppliers + journal_lines.supplier_id, suppliers.go with MOD11, seed, list/detail(partial)/form(partial); suppliers 3/3 alone for me; LEFT: filter bar + saved views, default-account Select, ConflictResolver (Alert with Reload stands in), supplier tabs and timeline, bills tab (S26)) S25 Suppliers. needs: S9
- [x] S26 Bills: entry, one-step approval, posting. needs: S25, S10. 185f836d + 3dfecfe6 + 8d9fd637 (kroner only; an approved bill is corrected with Reverse, see FINDINGS)
- [x] S27 Bills: threshold step, "Awaiting my approval" view, payments from the bank. needs: S26, S16. 8d9fd637 (migration 22; T1 and the three locked views in browser-bills)
- [x] S28 Bank rules with RuleBuilder. needs: S16 c179d7a6 (migration 24; T2, order, operators, conflict and roles in browser-rules)
- [x] S29 Aged, reminder run, holds, customer statement print. needs: S12 6e2ac2fe (migration 25; T3, letters, aged drill-down and roles in browser-reminders; the new deadline is on the reminder, not the invoice)
- [x] S30 Credit note wizard, refunds, advances, write-off. needs: S13 afcd880e (migration 26; T4, advance, write-off and roles in browser-credit)
- [x] S31 Products, company settings, exchange rate table. needs: S13 021061a6 (T5, C6 and the roles in browser-setup; the reminder fee came with S29)
- [x] S32 Corrected VAT return. needs: S20 c4e4ec97 (migration 23; T6 in browser-vat; the diff is per code, since the last filing while the term is open)

Depth, from "Discovered" (designed here, small):

- [x] S36 Supplier payment run. needs: S27 0704ffc3 (migration 28; `/bills/pay` and `/bills/pay/:id`: approved bills ticked, day, account, balance against earlier runs, bank file as CSV, cancel while nothing is paid; score 95 for a bill in a run; posts nothing; roles in TestPaymentRunRoles and browser-payruns)

Closing (always run, last):

- [x] S33 Language, dark, density, narrow and keyboard pass. needs: S24 d85f68dc (C3 a second time in Norwegian + dark + compact with a search for English text, J11, J12, focus, in browser-language; C14 and C9 over 42 routes)
- [x] S34 Performance and hardening on the full seed. needs: S33 f6bde2bd + 631e6d73 (migration 27, embed, perf.mjs, TestListBudgets, TestDefaultListsUseIndexes, TestEveryRouteIsHitByATest, coverage 78.6 %; second part: seed 11.0-13.1 s of 15 s in three runs of the test alone, 16-25 s (red) when other builds fill the machine, where the code before took 22-32 s; perf.mjs all within budget; main.js 6.7 MB of 3.5 stays missed, 4.4 MB of it is Klar)
- [x] S35 Measure against the bar and close gaps. needs: S34 c8c85bc9 (J14 in both languages, README tour, deploy and the bar, FINDINGS per gap; two misses with their reason in section 11: seed time, main.js)

Repairs after the closing slices:

- [x] R5 43ede8fb (24 Dec): the statements and the chart of accounts read period balances (120 to 190 ms before, 5 to 9 ms now) and the close tile and aged report are faster; an address of a form (new, edit, credit) says No access to a role that may not save it, where an auditor was given the form and refused at the end; `TestEveryRouteForEveryRole` (165 routes, five roles) and `browser-roles` (every menu item and 48 addresses as each role, no link to a page that is refused); the 404 of favicon.ico
- [x] R6 7335fbed (24 Dec): every main screen read as a picture at 1280 and 390 px. Fixed: the tiles of profit and loss and balance sheet showed a dash in place of the amount whenever a comparison was on (the default); group sums were cut in the statements; the audit log's filters (kind, dates) sent no request, and the kinds lacked bills, suppliers, bank and more; at 390 px the chart of accounts, the invoice editor, the dashboard charts and three choices; a checklist line said twice; seeded bill approvals dated at the bill. Cases in browser-statements, browser-admin, browser-narrow and TestAuditFilterKnowsEveryKind
- [x] R7 (25 Dec): the improved library is used and its workarounds are gone (FINDINGS, "The improved library"); one `KLAR GAP` is left (one action per `Toast`). Fixed: the totals rows of profit and loss and balance sheet, "Unknown value" after a cancelled new customer, undo after a currency change, sessions that outlived a new password.
- [x] Q1 (25 Dec): two testers used the app with every role; 43 of their 44 findings are fixed in the app and one belongs to the library (`Klar.Budget` at 390 px). FINDINGS, "Two testers with every role". Go cases in `server/qa_test.go`, browser cases named `ledger-1-*` and `ledger-2-*`.
- [x] Q2 (25 Dec): the recheck found seven more (`ledger-r-1` to `ledger-r-7`: roles overwritten, imports that could not be resumed, five small ones); all fixed in the app. FINDINGS, "The recheck".
- [x] Q3 (25 Dec): a fresh tester found four (`ledger-f1-1` to `ledger-f1-4`: conflict panels that left fields out, users overwritten, the budget comparison of a part of a month, focus in the split dialog); all fixed in the app. FINDINGS, "The final test".
- [x] Q4 (25 Dec): another fresh tester found four (`ledger-f2-1` to `ledger-f2-4`: empty histories of customers and suppliers, a question before the form was checked, a budget message without its account, English texts of the server in Norwegian); all fixed in the app. FINDINGS, "The second final test".
- [x] Q5 (25 Dec): a third fresh tester found four (`ledger-f3-1` to `ledger-f3-4`): the audit log outside the address, a cut Credit column and JSON in the log are fixed in the app, with the same faults elsewhere; the focused cell under the sticky column of `Klar.Budget` at 390 px belongs to the library and is open (a `todo` case in `browser-budget`). FINDINGS, "The third final test".

Rules for the orchestrator:

- Planned work is 25 slices: 22 core features and 3 closing. That is one above the 16-24
  guidance because S4 and the shell were each split in two on review. RA and RB are the
  planned part of the buffer. The nine tail slices are what the rest of the buffer buys.
- Order is by number. If a slice is blocked, the next one whose "needs" are ticked may run.
- S24b is the first tail slice and stands alone: take it as soon as S24 is ticked and one
  lane-run fits before the closing start. It is the only place where any of the ten
  applications shows `Klar.Budget` (INDEX 2.1).
- S25-S27 are one block: start S25 only when three lane-runs fit before the closing start.
  Otherwise go to S28.
- Closing start: S33 starts as soon as S24 is ticked and no tail slice fits, and no later
  than Sat 19 Dec 12:00 local (INDEX 5.4). Tail slices not started by then stay `[ ]`. That
  start holds only if S24 is ticked by Fri 18 Dec 22:00, the Friday checkpoint of INDEX 5.3.
  S3-S24 with RA and RB are 24 slices, so Ledger needs a lane in six runs a day from Monday
  to Thursday; five more on Friday then leave five runs for second attempts. When the ticked
  core slices fall behind six a day, the orchestrator gives Ledger its lane before an
  application that is ahead. If S24 is not ticked by Fri 18 Dec 22:00, apply the cut order
  of section 12 to the open core slices.
- Every slice leaves a whole product: the navigation holds only screens that are built, and
  a slice builds only the actions whose target exists (section 10 lists the links later
  slices add to earlier screens).

---

## 0. State today

Committed in `apps/ledger`, measured with `wc -l` at `defc261`. The last commit that touched
the directory is `f3bc9d6` (run B3, 14 Dec 02:44) and the directory has no uncommitted
change.

- Go: 4 206 lines in 14 files, of which tests 795: `server_test.go` 705 (12 functions) and
  `screens_test.go` 90 (`TestDetailScreenContracts`, added by S2b). Files over COMMON's 600
  limit: `invoices.go` 714, `server_test.go` 705. S2b changed no handler.
- Elm: 6 077 lines in 11 modules (1 621 in 4 modules before S2b):

  | File | Lines | Holds | What becomes of it |
  |---|---|---|---|
  | `src/Main.elm` | 947 | flags, session, shell, the sign-in form, the settings page, dispatch to pages | S3 splits it (over the 800 limit) |
  | `src/Page/Invoice.elm` | 725 | invoice detail: lines, payments, issue, register payment, credit note | kept as `partial`; S12 replaces it |
  | `src/Page/Account.elm` | 711 | account detail and the create/edit form with `ConflictResolver` | kept as `partial`; S9 replaces it |
  | `src/Copy.elm` | 683 | a `Key` union and `text` | S3 moves it to `Copy/Legacy.elm`; S12 deletes it |
  | `src/Api.elm` | 678 | transport and every domain type, decoder and request | S3 splits it into `Api.elm` and `Api/<Area>.elm` |
  | `src/Page/Customer.elm` | 631 | customer detail and the create/edit form with `ConflictResolver` | kept as `partial`; S7 replaces it |
  | `src/Page/EntryForm.elm` | 441 | new journal entry as a `Form` with `Spec.rows` (at least two lines) | kept; S11 replaces it |
  | `src/Page/Lists.elm` | 438 | four `ServerList` tables in one module: accounts, journal, customers, invoices | S3 splits it into four page modules |
  | `src/Page/Entry.elm` | 340 | journal entry detail with reversal and a `Timeline` of the audit rows | kept as `partial`; S10 replaces it |
  | `src/Ui.elm` | 289 | view helpers the pages share | kept |
  | `src/Route.elm` | 194 | 20 routes read from the fragment (`#/journal`), `href`, `toString`, `section`, `all` | S3 rewrites it for path routes |

- Screens that exist (13): sign-in; accounts list, account detail, account form; journal
  list, journal entry detail, new journal entry; customers list, customer detail, customer
  form; invoices list (no filters), invoice detail with issue, register payment and credit
  in full; settings (language, mode). Dashboard, reconciliation, periods, reports and audit
  are navigation entries without a page; S3 removes those entries until their slice builds
  them (COMMON 2.4). No form has a leave guard (FINDINGS 11), and the summary of a form with
  rows is English only (FINDINGS 7).
- Klar modules imported today: 41, among them `ServerList`, `Table`, `Form` with
  `Form.Spec`, `Form.Layout` and `Form.Submission`, `ConflictResolver`, `Timeline`,
  `DescriptionList`, `Money`, `DatePicker`, `Select`.
- Server: 37 routes registered directly on the mux with four permissions (`read`, `post`,
  `approve`, `audit`) and three roles behind a column `CHECK` on `users.role`; `salt` and
  `hash` are plain columns. Two migrations. Works today: accounts with a tree and a 409 on
  `revision`; journal posting with per-field 422 and base-currency amounts; reversal;
  customers; invoice draft, issue, full credit note, payment (not above the outstanding
  amount); a one-step bank match to one invoice in the same currency; period close
  request/approve/reject; dashboard, VAT, aged receivables and trial balance endpoints;
  audit list; global search. `issueInvoice` and `registerPayment` take `*Ctx`; `toBase`
  (`journal.go` line 54) rounds wrongly for negative amounts. Flags: `--host`, `--port`,
  `--db`, `--public`, `--demo`; no `--seed-size`, no `--clock`.
- Seed: `seedDemo(store, today, scale)`, deterministic (`rand.NewSource(20260101)`,
  math/rand v1), 43 accounts, 27 periods, 150 customers in six currencies, about 2 600
  invoices, about 9 500 entries with 20 000+ lines. Each Go test seeds its own database
  (`newHarness`), and `npm test` runs `go test` without `-short`.
- Tests: Go only, 13 functions. No browser file, no elm-test; `scripts/` holds only
  `run.mjs`. `apps/testkit` does not exist; `scripts/lib/browser.mjs` exports only
  `browser()`.
- `FINDINGS.md` has 12 entries about Klar (1-11 and 2b); later slices append, and S35
  confirms or strikes each.
- The unattended job: nothing of Ledger is in progress. The next Ledger lane takes S3, which
  starts from the file table above.

What happens to the existing `SPEC.md`:

- Kept: base currency NOK, integer minor units, the double-entry rules, issue posts
  receivables/revenue/VAT, close needs a second person, the six journeys (extended below).
- Changed: 3 roles become 5 with 30 named permissions; 18 screens become 30 in the core
  and 44 with the tail; the VAT report is computed from journal lines by VAT code, not from
  invoice lines; a bank line may be matched to several invoices, split, or linked to an
  entry that already exists; `revision` becomes `version`; line field errors are 0-based
  (`lines.0.debit`); fragment routes become path routes; `/api/me` becomes `/api/session`.
- Dropped from the first version of this plan after review: a posted year-end closing
  entry, the lock date, late interest, an editable exchange-rate grid, recurring entries,
  currency revaluation and the calendar of postings (the last three are under "Discovered").
- Added: a product catalogue, bank statement import, the reconciliation workbench, VAT
  terms with filing, administration; in the tail: a budget per account, suppliers and bills, bank rules,
  reminders, the credit note wizard, corrected VAT returns.

S2b added one "Built so far" paragraph to `SPEC.md` and changed nothing else in it. S3
rewrites `SPEC.md` from this plan (COMMON 3.4). The plan stays the source for slices;
SPEC is what is built.

---

Reconciled in run B5 (14 Dec): run B4 committed ee8e904 after `defc261`, from the old plan: a dashboard with Stat tiles and line and bar charts, invoice list filters kept in the address, a period close action in a ConfirmDialog and an audit log page (Ledger then 4 344 Go / 7 675 Elm lines). S18 (dashboard), S21 (period close workspace) and S22 (audit) must absorb or replace these pages; S12 keeps the invoice filters only if they follow the list contract of S5.

## 1. Product

Ledger is the accounting and invoicing system of one company: sales invoices and credit
notes from a product catalogue, a bank feed that is reconciled against them, a general
ledger with manual journal entries, the Norwegian VAT return per two-month term, monthly
period close with a second approver, and the three statements (trial balance, profit and
loss, balance sheet) with drill-down to the voucher. The tail adds supplier bills with
approval, bank rules, reminders and a budget per account. The seed holds **Fjordvik Handel AS**, a fictional
Bergen wholesaler of marine equipment with a service department: about 1 200 customers in
Norway, Sweden, Denmark, Germany, the UK and the US, 320 products, six currencies, 24
months of history relative to today, three bank accounts in NOK. All data is synthetic.
Northstar's first seed used the same company name with other facts. Ledger keeps the name
and Northstar renames its company (INDEX section 1), so no other application's data is
expected to agree with these figures.

Measured against Xero, Fiken, Tripletex and QuickBooks Online. What those do well and
Ledger must also do:

1. The books always balance and the user can see that they do: every report shows its
   check figure, and every number opens the lines behind it.
2. Bank reconciliation is the daily work surface: lines arrive, exact reference (KID)
   matches are accepted in one batch, the rest take one or two keys, and a payment that is
   already in the ledger is linked, not booked twice.
3. An issued invoice cannot be edited; it is corrected by a credit note. Invoice and
   voucher numbers are sequential without gaps.
4. Invoice lines come from products that carry price, revenue account and VAT code; the
   VAT code follows the customer's country. A sales user never picks an account.
5. VAT follows codes on the lines, so the return is a view of the ledger and reconciles
   to the VAT accounts.
6. Closed periods are locked; reopening is an explicit, audited act by a named person.
7. Fast keyboard entry of vouchers, with paste from a spreadsheet.
8. Foreign-currency documents carry their rate; the gain or loss on settlement is posted
   by the system, not by the user.
9. (Tail, S29) Overdue receivables are worked in bulk, not one invoice at a time.
10. (Tail, S24b) Actuals are read against a budget per account, inside the profit and
    loss statement and not in a separate report.

Five-minute demo script. S35 turns it into `scripts/browser-demo.test.mjs` and into the
README's guided tour. The seed (3.5) holds exactly the records each step names.

1. Sign in as Anna Berg (accountant). The dashboard shows cash, receivables with the
   overdue part, VAT payable for the open term, "14 bank lines to reconcile" and an
   eight-week cash forecast.
2. Press `g b`: the reconciliation workbench. Press "Accept 9 exact matches": a
   confirmation names the count and the sum; the counter falls to 5. The oldest line left
   is "Bank charges" from last month; leave it for step 7 and press `j`. The next line
   pays two invoices of one customer: the suggestion lists both; press `m`. The next is
   Telenor: press `c`, account 6900, VAT code 1, save (with S28 built: a bank rule proposes
   it; press `m`). The next equals a payment registered by hand yesterday: the suggestion
   says "Already in the ledger"; `m` links it and posts nothing.
3. Press `g j`, then `n`: a new journal entry. Open "Example to paste", copy, paste six
   lines into the grid, choose EUR, see debit, credit and difference; "Balance on last
   line" fills the difference; `Mod+Enter` saves. The entry page shows NOK beside EUR.
4. Create an invoice for the German customer `K-000007` in EUR: pick two products, the VAT
   code is 52 with the hint "Export, zero-rated", add a discount, issue it (number and KID
   appear), open the print view: it is in English because the customer's language is.
5. Reports, profit and loss, this year against last year: click "Sales of goods", land in
   the account ledger for the period, click a line, land on the invoice that posted it.
   (With S24b built: first switch the comparison to Budget and read the variance per
   account.)
6. VAT: open the last ended term, see the return by code with basis and tax and the
   reconciliation box at 0, click code 3, see the lines.
7. Periods: open last month, the checklist is green except one unreconciled bank line
   ("Bank charges"); follow its link, press `c` to 7770, come back, request close. Sign in
   as Kari Hansen (controller): approve. Try to post into the closed month: refused with a
   message that names the period.
8. Switch to Norwegian and dark in settings; the invoice print stays light and English.

---

## 2. Roles and permissions

Roles are a set of named permissions (COMMON 1.6). Five roles, nine demo users (passwords
follow `ledger-<role>-<n>`; all on the sign-in page with `--demo`):

| User | Email | Role |
|---|---|---|
| Ingrid Solheim | ingrid.admin@ledger.example | admin |
| Henrik Aas | henrik.admin@ledger.example | admin |
| Kari Hansen | kari.controller@ledger.example | controller |
| Jonas Lie | jonas.controller@ledger.example | controller |
| Anna Berg | anna.accountant@ledger.example | accountant |
| Ola Nilsen | ola.accountant@ledger.example | accountant |
| Sara Dahl | sara.sales@ledger.example | sales |
| Vera Lund | vera.auditor@ledger.example | auditor (read-only) |
| Rolf Moen | rolf.former@ledger.example | accountant, deactivated |

Also seeded without a password: "System" (the ticker's actor) and 20 former employees who
appear as authors in history.

Thirty permissions. All are declared in S4 (the Go map), also those whose routes arrive in
the tail, so the matrix never changes shape.

| Permission | admin | controller | accountant | sales | auditor |
|---|---|---|---|---|---|
| `ledger.read` (accounts, journal, reports, periods, VAT) | x | x | x | - | x |
| `customer.read`, `invoice.read` (also products) | x | x | x | x | x |
| `supplier.read`, `bill.read`, `bank.read` | x | x | x | - | x |
| `account.manage` (tail, S24b: also saves the budget) | x | x | x | - | - |
| `journal.post` | x | x | x | - | - |
| `journal.reverse` | x | x | - | - | - |
| `customer.manage` | x | x | x | x | - |
| `product.manage` | x | x | x | - | - |
| `invoice.draft`, `invoice.issue` | x | x | x | x | - |
| `invoice.credit` | x | x | x | - | - |
| `payment.register` | x | x | x | - | - |
| `reminder.send` | x | x | x | x | - |
| `supplier.manage`, `bill.enter` | x | x | x | - | - |
| `bill.approve` | x | x | - | - | - |
| `bank.import`, `bank.reconcile` | x | x | x | - | - |
| `bankrule.manage` | x | x | x | - | - |
| `period.requestClose` | x | x | x | - | - |
| `period.approve` | x | x | - | - | - |
| `period.reopen` | x | - | - | - | - |
| `vat.file` | x | x | - | - | - |
| `audit.read` | x | x | - | - | x |
| `user.manage`, `company.manage`, `role.manage` | x | - | - | - | - |

A CSV export needs the read permission of its list (COMMON 1.18); there is no export
permission.

Per-record rules, checked in the handler (COMMON 1.6):

- Four eyes: a period close is approved by someone other than the requester; a bill by
  someone other than the person who entered it; a reversal of a manual entry by someone
  other than its author unless the user is admin. Violation: 403 `sameUser` with a message.
- Approval pools are fixed by role, not by permission, so editing the role matrix cannot
  empty a pool by accident. Period close, step "Controller": the active users with role
  controller or admin, except the requester; quorum any. Bills (tail): step 1 is the same
  pool except the author; step 2, when the gross in NOK at the bill's rate is at or above
  `company.bill_approval_threshold`, is the active admins except the author and whoever
  decided step 1. The seats are written to `period_approvals` / `bill_approvals` at the
  request. If a pool is empty then, the server answers 409 `noApprover` with a message
  that names the role, and nothing changes. Two admins are seeded so step 2 always has a
  seat.
- A `sales` user edits, deletes and issues only draft invoices they created; another
  user's draft is readable, and a write is 403 `notYours`.
- A user cannot deactivate themselves or remove their own `user.manage`; the last active
  admin cannot be deactivated (409 `lastAdmin`).

Enforcement: `s.read(permission, h)` / `s.write(permission, h)` from the route table; the
permission set of each role is read from `role_permissions` (S22; until then the Go map)
and cached on the `Server`, reloaded in the same transaction that changes it. What a
forbidden user sees: the navigation entry is not built; a direct address shows the No
access page naming the permission (`StatusPage.view` with `StatusPage.forbidden`, inside
the shell); a button the role lacks is absent when the whole action is out of scope, or
`Button.ariaDisabled` with a `Tooltip` naming the permission when the user can see the
record (for example "Approve" for an accountant); the API answers 403 `forbidden`.

---

## 3. Domain model

Conventions: every amount is integer minor units (`INTEGER`) with a currency code beside
it; only two-decimal currencies are allowed (NOK, SEK, DKK, EUR, USD, GBP; `validCurrency`
refuses the rest). Base currency is NOK. A rate is `rate_ppm`: NOK per one unit, in
millionths (11 650 000 = 11.65). `toBase(amount, rate)` rounds half away from zero: take
the sign off, compute `(abs*rate_ppm + 500 000) / 1 000 000`, put the sign back (S8 fixes
the existing function, which truncates negative amounts toward zero; amounts are negative
for refunds, signed bank lines and reversals). Accounting dates are `YYYY-MM-DD` without a
zone. Moments are stored as UTC RFC 3339 and sent in JSON as Unix milliseconds (CAP 2.8).
"Today" is the date in Europe/Oslo of `c.now()` (`time.LoadLocation` with
`import _ "time/tzdata"`); `c.now()` is the wall clock, or under `--clock` (section 6) the
given instant plus the time the process has run. `GET /api/session` returns the zone's offset changes for five
years so the client builds `Time.customZone` (CAP 1.2). The fiscal year is the calendar year.

Migrations 1 and 2 are committed and never edited. Each slice appends one migration. Rules
for every migration (a database that already exists is never reset, COMMON 1.3, and the
seed does nothing when users exist):

- A column that refers to a table of a later slice is added by that later slice. No
  `REFERENCES` to a table that does not exist yet (`foreign_keys(1)` refuses the insert).
- Reference data is inserted by the migration that creates its table, with `INSERT OR
  IGNORE`: VAT codes, the system accounts missing from the old 43-account chart with their
  `system_key`, company row 1, the three bank accounts, `role_permissions`. The seed
  inserts them the same way, so a fresh and a migrated database agree.
- Backfills are spelled in the slice (section 10). No table is rebuilt: columns are added,
  renamed or dropped with `ALTER TABLE`.
- One Go test grows with every slice: `TestMigrateFromVersion2ThenEveryListAnswers200`
  loads `server/testdata/v2.sql` (a small database at schema version 2 with rows in every
  table, written once in S4), migrates, and as admin GETs every list and report route in
  the route table expecting 200.

### 3.1 Tables

The end state, with the slice that adds each part. Tail slices are S24b and S25-S32.

| Table | Key columns (new parts name their slice) | Indexes that matter |
|---|---|---|
| `users` | id, email UNIQUE, name, role (S4: no CHECK; validated in Go), password (`pbkdf2$...`, S4), active, version, created_at, last_login_at (S4) | email |
| `sessions` | token_hash PK, user_id, created_at, expires_at (S4: dropped and recreated; it holds no data worth keeping) | user_id |
| `preferences` | user_id PK, json (S6) | - |
| `role_permissions` | role, permission, PK(role, permission) (S22, filled by the migration from the S4 map) | - |
| `company` | id=1, name, org_no, vat_registered, address, postal_code, city, bank_account_no, iban, invoice_terms_days, version (S12); bill_approval_threshold (S27); reminder_fee, reminder_fee_max (S29) | - |
| `accounts` | id, code UNIQUE, name, name_nb (S8), kind, parent_id, postable, active, vat_code (S8, default code for new lines), system_key (S8, UNIQUE where not empty), version | parent_id; code |
| `vat_codes` | code PK, name, name_nb, rate_bp, direction (`output`, `input`, `reverse`, `none`), account_id, reverse_account_id, return_group (`sales`, `purchases`, `reverse`), active (S8) | - |
| `periods` | id, label UNIQUE (`2026-11`), start_date, end_date, status (`open`, `closing`, `closed`), fiscal_year (S8), requested_by, requested_at, closed_by, closed_at, note, close_snapshot, reopened_count, version (S21) | start_date |
| `period_approvals` | id, period_id, round, step, approver_id, decision (`pending`, `approved`, `rejected`), decided_at, comment (S21). This table is the record; `requested_by`, `closed_by` on `periods` are kept in step in the same transaction | period_id |
| `period_balances` | account_id, period_id, debit, credit (base), PK(account_id, period_id) (S8; filled by the migration with `INSERT ... SELECT`, kept by `postEntry`) | PK; period_id |
| `exchange_rates` | currency, rate_date, rate_ppm, source (`seed`, `simulated`), PK(currency, rate_date) (S10). Rates are synthetic; no outside service | PK |
| `journal_entries` | id, number UNIQUE (`JE-000123`, taken inside the posting transaction, no gap), entry_date, period_id, memo, currency, rate_ppm, total, base_total, line_count, status (`posted`, `reversed`), source (`manual`, `opening`, `invoice`, `credit_note`, `payment`, `bank`, `vat`, and in the tail `bill`, `bill_payment`, `reminder`, `writeoff`), source_id, reverses_id, reversed_by_id (S10), created_by, created_at | (entry_date, id); period_id; (source, source_id); number |
| `journal_lines` | id, entry_id, line_no, account_id, debit, credit, base_debit, base_credit, memo, entry_date (S8, copied from the entry), vat_code (S8), vat_base (S8: on a VAT line, the base-currency amount the tax was computed on), generated (S8: 1 for lines the server added), customer_id (S8), supplier_id (S25) | entry_id; (account_id, entry_date, id); (vat_code, entry_date) WHERE vat_code<>''; customer_id WHERE customer_id IS NOT NULL; supplier_id likewise |
| `customers` | id, number UNIQUE (`K-000123`), name, email, org_no, address, postal_code, city, contact_name, phone, country, currency, language (`nb`, `en`; default `nb` for NO, else `en`), vat_no, payment_days, credit_limit, notes, active, version, created_at (new columns S7) | name; number |
| `products` | id, sku UNIQUE, name, name_nb, unit, unit_price (NOK), account_id (revenue), vat_code, kind (`goods`, `service`), active, version (S13) | sku; name |
| `invoices` | id, number UNIQUE (NULL while draft), kind (`invoice`, `credit_note`), customer_id, issue_date, due_date, currency, rate_ppm, status (`draft`, `issued`, `paid`, `credited`; S30 adds `written_off`), net, vat, gross, paid_amount, credited_amount, base_claim, base_settled (S12, see invariant 4), credit_of, entry_id, kid, reference, our_ref, sent_at (S12), fees, reminder_level, last_reminder_at, hold_until, hold_reason (S29), note, version, created_by, created_at, updated_at | customer_id; (issue_date, id); (status, due_date); number; kid; gross |
| `invoice_lines` | id, invoice_id, line_no, description, quantity (kept), quantity_milli (S13: thousandths, backfilled quantity*1000), unit, discount_bp, product_id (S13), unit_price, account_id, vat_code (S12; backfilled from vat_bp: 2500 to `3`, 1500 to `31`, 1200 to `33`, 0 to `5`), vat_bp, net, vat, credits_line_id (S30: the invoice line a credit-note line credits) | invoice_id; credits_line_id |
| `payments` | id, invoice_id, pay_date, amount (negative = refund, S30), currency, rate_ppm, bank_txn_id (legacy), entry_id, reversed_entry_id (S15: set when a match is undone; rows are never deleted; `paid_amount` sums rows where it is NULL), created_by, created_at | invoice_id |
| `bank_accounts` | id, name, account_id (ledger account 1920, 1930, 1950), bank_account_no, iban, currency (NOK only), opening_balance, opening_date, active (S14) | - |
| `bank_transactions` | id, txn_date, description, reference, amount (signed), currency, payment_id (legacy, unused after S15), bank_account_id, import_id, kid, counterparty, counterparty_account, fingerprint, status (`open`, `matched`, `ignored`), matched_at, matched_by, version (S14; backfill: bank_account_id = the 1920 account, fingerprint = `'legacy-'||id`, status `matched` where payment_id is set) | (bank_account_id, status, txn_date, id); (txn_date, id); UNIQUE(bank_account_id, fingerprint); kid; amount |
| `bank_imports` | id, bank_account_id, filename, encoding, uploaded_by, uploaded_at, status (`staged`, `committed`, `discarded`), mapping_json, row_count, new_count, duplicate_count, error_count, exact_count, from_date, to_date (S14) | (bank_account_id, uploaded_at) |
| `bank_import_rows` | id, import_id, row_no, raw, txn_date, amount, text, reference, kid, counterparty, problem, duplicate, fingerprint (S14) | import_id |
| `bank_matches` | id, bank_txn_id, batch_id, kind (`payment`, `existing`, `entry`, `transfer`; S27 adds `bill_payment`), payment_id, entry_id, amount, created_by, created_at (S15); bill_payment_id (S27) | bank_txn_id; batch_id; entry_id |
| `vat_returns` | id, term (`2026-T5`) UNIQUE, from_date, to_date, due_date, status (`open`, `filed`), filed_by, filed_at, entry_id, payable, paid_entry_id, snapshot_json, version (S20; a row is created the first time a term is filed); revision (S32) | from_date |
| `vat_return_versions` | id, vat_return_id, revision, snapshot_json, entry_id, filed_by, filed_at, reason (S32) | vat_return_id |
| `saved_views` | user_id, list, json (`SavedViews.encode`), updated_at, PK(user_id, list) (S7) | PK |
| `notifications` | id, user_id, at, kind, title_code, params_json, entity, entity_id, read_at, dismissed_at (S23) | (user_id, read_at, id) |
| `budgets`, `budget_lines` | budgets: fiscal_year PK, version, updated_by, updated_at. Lines: fiscal_year, account_id, q1, q2, q3, q4 (NOK minor units, signed), PK(fiscal_year, account_id) (S24b) | PK |
| `suppliers` | id, number UNIQUE (`L-000123`), name, org_no, email, address, postal_code, city, country, currency, bank_account_no, iban, payment_days, default_account_id, default_vat_code, active, version, created_at (S25) | name; number |
| `bills`, `bill_lines` | bills: id, number UNIQUE (`B-000123`, at entry, no gap), supplier_id, supplier_invoice_no, kid, bill_date, due_date, currency, rate_ppm, status (`draft`, `awaiting`, `approved`, `rejected`, `paid`, `void`), net, vat, gross, paid_amount, base_claim, base_settled, entry_id, note, requested_by, requested_at, version, created_by, created_at, updated_at; UNIQUE(supplier_id, supplier_invoice_no). Lines: id, bill_id, line_no, description, account_id, vat_code, net, vat (S26) | supplier_id; (status, due_date); (bill_date, id); bill_id |
| `bill_approvals` | id, bill_id, step, approver_id, decision, decided_at, comment (S26: one step; S27: two) | bill_id; (approver_id, decision) |
| `bill_payments` | id, bill_id, pay_date, amount, currency, rate_ppm, entry_id, reversed_entry_id, created_by, created_at (S27) | bill_id |
| `bank_rules` | id, name, priority, active, direction (`in`, `out`, `any`), rule_json (`Rule.encode` of the settled rule, verbatim), account_id, vat_code, memo_template, auto_apply, hit_count, last_hit_at, version (S28) | (active, priority) |
| `reminders`, `reminder_runs` | reminders: id, invoice_id, run_id, level (1, 2, 3 = collection notice), sent_at, sent_by, fee, entry_id, cancelled_entry_id, new_due_date. Runs: id, created_by, created_at, count, total_fee (S29) | invoice_id; run_id |
| `counters`, `idempotency` (S5: recreated per COMMON 1.8), `audit_log` (S5: + summary, idempotency_key), `schema_migrations` | as COMMON | as COMMON |

`system_key` names the accounts the server posts to, so no handler looks an account up by
code: `ar` 1500, `ap` 2400, `bank` 1920, `vat_settlement` 2740, `fx_gain` 8060, `fx_loss`
8160, `rounding` 7745, `bad_debt` 7830, `customer_advance` 2900, `bank_fees` 7770,
`reminder_income` 3950, `suspense` 1999. A system account cannot be deactivated or made a
header (409 `systemAccount`). Share capital (2000) and retained earnings (2050) are plain
equity accounts; nothing posts to them but the opening entry.

VAT codes (the numbers follow the Norwegian standard tax code list; rate, direction, VAT
account): `0` none; `3` output 25 % (2700); `31` output 15 % (2702); `33` output 12 %
(2703); `5` zero-rated domestic; `52` export of goods and services, 0 %; `6` outside the
VAT act; `1` input 25 % (2710); `11` input 15 % (2712); `13` input 12 % (2713); `81`
import of goods, reverse charge 25 %, and `86` services bought abroad, reverse charge 25 %
(both post input VAT on 2710 and output VAT on 2720 with the same amount, net zero). The
chart is extended in S8 to about 110 accounts numbered in the NS 4102 pattern, each with
an English and a Norwegian name.

### 3.2 Invariants (each has a Go test in section 9)

1. Every entry balances twice: sum(debit) = sum(credit) in the entry currency and
   sum(base_debit) = sum(base_credit) in NOK. A line has one side above zero, or both
   zero with a base amount (a base-only line: exchange difference, rounding).
2. Entries and their lines are never updated or deleted. A correction is a reversal (a
   mirror entry dated on or after the original, in an open period) or a new entry.
3. `period_balances` equals the sum of `journal_lines` per account and period, always.
4. Control accounts tie out, by three rules:
   a. `POST /api/journal` refuses a line on an account whose `system_key` is `ar` or `ap`:
      422 on `lines.N.account`, "Use an invoice, a credit note or a bill". Only the
      document cores post there, always with `customer_id` (or `supplier_id`).
   b. Each invoice stores `base_claim` (the NOK value posted to receivables at issue, plus
      fees) and `base_settled`. A settlement (payment, credit note, write-off) releases
      `toBase(settled_after, rate) - toBase(settled_before, rate)` where settled =
      paid_amount + credited_amount in the invoice currency, and when the invoice becomes
      fully settled it releases `base_claim - base_settled` exactly. So the balance of
      `ar` = sum over issued invoices of `base_claim - base_settled`, to the øre, also for
      foreign invoices paid in parts. Bills and `ap` likewise.
   c. The bank identity, per bank account: ledger balance of its account = opening
      balance + sum of matched bank lines + sum of ledger lines on the account that no
      `bank_matches` row links (shown on the bank card as "In ledger, not on statement").
      A match either posts the line's amount to the bank account or links an existing
      ledger line of the same amount (kind `existing`); it never does both.
5. Numbers are sequential with no gap and are taken inside the transaction that uses
   them: invoice and credit note numbers at issue, journal numbers at posting, bill
   numbers at entry.
6. An issued invoice's lines and amounts never change. `outstanding = gross + fees -
   credited_amount - paid_amount`; status is `paid` when outstanding = 0 and paid_amount
   > 0, `credited` when credited_amount = gross, else `issued`. Overdue, partly paid and
   "to refund" (outstanding < 0) are derived and never stored.
7. No posting into a period that is `closing` or `closed` (409 `periodClosed`; the message
   names the period), and no posting with a VAT code dated in a filed VAT term (409
   `vatTermFiled`). A date without a period gets one: `ensurePeriod` creates the month as
   `open` inside the posting transaction, and at server start for today and next month.
8. A bank line is `matched` exactly when its `bank_matches` amounts sum to its amount.
9. VAT: for each code, tax in the return = sum of generated VAT lines carrying that code
   in the term; the return's total equals the movement on the VAT accounts in the term,
   where both sides leave out entries with source `vat` (the settlements).

### 3.3 State machines

- Invoice: `draft` -> `issued` (issue) -> `paid` (payments reach outstanding 0) or
  `credited` (credit notes reach gross). `draft` -> deleted. `paid` -> `issued` only by a
  refund or by unmatching a bank line. Nothing leaves `credited`. S30 adds `issued` ->
  `written_off` (terminal).
- Period: `open` -> `closing` (request; checklist must pass; all earlier periods closed)
  -> `closed` (approval) or back to `open` (rejection, with a comment). `closed` -> `open`
  (reopen: admin, reason required, only if no later period is closed).
- VAT term: `open` -> `filed` (posts the settlement entry). In the core there is no way
  back and the page says that a correction needs S32; S32 adds `filed` -> `open` (reopen
  for correction, `vat.file`, typed reason) and a new filing as revision n+1.
- Bank line: `open` -> `matched` (match) -> `open` (unmatch: reverses what the match
  posted, or removes the link of kind `existing`; refused when the posted entry is in a
  closed period); `open` <-> `ignored`.
- Bill (tail): `draft` -> `awaiting` (submit) -> `approved` (all steps approved; posts the
  entry) or `rejected` -> `draft` (edit and resubmit); `approved` -> `paid`; `draft` or
  `rejected` -> `void`. An approved bill is corrected by a supplier credit (a bill with
  negative lines), not edited.

### 3.4 Arithmetic rules (same in Go and Elm, with shared test vectors)

- Line net = round(quantity_milli * unit_price / 1000) less discount, half away from zero.
- VAT is computed per VAT code on the sum of the line nets of that code and then spread
  over the lines by largest remainder, so the invoice total is what the customer
  recomputes. (S1 rounds per line; S12 changes it and keeps old rows as stored.)
- A journal line entered gross with a VAT code is split by the server: net = round(gross
  * 10000 / (10000 + rate_bp)), tax = gross - net, and a generated line posts the tax.
- Settlement in a foreign currency: the receivable leaves by invariant 4b, the bank
  arrives at the payment's rate, the difference is a base-only line on `fx_gain` or
  `fx_loss`.
- KID = customer number (6 digits) + invoice sequence (7 digits) + MOD10 check digit.
  Organisation numbers (MOD11, weights 3 2 7 6 5 4 3 2) and bank account numbers (MOD11)
  in the seed are generated valid, because `Klar.MaskedInput` verifies check digits.
- Elm: `Ledger.Vat` and `Ledger.Balance` use only `Klar.Money` (`Money.convert
  { numerator = ratePpm, denominator = 1000000 } Money.nok`, `Money.fraction 10000 (10000 +
  rateBp)`, `Money.allocate` for the largest-remainder spread, `Money.sum`), never `//`,
  `*` or `toFloat` on an amount: Elm's `//` wraps above 2 147 483 647 minor units. A
  `Money` `Err` is shown as "Amount too large". Go uses `int64`.
- The fourteen shared vectors (`server/testdata/vat_vectors.json`, copied by hand into
  `tests/VatTest.elm`): twelve ordinary cases, plus 25 000 000.00 NOK gross at 25 %, and
  9 000 000.00 EUR at 11.65. Go adds vectors with negative amounts for `toBase`.

### 3.5 Seed

`seedDemo(store, today, size)` with `emptySeed`, `smallSeed` and `fullSeed`;
`rand.New(rand.NewPCG(20260101, 7))`. `--seed-size empty` is a deviation from COMMON 1.2
(which names two sizes): it holds users, company, chart, VAT codes, bank accounts and the
periods of this fiscal year, nothing else, so the empty states can be seen in a browser.
Files: `seed.go` (driver, users, company), `seed_chart.go`, `seed_sales.go`,
`seed_bank.go`, `seed_costs.go`, `seed_names.go`; the tail adds `seed_purchases.go`.

How it stays fast and honest:

- Every document is posted through the same cores the handlers call. Each slice that
  builds a document flow extracts its core as `func xCore(db DB, actor User, now
  time.Time, ...)` and leaves the handler a thin wrapper (S12: `issueCore`, `payCore`,
  `creditCore`; S15: `matchCore`; S20: `fileVatCore`; S21: `closeCore`). The seed and the
  ticker call only cores, so the seed cannot hold a state the rules forbid.
- `type stmtTx struct { tx *sql.Tx; cache map[string]*sql.Stmt }` implements `DB` and
  prepares each statement text once. `seedDemo` and `simulateStep` run on it.
- Test harness (S5): the small seed is built once per test process into a temp file
  (`sync.Once`) and copied per test; the full-seed tests share one full database the same
  way. `-short` skips the full seed.

| Table | small | full |
|---|---|---|
| journal_lines | 900 at most (deviation from COMMON 1.4's 600: double entry plus the required 240-line entry) | 130 000 |
| journal_entries | 200 | 48 000 |
| invoice_lines | 110 | 44 000 |
| bank_transactions | 120 | 32 000 |
| bank_matches | 110 | 31 000 |
| audit_log | 300 | 30 000 |
| invoices (of which credit notes, drafts) | 40 (4, 3) | 16 000 (500, 40) |
| payments | 45 | 15 000 |
| exchange_rates | 300 | 4 500 |
| customers / products | 25 / 30 | 1 200 / 320 |
| accounts / periods / VAT codes | 110 / 27 / 13 | 110 / 27 / 13 |
| tail: suppliers / bills / bill_lines / bank rules | 12 / 30 / 50 / 12 | 400 / 9 000 / 16 000 / 12 |
| tail: budgets / budget_lines | 2 / about 110 | 2 / about 110 |

Budget: full seed 15 s and 80 MB (COMMON 2.2). `TestSeedFullVolumes` (S17) logs seconds
and file size and fails above them; the lane asks the orchestrator to run it (a lane does
not run full-seed tests). If over: cut `audit_log` to 15 000 first, then bank lines to
20 000. `journal_lines` stays above 100 000.

The company's figures (asserted by `TestSeedFinancialsArePlausible` at both sizes, over
the last 12 months): cost of goods 62-68 % of revenue, payroll 15-19 %, other operating
cost 9-12 %, result 3-10 %; equity positive at every month end; the bank balance never
below zero on any day; VAT payable positive in at least four of the last six terms. How:
an opening entry on day one (source `opening`: share capital, opening bank 6 000 000 NOK,
opening stock on 1460, retained earnings); costs are generated per month as fractions of
that month's revenue. There is no stock accounting: purchases are expensed on 4300 (the
README says so).

Realism: 20 customers carry 60 % of revenue; revenue rises in November-December and falls
in July; documents are dated on weekdays; invoice lines are products (300 marine items,
20 services; a few ship-provision items carry code 31); invoices to customers outside
Norway carry code 52; each customer has a payment habit (early, on time, 10-45 days late,
chronic) so aged receivables has all five buckets; 15 % of invoices are in a foreign
currency with a daily rate that drifts; 85 % of incoming payments carry the KID, 10 % the
invoice number in free text, 5 % nothing. Before the tail, purchases are bank lines matched
with kind `entry`: goods from about 40 domestic suppliers (code 1) and 25 foreign (code
81), utilities, freight and software with code 1, rent on the 1st and salaries on the 25th
without VAT, and from S20 the VAT payment on each term's due date against 2740. No seeded
entry posts
to a bank account without a bank line, except three payments registered by hand (they are
the "In ledger, not on statement" items). S26 turns the goods and utility purchases into
bills; the ratios test must stay green.

State around today (both sizes):

- Periods: every month before last month is `closed` (through `closeCore`, with the
  checklist enforced); last month and this month are `open`. No period is seeded
  `closing`: that status is exempt from COMMON 1.4's "two rows of every status" and is
  covered by `TestCloseNeedsOtherUser`.
- Last month's checklist has exactly one failing item: one open bank line dated in it,
  "Bank charges" for -350.00 NOK on 1920.
- 14 open bank lines in all, in this date order: the bank-charges line, then nine KID
  lines with exact amounts, one line that pays two invoices of `K-000005`, one Telenor
  line, one line equal to a payment registered by hand the day before, one overpayment.
  The thirteen others are dated this month, one day after the other from the first, but
  never before the invoices or the payment they belong to: the demo works on any day.
- VAT: every term that ended before the last ended term is filed and paid; the last ended
  term (`2026-T5` at the test date 2026-12-13, which the Go harness and the browser files
  fix with the clock of section 6) is open with difference 0, ready to file;
  the current term is open.
- Invoices: 40 drafts at the full seed (3 by demo users in the last 30 days, the rest
  older drafts by former employees); 3 at the small seed.
- Budget (S24b): last year and this year each have one, with a line per postable income and
  cost account. Last year's is that year's actuals per quarter times a factor per account
  between 0.92 and 1.08 (from the seed's random source); this year's is last year's actuals
  per quarter times 1.06. Both are rounded to whole 1 000 NOK, so the statement shows
  variances in both directions. Next year has no budget, so its page shows the empty state.

Edge cases with stable names (listed in the README): customer `K-000001` with a 120-
character name; `K-000002` "Bjørnsgård Sjømat & Fiskeri AS"; `K-000003` "O'Brien Marine
Ltd"; `K-000004` with every optional field empty; `K-000005` with two open invoices paid
by one bank line; `K-000006` with a credit balance (an advance); `K-000007` "Hansa
Schiffsausrüstung GmbH" (Germany, EUR, language `en`); an invoice of zero (a 100 %
discount); an invoice due yesterday; a journal memo `=SUM(A1:A9) correction`; the
deactivated user; entry `JE-000240` with 240 lines (a payroll allocation).

---

## 4. Screens

Thirty routed screens in the core and fourteen more in the tail. Common to all (not
repeated below): `PageHeader` with breadcrumbs and the `h1` outside the remote body;
loading draws skeletons in the final layout; failed draws the component's error with retry
and keeps old rows on refresh; forbidden is the No access page; every component gets
`settings`; every table and tabs an `ariaLabel`. Lists are `ServerList` with the query in
the address (COMMON 1.12). `/` focuses the list search, `n` starts "new" where the role
may, Enter opens the focused row. Every empty state says why it is empty and offers the
next step; they are seen in a browser through the empty seed (J13).

| # | Route | Name | Slice | Klar modules |
|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | S2, S4 | Overlay, Settings, Card, Form.Layout, Form.Submission, TextInput, PasswordInput, ListItem, Alert |
| 2 | `/` | Dashboard | S18 | Layout, Stat, Chart, Card, ListItem, Alert, Link, Badge, EmptyState |
| 3 | `/accounts` | Chart of accounts | S9 | Splitter, Tree, DescriptionList, Stat, Chart (sparkline), Table, Badge, Button |
| 4 | `/accounts/:id` | Account ledger | S9 | ServerList, FilterBar, DateRangePicker, Stat, Table, Link |
| 5 | `/accounts/new`, `/accounts/:id/edit` | Account form | S9 | Form, Form.Spec, Form.Layout, TreeSelect, LeaveGuard, ConflictResolver |
| 6 | `/journal` | Journal | S2, S10 | ServerList, FilterBar, SavedViews, Table, Badge, Menu |
| 7 | `/journal/:id` | Journal entry | S10 | DescriptionList, Table (client, footers), Badge, AuditLog, ConfirmDialog, Link |
| 8 | `/journal/new` | New journal entry | S11 | DataGrid, DatePicker, Select, NumberInput, Money, Stat, Alert, Toolbar, Popover, TextArea, LeaveGuard, Kbd |
| 9 | `/customers` | Customers | S7 | ServerList, FilterBar, SavedViews, Table, Avatar, Link |
| 10 | `/customers/:id` | Customer | S7 | Tabs, DescriptionList, Stat, Table, Timeline, AuditLog, Chart, InlineEdit |
| 11 | `/customers/new`, `/customers/:id/edit` | Customer form | S7 | Form, Form.Spec, MaskedInput, Select, MoneyInput, LeaveGuard, ConflictResolver |
| 12 | `/invoices` | Invoices | S12 | ServerList, FilterBar, SavedViews, Table (selectable, bulkActions), Stat, SplitButton |
| 13 | `/invoices/:id` | Invoice | S12 | StateMachine (diagram only), DescriptionList, Table, Timeline, Modal, MoneyInput, DatePicker, AuditLog, Menu, Tooltip |
| 14 | `/invoices/new`, `/invoices/:id/edit` | Invoice editor | S13 | Form with `Spec.rows`, Select (`serverSearch`, `creatable`), Modal, Money, DatePicker, Stat, Alert, LeaveGuard, ConflictResolver |
| 15 | `/bank` | Bank accounts | S14 | Card, Stat, Table, Progress, Link, Badge |
| 16 | `/bank/import` | Statement import | S14 | Stepper, UploadQueue, Select, Table, Alert, Progress, Button |
| 17 | `/bank/reconcile` | Reconciliation | S15, S16 | Splitter, ListItem, SegmentedControl, Card, Badge, Progress, Modal, DataGrid (split), Select, Kbd, Toast, ConfirmDialog, Shortcut |
| 18 | `/reports/trial-balance` | Trial balance | S19 | Table (client, `groupBy`, footers, `exportCsv`), DateRangePicker, Badge, Link |
| 19 | `/reports/profit-loss` | Profit and loss | S19 (S24b) | Table (client, `groupBy`), DateRangePicker, SegmentedControl, Stat, Chart, Link |
| 20 | `/reports/balance-sheet` | Balance sheet | S19 | Table (client, `groupBy`), DatePicker, Badge, Link |
| 21 | `/reports/vat` | VAT terms | S20 | Table, Badge, Stat |
| 22 | `/reports/vat/:term` | VAT return | S20 (S32) | Table, Stat, Badge, Drawer, ConfirmDialog (`typeToConfirm`), Alert (S32: Diff) |
| 23 | `/periods` | Periods | S21 | Table, Badge, Link |
| 24 | `/periods/:id` | Close workspace | S21 | ApprovalFlow, Accordion, Progress, ConfirmDialog, Alert, TextArea, DescriptionList |
| 25 | `/audit` | Audit log | S22 | ServerList, FilterBar, Table, Drawer, Diff |
| 26 | `/admin/users` | Users | S22 | Table, Modal, Form, Select, ConfirmDialog, Badge |
| 27 | `/admin/roles` | Roles | S22 | PermissionMatrix |
| 28 | `/settings` | Settings | S2, S6, S22 | SegmentedControl, Select, Form, PasswordInput, Card |
| 29 | `/search` | Search results | S24 | ListItem, Tabs, EmptyState |
| 30 | `/notifications` | Notifications | S24 | NotificationCenter |
| - | `/print/invoice/:id`, `/print/report/trial-balance`, `/print/vat/:term` | Print documents | S12, S19, S20 | Text, DescriptionList, Table |
| - | not found, no access | | S3 | StatusPage |
| 31-33 | `/suppliers`, `/suppliers/:id`, `/suppliers/new`, `/suppliers/:id/edit` | Suppliers | S25 | as 9-11 |
| 34 | `/bills` | Bills | S26, S27 | ServerList, FilterBar, Table (S27: selectable, bulkActions), Badge, Tabs (with counts), SavedViews (S27) |
| 35 | `/bills/:id` | Bill | S26, S27 | ApprovalFlow, DescriptionList, Table, ConfirmDialog, TextArea, AuditLog, Avatar |
| 36 | `/bills/new`, `/bills/:id/edit` | Bill form | S26 | Form with `Spec.rows`, Select, DatePicker, MoneyInput, Alert |
| 37 | `/budget/:year` | Budget | S24b | Budget, SegmentedControl, Stat, Money, Alert, Button, EmptyState, LeaveGuard |
| 38 | `/bank/rules` | Bank rules | S28 | Table, Sortable, Drawer, Form (`Spec.conditions`), RuleBuilder, Rule, Switch |
| 39 | `/reports/aged` | Aged receivables and payables | S29 | Chart (stacked bar), Table (client, `groupBy`), SegmentedControl, DatePicker |
| 40 | `/reminders` | Reminder run | S29 | ServerList, Table (selectable, bulkActions), SegmentedControl, ConfirmDialog |
| 41 | `/invoices/:id/credit` | Credit note | S30 | Form steps (`Spec.step`, `Form.stepper`, `Form.stepBody`), Table, Compare, Alert |
| 42 | `/products` | Products | S31 | ServerList, FilterBar, Table, Drawer, Form |
| 43 | `/admin/company` | Company | S31 | Form, MaskedInput, ConflictResolver, LeaveGuard |
| 44 | `/admin/rates` | Exchange rates | S31 | Table, Chart (line), Select |

Per screen:

1. **Sign in.** One card, email and password, demo users as a list that fills both fields.
   Wrong password keeps the email and says so on the form; five failures show the wait
   message from the server. Language and mode already follow `localStorage`.
2. **Dashboard.** Until S18, `/` redirects to `/journal`. Row of six `Stat` tiles, each
   its own request and retry: cash at bank, receivables (caption: overdue part), VAT
   payable for the open term (caption: due date), result this month against last
   (caption: gross margin %), bank lines to reconcile, invoiced this month. Charts:
   revenue and costs by month (`Chart.combo`, 12 months); aged receivables (stacked bar);
   cash forecast for eight weeks (`Chart.combo`: bars for expected receipts, by due date
   shifted by each customer's average days late, and for expected payments: salaries on
   the 25th, rent on the 1st, VAT on its due date, purchases as the average of the last
   eight weeks; a line for the projected bank balance); costs by class this year (donut).
   A "For you" card lists what waits for this user (a close to approve, own drafts; S26
   adds bills to approve, and from S27 that line opens the bills list in the "Awaiting my
   approval" view). `Chart.onSelect` and `Stat.onClick` open the filtered list. S21 adds a
   "Close status" card (last open period, n of m checklist items green, link); S27 adds a
   payables tile. A `sales` user gets the receivables tile, "My drafts" and "My overdue
   customers" only. Empty company: an `EmptyState` offering "Import a bank statement" and
   "Create the first invoice", and no chart is drawn over zero data. A controller should
   see whether salaries and VAT can be paid and whether anything blocks the close.
3. **Chart of accounts.** `Splitter`: left the `Tree` (five classes, headers, accounts;
   `withDescription` holds the balance, `withBadge` marks inactive, `withKeywords` holds
   the code and both names; `filterBox`); right the selected account: code, both names,
   kind, default VAT code, balance, a 12-month sparkline, the last ten lines, buttons Edit
   / Open ledger / New sub-account. Arrow keys move, Enter opens the ledger. Empty filter
   result says "No account matches". An accountant expects to type "1920" and land on the
   bank account.
4. **Account ledger.** The general ledger of one account for a date range: opening
   balance, lines (date, entry, memo, counterparty, debit, credit, running balance),
   closing balance. The order is fixed: date then id, ascending or descending by one
   toggle; every column is `Table.unsortable`; there is no text search. Filters: the date
   range and the counterparty. With the counterparty filter set, the running balance
   column is hidden and the `Stat` row shows the filtered totals. Opening, closing and
   totals come from the server as a `Stat` row because server footers cover one page (CAP
   2.9). Each line links to its entry. Export CSV of all matching lines. Empty: "No
   postings in this range" with the range shown.
5. **Account form.** Code (4 digits, unique: server error lands on the field), names in
   both languages, kind, parent (`TreeSelect`, problems through `Form.outside`), postable,
   default VAT code, active. A system account shows which fields are locked and why.
6. **Journal.** Columns: number, date, memo, source (badge), currency, amount, base
   amount, status. Filters: date range, source, status, currency, account, author, and a
   number range (for the auditor). `q` that parses as a number also matches the amount.
   Saved views: "Manual entries this month", "Reversed", "Foreign currency". Row menu:
   open, copy to new (S11), reverse. Empty: "No entries match" with Clear filters.
7. **Journal entry.** Header facts (number, date, period with its status, source with a
   link to the invoice or bank line, author, rate), the lines in a client `Table` with
   both currencies and footers, generated lines marked, the reversal link both ways, the
   audit trail. Actions by permission: Reverse (dialog asks date and reason), Copy (S11).
8. **New journal entry.** Signature 5.1.
9. **Customers.** Columns: number, name, country, currency, outstanding, overdue, last
   invoice, active. Filters: country, currency, has overdue, active. Saved views stored
   per user. Server CSV export. Empty database: "Customers appear here when you create
   one or issue an invoice", with New customer.
10. **Customer.** Tabs as routes (`?tab=`): Overview (facts, four tiles: outstanding,
    overdue, average days to pay, revenue 12 months; a bar chart of revenue by month),
    Invoices (table; S13 adds "New invoice"), Statement (open items with running balance,
    a date range; S29 adds Print), History (`Timeline` of documents and the audit trail).
    Notes edit in place with `InlineEdit`. Credit limit exceeded shows an `Alert`.
11. **Customer form.** The reference form (S7): sections Company, Contact, Terms. Org
    number in `MaskedInput.norwegianOrganisationNumber` when country is NO, free VAT
    number otherwise (`Spec.shownWhen`). Language of documents (`nb`, `en`), defaulting
    from the country. Duplicate org number is a server 422 on the field. 409 opens the
    `ConflictResolver`. `LeaveGuard` on a dirty draft.
12. **Invoices.** Tiles above the table from the server: outstanding (one figure per
    currency through `Money.totals`, and the NOK value), overdue, drafts, issued this
    month. Columns: number, kind, customer, issue date, due date, days overdue, currency,
    gross, outstanding, status. Quick filters: Drafts, Unpaid, Overdue, Credit notes. `q`
    that parses as a number matches the gross. Bulk through `Table.selectable`,
    `Table.bulkActions` and `ServerList.target`: issue drafts, export CSV (S29 adds send
    reminders). An overdue row has `rowTone` warning.
13. **Invoice.** `StateMachine.view` without `onTransition` draws the status only (states
    draft, issued, paid, credited; transitions Issue, Pay in full, Credit in full; labels
    from Copy). If it draws event buttons anyway, the lane records it in FINDINGS and uses
    `Stepper` for the status. Then: facts; lines with product and VAT code; totals per
    VAT rate; payments and credit notes with running outstanding; the posted entry
    (link); history. All actions are buttons in `PageHeader.actions`, built by one
    function `Ledger.Actions.forInvoice : Context -> Invoice -> List Action` that returns
    each as enabled, `ariaDisabled` with the missing permission in a `Tooltip`, or absent:
    Issue (the confirmation shows the number it will get and the entry it will post),
    Register payment (modal: date, amount defaulting to outstanding, bank account),
    Credit in full (dialog: date and reason), Print. Later slices add: Edit and Copy to
    new draft (S13), Credit lines, Refund, Apply credit, Write off (S30), Hold (S29).
14. **Invoice editor.** Signature 5.6. Draft only.
15. **Bank accounts.** A card per account: ledger balance, statement balance, "On
    statement, not in ledger" (open lines), "In ledger, not on statement" (invariant 4c),
    a badge "Reconciles" when the identity holds, lines to reconcile with a `Progress`,
    last import. Below: the imports list with counts and who imported. Buttons: Import
    statement, Reconcile. Empty: "No statement imported yet" with Import statement.
16. **Statement import.** Signature 5.2, first half.
17. **Reconciliation.** Signature 5.2, second half. Empty: "Nothing to reconcile", the
    date of the last import and an Import statement button.
18. **Trial balance**, 19. **Profit and loss**, 20. **Balance sheet.** Signature 5.5.
    Empty range: the table with zero rows says "No postings in this period".
21. **VAT terms**, 22. **VAT return.** Signature 5.4. A term without coded lines shows
    the return with zeros and "Nothing to report in this term".
23. **Periods**, 24. **Close workspace.** Signature 5.3.
25. **Audit log.** A `ServerList` over all changes (filters: user, entity, action, date)
    with a drawer showing the before and after as a `Diff` (`Diff.fields`). CSV export.
26. **Users.** Table; create or edit in a modal (name, email, role, password); deactivate
    and activate with confirmation; the last-admin and not-yourself rules shown as
    disabled actions with a reason.
27. **Roles.** The `PermissionMatrix` of 30 permissions by five roles; the admin column
    is locked. Saving reloads the server's cache; a change takes effect on the next request.
28. **Settings.** Language, mode, density, theme (S6); profile name and password change
    for the signed-in user (S22).
29. **Search results.** The full page behind the palette: hits per kind (accounts,
    customers, invoices, entries, bank lines; the tail adds suppliers and bills), only
    kinds the role may read. A number matches amounts too.
30. **Notifications.** The inbox page: read, read all, dismiss; each opens its record.
31. **Suppliers** (tail). The customer pattern, plus bank account number (`MaskedInput`),
    default expense account and VAT code used to prefill bill lines.
34. **Bills** (tail). Tabs with counts from `/api/bills/summary`: Drafts, Awaiting
    approval, Approved unpaid, Paid, All. Columns: number, supplier, supplier's invoice
    number, bill date, due date, gross, outstanding, status, approver. A bill due within
    three days is marked.
    S27 adds saved views with the locked view "Awaiting my approval" (status awaiting, the
    pending seat is the signed-in user), row selection and the bulk action "Approve
    selected". The gross stays a right-aligned money column, which is why approvals are a
    view of this table and not a `WorkQueue` (gap 8). The view is opened from the
    dashboard's "For you" card, from the bell and from the palette. Its empty state says
    "Nothing waits for you".
35. **Bill** (tail). Facts, lines, the `ApprovalFlow` (one step in S26; two above the
    threshold in S27), Approve / Reject for the viewer when it is their step (reject asks
    for a comment), the posted entry after approval, payments, history.
36. **Bill form** (tail). Supplier, the supplier's invoice number (a duplicate for that
    supplier is refused with a link to the existing bill), dates, currency, lines
    (account, VAT code, net, description) prefilled from the supplier's defaults, totals.
37. **Budget** (tail, S24b). One page per fiscal year, chosen with a `SegmentedControl`
    (last year, this year, next year). Two `Budget` sheets in NOK, "Income" and "Costs",
    each with the columns Account, Q1, Q2, Q3, Q4 and the calculated Year:
    `Budget.setColumns` with one text and four money columns, and `Budget.setFormula` adding
    the four quarters, so a line's year and each sheet's grand total are exact. The Account
    cell holds the code and the name ("3000 Sales of goods"); the code is what is saved. A
    `Stat` row shows budgeted income, budgeted costs and the budgeted result (`Budget.total`
    of each sheet and `Money.subtract`). Buttons: "Fill from last year's actuals", "Copy
    last year's budget", Save (`ariaDisabled` with `Budget.problemText` while a line is
    incomplete). A line the server refuses (unknown code, a balance sheet account, an
    account twice) is listed in an `Alert` by its line number. Without `account.manage` the
    sheets are `Budget.readOnly`. A year without a budget shows "No budget for 2027 yet"
    with the two fill buttons. A controller expects income and costs apart, and a year total
    that equals the four quarters to the øre.
38. **Bank rules** (tail). Rules in priority order (`Sortable`), each with its condition
    as a sentence (`Rule.describe`), the account and VAT code it posts to, hits and last
    hit. Edit in a drawer. "Test" shows how many open lines match.
39. **Aged** (tail). A toggle Receivables / Payables (payables when S27 is built), an "as
    of" date, buckets (not due, 1-30, 31-60, 61-90, over 90) as a stacked bar and a client
    table grouped by customer with a sum per bucket; a cell opens the invoices behind it.
    The total equals the control account's balance on that date and the page says so.
40. **Reminder run** (tail). Signature-sized; described in S29.
41. **Credit note** (tail). Three steps: choose lines and quantities to credit (default
    all remaining), reason and date, review with a `Compare` of the invoice before and
    after. The server refuses more than the remaining quantity per line.
42. **Products**, 43. **Company**, 44. **Exchange rates** (tail). Described in S31.

---

## 5. Signature features

### 5.1 Journal entry in a grid

Behaviour: the header has date, memo, currency, rate (filled from the rate table for the
date, editable, hidden for NOK). The lines are a `DataGrid` with these columns: account
code (`Grid.text`, four digits), account name (`Grid.text` with `Grid.readOnly`, looked up
in `Context.meta`), description (`Grid.text`), debit and credit (`Grid.money` in the entry
currency), VAT code (`Grid.choice` whose labels are the bare codes `0`, `1`, `3`, `31`
..., so a pasted code is one of the labels). The account is a text column on purpose: a
`choice` cell accepts only a whole option label (`ai/modules/Klar.DataGrid.md`), and
accountants type and paste codes. The app validates each code against the loaded chart
(unknown, inactive, a header, a control account) and lists the problems in an `Alert`
above the grid, each with a button that focuses the cell (`Grid.cellId` + `Klar.focus`).
The app keeps eight rows and adds four when the last is used ("Add lines" button and
`Mod+Shift+L`; "Remove line" on the focused row), because the grid never adds rows (CAP
2.9). Paste from a spreadsheet fills cells; fill down, undo and redo are the grid's. A
`Popover` "Example to paste" holds a read-only `TextArea` with six tab-separated lines
(codes from the seeded chart, amounts in the user's number format, `1 250,50` under nb)
so the demo always has something to paste. Beside the grid: total debit, total credit,
difference (`Money.sum` over `changes` applied to the rows), the same in NOK, and "Balance
on last line". A line with a VAT code is entered gross; a preview list under the grid
shows the net and tax lines the server will post (`Ledger.Vat`, rule of 3.4). Save is
`ariaDisabled` with a reason until the entry balances, has two lines and no unknown code.

Keys: `Mod+Enter` saves, `Mod+Shift+Enter` saves and starts a new entry on the same date,
`Mod+Shift+L` adds lines; all three are `Shortcut.inInputs` (they must fire while a cell's
text box has focus). On this page Main's shortcut list holds only shortcuts with `mod` or
`alt` (see section 7): a printable key on a focused cell starts editing, so `?`, `/`, `n`
and `g` must reach the grid.

Data and server rule: `POST /api/journal` validates all lines at once and answers 422
with `lines.3.account` style keys (0-based); the transaction posts the entry, the
generated lines and `period_balances`. Server line errors (an account deactivated a
moment ago, a closed period) are shown in the same `Alert` with focus buttons.
Feasible: `text`, `money`, `choice`, `readOnly`, `cellId`, `changes`, paste, fill and undo
are in `ai/modules/Klar.DataGrid.md`.

### 5.2 Bank statement import and reconciliation

Import (three steps, `Stepper`): (1) choose the bank account and add a CSV in the
`UploadQueue` (multipart, progress, cancel, retry with the same Idempotency-Key; recipe 9);
the server stages the rows. (2) Mapping: the server detects the character set (valid UTF-8,
else Windows-1252 through a 128-entry table in Go), skips leading lines until the header
row, and guesses separator (`;` or `,`), date format (`dd.mm.yyyy` or ISO), decimal comma
and the columns for date, text, amount (or separate in and out columns), reference, KID;
the user corrects with `Select`s (the encoding too) and sees the first 50 parsed rows,
problems marked per row. (3) Review: new, duplicate and failed counts, and "n of m lines
have an exact match" (S15 adds the button that accepts them); duplicates are found by
fingerprint (account, date, amount, text, reference and the ordinal among identical rows
of the file, so two equal card payments on one day are both kept); Import commits the new
rows. `GET /api/bank/sample.csv?variant=` produces a statement for the last days that pays
some open invoices, in three shapes: `utf8` (`;`, one amount column), `cp1252` (two
preamble lines, separate in and out columns, a customer name with æøå), `iso` (comma,
ISO dates), so step 2 always has something to correct.

Matching engine (Go, `match.go`), run for one open line on request, candidates scored:

| Score | Rule | Slice |
|---|---|---|
| 100 | KID equals an open invoice's KID and the amount equals its outstanding | S15 |
| 95 | KID matches, amount differs (part payment or overpayment: the difference is shown) | S15 |
| 90 | An invoice number appears in the text or reference and the amount matches | S15 |
| 85 | "Already in the ledger": a ledger line on this bank's account that no bank line is linked to, same amount, dated within 5 days (a payment registered by hand, a manual entry). Accepting links it and posts nothing | S15 |
| 80 | A set of two to four among the customer's 12 oldest open invoices sums to the amount (customer found by KID prefix or name; at most 781 sums) | S15 |
| 75 | Outgoing, amount equals the payable of a filed, unpaid VAT term: an entry to `vat_settlement` | S20 |
| 70 | Amount matches one open invoice and the counterparty resembles the customer name (case- and accent-insensitive "contains") | S15 |
| 60 / 90 | Outgoing: amount and supplier match an approved unpaid bill (90 with the bill's KID) | S27 |
| 50 | A bank rule matches: propose an entry to the rule's account | S28 |
| 40 | An opposite line with the same amount within three days on another bank account: a transfer | S16 |

Scores 100-70 apply when the line and the invoice have the same currency (NOK). A
foreign-currency invoice paid into a NOK account (S16) is a candidate only when the NOK
amount is within 10 % of the outstanding amount at the day's rate; the match settles the
full outstanding amount, the confirmation states the implied rate, and the difference is
posted to `fx_gain`/`fx_loss`.

Workbench: a `Splitter` with the lines on the left as `ListItem.keyedList` (heading:
counterparty or text; `secondary`: date and KID; `trailing`: the signed amount through
`Money`, right-aligned, and a `Badge` for the best suggestion: "KID", "2 invoices", "In
ledger", "Rule", "No match"; `accent` for a line without a suggestion; `selected`), oldest
first, 50 at a time with "Load more". A `SegmentedControl` Open / Matched / Ignored sets
the list's status filter (S16). The detail pane shows the line, the suggestions as cards
with score and what would be posted, and the actions. Keys (the app's own `Shortcut`s,
active while no field has focus): `j`/`k` move, `m` accept the top suggestion, `1`-`5`
accept another, `i` ignore, `u` undo what was done last on this page, a match, an ignored
line or a batch (also a toast with Undo for 10 seconds). A role without `bank.reconcile`
has only `j`/`k`. On a narrow screen, where the detail pane is below the list, choosing a
line moves the focus to the pane, which leads back with a button; S16 adds `c` create an entry to an account (modal: account, VAT code, memo), `s`
split (a modal with a small `DataGrid`: part amount, invoice number or account code, VAT
code; parts must sum to the line; the rest of an overpayment goes to `customer_advance`),
`f` find an invoice by search (prefilled with the line's amount), and Unmatch / Restore in
the detail pane of a matched or ignored line. After an action the next line is selected
and focus stays in the list. Above the list: reconciled / total with a `Progress`, and
"Accept n exact matches (sum)": a `ConfirmDialog` with count and sum, then one batch
(`batch_id`) and a toast with Undo for the whole batch.

Server rule: `POST /api/bank/transactions/:id/match` takes the line's version and a list
of parts; in one transaction it creates payments or an entry or a link, the
`bank_matches` rows, and sets the line `matched`; any part failing fails all. A second
user matching the same line gets 409 `alreadyMatched` ("already matched by Anna") and the
list moves on. `POST /api/bank/transactions/accept-exact` matches every open line of the
bank account (optionally of one import) whose top candidate scores 100.
Feasible: `ListItem` has `trailing`, `accent`, `secondary`, `selected` and `keyedList`
(`ai/modules/Klar.ListItem.md`); `WorkQueue` rows are two plain strings (CAP 2.9), which
cannot show a right-aligned amount and a badge, so Ledger uses no `WorkQueue`: the
workbench is this list, and approvals are a saved view of the bills table (S27).

### 5.3 Period close with a checklist and approval

Behaviour: the periods list shows the months by fiscal year with status, who closed, and
the result of the month. A period's workspace has: (a) the checklist, computed by
`GET /api/periods/:id/checklist`, each item with a count and a link to the offending
rows, in an `Accordion`: no open bank lines dated in the period; no draft invoices dated
in it; the trial balance balances; `suspense` is zero; control accounts tie to their
sub-ledgers and the bank identity holds (invariant 4); all earlier periods are closed;
and as a warning, not a block: the VAT term is filed if the period ends a term. S26 adds
"no bills awaiting approval dated in it". (b) "Request close", enabled when no blocking
item fails; the periods list offers it only for the earliest period that is not closed.
(c) the `ApprovalFlow`: step "Prepared by" (the requester, approved at
request time) and step "Controller" (the pool of section 2 as seats, quorum `any`).
`withDue` is the 15th of the following month, so a late close shows Overdue. (d) after
close: a locked banner, the trial balance totals stored at close (`close_snapshot`), and a
line "Totals unchanged since close" computed from today's totals (an `Alert` if they
differ; they must not). A rejected request waits for nobody, and a reopened period no
longer shows the approval of the close that was undone. Reject returns the period to `open` with the comment shown to the
requester. Reopen (admin) needs a typed reason and writes an audit row; it is refused when
a later period is closed. There is no year-end closing entry: the balance sheet computes
retained earnings (5.5), as Xero and QuickBooks Online do.
Server rule: posting checks the period inside the same transaction as the insert, so a
close and a post cannot interleave (`_txlock=immediate`).
Feasible: `ApprovalFlow.step` takes concrete approvers and needs at least one, which the
409 `noApprover` rule guarantees; the server keeps `period_approvals`.

### 5.4 The VAT return from the ledger

Behaviour: `/reports/vat` lists the six terms of each year (January-February ... November-
December) with due date (10 April, 10 June, 31 August, 10 October, 10 December, 10
February), status, and the amount to pay or to receive. Terms are computed from dates; a
`vat_returns` row exists only once a term is filed. A term's page shows the return: one
row per VAT code with basis and tax, grouped as sales, purchases and reverse charge; the
total; and a reconciliation box: tax per the return, movement on the VAT accounts in the
term, difference (must be 0; if not, the lines on VAT accounts without a code are listed).
A row opens a drawer with its journal lines (server paged) and links to the entries.
"File return" (`vat.file`, `ConfirmDialog.typeToConfirm` with the term label) is allowed
when the term has ended, earlier terms are filed and the difference is 0. Filing stores
the snapshot and posts the settlement entry: dated on the filing day (today in Oslo, which
must be in an open period, else 409 `periodClosed`), source `vat`, one line per VAT
account moving its term balance to `vat_settlement`, no line carries a VAT code. Both
sides of the reconciliation box leave out entries with source `vat`, so the box stays 0
after filing and the next term is not polluted. The term is then locked: later postings
with a VAT code dated in it are refused with 409 `vatTermFiled`. The payment later
appears as a bank line that the engine proposes against 2740 (score 75), which sets
`paid_entry_id`. Print view of the filed return.
Data: generated VAT lines carry `vat_code` and `vat_base`; revenue and cost lines carry
the code. Feasible: plain `Table`, `Stat`, `Drawer`. The app does not submit anything to
an authority and says so on the page.

### 5.5 Statements that tie out, with drill-down

Trial balance: a client-mode `Table` (110 rows) with `groupBy` account class, columns
opening, debit, credit, closing, `footerSum` per group and in total, a badge "Balanced" or
the difference, `exportCsv`. Profit and loss: rows by account grouped by section (revenue,
cost of goods, payroll, other operating, financial), columns for the period, the
comparison (previous period, same period last year: a `SegmentedControl`), change and
change in percent; subtotals gross profit, operating result, result as a `Stat` row above
and group footers; a bar chart by month under it. Balance sheet: assets, equity and
liabilities at a date against the comparison date. Equity has two computed lines:
"Retained earnings, prior years" = the sum of revenue and expense movements before the
start of the fiscal year of the report date, and "Result this year" = the same from the
fiscal year start to the date; both from `period_balances`. The check "Assets = equity +
liabilities" is shown as a badge. Every amount is a `Link` to the account ledger with the
same range; from there to the entry; from there to the invoice. All three read
`period_balances` plus the lines of the partial month, so they answer in tens of
milliseconds at the full seed.
With S24b the comparison control of the profit and loss gets a third choice, Budget. The
columns are then period, budget, variance and variance in percent; a variance carries the
word "over" or "under" (never colour alone), and a budget amount links to the budget page of
its year. The server spreads each quarter amount over its three months by largest remainder,
so three months always sum to the quarter. The choice is offered for a range of whole months
and is `ariaDisabled` with that reason otherwise.
Feasible with one grouping level (CAP 2.9); a deeper hierarchy is not attempted.

### 5.6 The invoice life cycle

Behaviour and rules: a draft has no number. The editor: customer (`Select.serverSearch`,
cap 25, and `Select.creatable`: "+ New customer" opens a `Modal` with name, country,
currency and organisation number; on save the customer is set with `Form.setOption`),
dates (the due date follows the customer's terms until edited), currency and rate (from
the rate table, editable), references, and lines as `Spec.rows`: product
(`Select.serverSearch` over `/api/products`), description, quantity, unit, unit price,
discount %. Picking a product fills description, unit, price (converted to the invoice
currency at the rate), revenue account and VAT code. The product is optional: a line
without one is free text on the default sales account (3000), so a database without
products (an old one, or the empty seed) can still invoice. The VAT code of a line defaults to
the product's code for a customer in Norway and to `52` for a customer outside Norway,
with the hint "Export, zero-rated". The account and VAT code columns are shown, and
editable, only with `ledger.read`; a `sales` user never sees them. A side card shows
totals per VAT rate and the grand total, also in NOK when foreign (`Ledger.Vat`). The
server answers a `warnings` list (not a refusal) when a code with a rate is used for a
customer outside Norway; the editor shows it as an `Alert`.
Issue assigns the next number and the KID, fixes the rate, posts receivable, revenue per
line account and VAT per code, sets `base_claim`, and makes the invoice immutable (PUT
answers 409 `notDraft`). Corrections are credit notes with their own number from the same
series and a link both ways: in full from the invoice page (S12), per line in the wizard
(S30). Payments may be partial; a payment above the outstanding amount is refused in the
manual modal (the reconciliation split posts the rest to `customer_advance`). The print
view (COMMON 1.19) is drawn in the customer's language through `Settings.withLocale` on a
copy of the settings, whatever the user's language is. It carries seller and buyer, the
seller's organisation number as "Org.nr. NO 9xx xxx xxx MVA" and the word
"Foretaksregisteret", invoice number, dates, KID and bank account, lines, a VAT summary
per rate, totals, the line "Export, zero-rated" when every line is code 52, and
"Kreditnota" / "Credit note" with the original's number.
Feasible: `Spec.rows`, `Select.serverSearch` and `creatable`, `Form.setOption`, `Money`.

---

## 6. Server

Route table (`routes.go`, COMMON 1.7). Every write needs an Idempotency-Key. Lists follow
COMMON 1.12 exactly; "list" below means that contract plus the named filters.

| Method and path | Permission | Slice | What it validates or returns |
|---|---|---|---|
| GET `/api/health` | none | S4 | COMMON 1.7 |
| POST / GET / DELETE `/api/session` | none / any / any | S4 | COMMON 1.5; GET adds permissions, preferences (S6), zone offsets |
| GET `/api/demo-users` | none (`--demo`) | S4 | name, email, role |
| PUT `/api/preferences` | any | S6 | the nine tokens of COMMON 1.14 |
| PUT `/api/session/profile` ; POST `/api/session/password` | any | S22 | name not empty; current password right, new one 10+ characters |
| GET `/api/meta` | any | S8 | currencies, VAT codes, roles, company name (S12), today, the chart as id/code/names/postable/active/system (cached by the client in `Context.meta`) |
| GET `/api/accounts` (list: kind, active, postable) ; GET `/api/accounts/tree?at=` (with balances) ; GET `/api/accounts/:id` | `ledger.read` | S2, S8 | |
| GET `/api/accounts/:id/lines` ; `.../lines/export.csv` | `ledger.read` | S8 | parameters `from`, `to`, `dir`, `customer`, `page`, `pageSize` only; `sort` or `q` is 422. Answer: the list shape plus `opening`, `closing`, `debit`, `credit`, and `balance` per row (absent when `customer` is set) |
| POST `/api/accounts` ; PUT `/api/accounts/:id` | `account.manage` | S2, S8 | code 4 digits unique; parent is a header of the same kind; no cycle; system account limits; version |
| GET `/api/journal` (list: source, status, currency, account, author, numberFrom, numberTo; `q` matches memo, number and, when a number, the amount) ; GET `/api/journal/:id` ; GET `/api/journal/export.csv` | `ledger.read` | S2, S10 | |
| POST `/api/journal` | `journal.post` | S10 | 2+ lines; one side per line; postable active account; not a control account; VAT code exists and fits the account; balanced; date in an open period, not in a filed VAT term when coded; rate > 0 |
| POST `/api/journal/:id/reverse` | `journal.reverse` | S10 | date >= original and open; not already reversed; only source `manual`; four eyes |
| GET `/api/rates?currency=&from=&to=` ; GET `/api/rates/on?currency=&date=` | any | S10 | latest rate on or before the date |
| GET `/api/customers` (list: country, currency, overdue, active) ; `/export.csv` ; GET `/api/customers/:id` (with figures and trail) ; GET `/api/customers/:id/statement?from=&to=` | `customer.read` | S7 | |
| POST `/api/customers` ; PUT `/api/customers/:id` | `customer.manage` | S7 | name; org number valid (MOD11) and unique when country NO; email; payment days 0-120; currency allowed; language `nb` or `en`; version |
| GET / PUT `/api/views/:list` | any | S7 | the user's `SavedViews` JSON for a list; at most 64 KiB |
| GET `/api/products` (list: kind, active; `q` on sku and both names) | `invoice.read` | S13 | |
| POST `/api/products` ; PUT `/api/products/:id` | `product.manage` | S31 | sku unique; price >= 0; account is revenue; code is output or none; version |
| GET `/api/invoices` (list: status, kind, customer, currency, overdue, author, due from/to) ; `/summary` (the tiles) ; `/export.csv` ; GET `/api/invoices/:id` | `invoice.read` | S12 | |
| POST `/api/invoices` ; PUT / DELETE `/api/invoices/:id` | `invoice.draft` | S13 (S1 has a first version) | draft only (409 `notDraft`); customer active; 1+ lines; quantity > 0; price >= 0; discount 0-100 %; account is revenue; VAT code is output or none (both filled from the product when the user lacks `ledger.read`); due >= issue; version; `notYours`; answers `warnings` |
| POST `/api/invoices/:id/issue` | `invoice.issue` | S12 | draft; issue date in an open period; assigns number and KID; posts |
| POST `/api/invoices/bulk/issue` | `invoice.issue` | S12 | bulk body (below); answers a result per invoice |
| POST `/api/invoices/:id/credit-note` | `invoice.credit` | S12 (full), S30 (lines) | S12: no `lines` field means all that remains; S30: lines and quantities within what remains per line; date open; reason required |
| POST `/api/invoices/:id/payments` | `payment.register` | S12 | amount > 0 and <= outstanding; date >= issue date and open; bank account exists |
| POST `/api/invoices/:id/refund` ; `.../apply-advance` ; `.../write-off` | `payment.register` ; `payment.register` ; `invoice.credit` | S30 | refund <= the negative part; advance <= the customer's advance and the outstanding; write-off needs a reason and an open date |
| GET `/api/bank/accounts` ; GET `/api/bank/transactions` (list: account, status, direction, import; `q` matches text, KID and, when a number, the amount) ; GET `/api/bank/transactions/:id` (line, matches, posted entries) ; GET `/api/bank/imports` ; GET `/api/bank/imports/:id` (rows paged) | `bank.read` | S14 (`:id` S15) | |
| POST `/api/bank/imports` (upload) | `bank.import` | S14 | the one multipart write of the core (see below); 5 MiB cap; text; at most 20 000 rows |
| PUT `/api/bank/imports/:id/mapping` ; POST `.../commit` ; POST `.../discard` ; GET `/api/bank/sample.csv?variant=` | `bank.import` | S14 | mapping names existing columns; encoding `utf8` or `cp1252`; commit only from `staged`; a staged one is resumed at `/bank/import/:id` |
| GET `/api/bank/transactions/:id/suggestions` | `bank.read` | S15 | the scored candidates of 5.2 |
| POST `/api/bank/transactions/:id/match` ; `.../unmatch` ; `.../ignore` ; `.../restore` | `bank.reconcile` | S15 (entry, transfer and advance parts S16) | version; parts sum to the amount; each part valid by its own rule; unmatch only when what it reverses is in an open period |
| POST `/api/bank/transactions/accept-exact` ; POST `/api/bank/batches/:id/undo` | `bank.reconcile` | S15 | body: bank account, optional import id; answers count and sum |
| GET `/api/reports/dashboard/:tile` (cash, receivables, vat, result, bank, invoiced, revenue-costs, aged, cash-forecast, cost-classes, for-you; S21 adds close; S27 adds payables) | `ledger.read` (receivables, for-you: `invoice.read`) | S18 | one endpoint per tile so each loads and fails alone |
| GET `/api/reports/trial-balance?from=&to=` ; `/profit-loss?from=&to=&compare=` ; `/balance-sheet?at=&compare=` ; each with `/export.csv` | `ledger.read` | S19 (trial balance exists) | dates valid, from <= to; S24b: `compare=budget` needs a range of whole months, else 422 on `compare` |
| GET `/api/budgets/:year` ; GET `/api/budgets/:year/proposal?basis=` | `ledger.read` | S24b | the year is a fiscal year with periods, or the next one. Answers lines (account id, code, both names, kind, q1-q4), `version`, and totals per quarter. Proposal: basis `actuals` (the year before per quarter from `period_balances`, rounded to whole 1 000 NOK) or `budget` (the year before's budget); it writes nothing |
| PUT `/api/budgets/:year` | `account.manage` | S24b | version (409 `conflict`); each line a postable income or cost account (422 `lines.N.account`), no account twice, four quarter amounts in NOK minor units; replaces the year's lines in one transaction |
| GET `/api/vat/terms` ; GET `/api/vat/terms/:term` ; GET `/api/vat/terms/:term/lines?code=` (list) | `ledger.read` | S20 | |
| POST `/api/vat/terms/:term/file` | `vat.file` | S20 | term has ended; earlier terms filed; difference is 0; today's period open |
| POST `/api/vat/terms/:term/reopen` | `vat.file` | S32 | filed; reason required |
| GET `/api/periods` ; GET `/api/periods/:id` ; GET `/api/periods/:id/checklist` | `ledger.read` | S21 (list exists) | |
| POST `/api/periods/:id/request-close` ; `.../approve-close` ; `.../reject-close` ; `.../reopen` | `period.requestClose` ; `period.approve` ; `period.approve` ; `period.reopen` | S21 | checklist blocks; earlier periods closed; pool not empty (409 `noApprover`); four eyes; reject and reopen need a reason |
| GET `/api/audit` (list: user, entity, action) ; `/export.csv` | `audit.read` | S22 (list exists) | |
| GET `/api/users` ; POST ; PUT `/:id` ; POST `/:id/deactivate` ; `/:id/activate` ; `/:id/password` | `user.manage` | S22 | email unique; role exists; last admin; not self |
| GET `/api/roles` ; PUT `/api/roles` | `user.manage` ; `role.manage` | S22 | only known roles and permissions; admin's row fixed; PUT names the `version` it was made from, else 409 with `current` |
| GET `/api/company` | any | S12 | |
| PUT `/api/company` | `company.manage` | S31 | org number, bank account valid; version |
| GET `/api/changes?since=` | any | S23 | COMMON 1.17 |
| GET `/api/search?q=` | any | S23 (exists) | at most 10 hits per kind, only kinds the role may read; a number matches amounts |
| GET `/api/notifications` ; POST `/:id/read` ; POST `/read-all` ; POST `/:id/dismiss` | any (own rows) | S23 | |
| GET `/api/suppliers` (as customers) ; `/export.csv` ; GET `/:id` ; POST ; PUT `/:id` | `supplier.read` ; `supplier.manage` | S25 | as customers; bank account MOD11 |
| GET `/api/bills` (list: status, supplier, due from/to, approver; from S27 `approver=me` means bills whose pending seat is the signed-in user's) ; `/summary` (count per tab) ; GET `/api/bills/:id` ; `/export.csv` | `bill.read` | S26 | |
| POST `/api/bills` ; PUT `/api/bills/:id` ; POST `.../submit` ; POST `.../void` | `bill.enter` | S26 | supplier active; supplier invoice number unique per supplier; lines: expense or asset account, input or reverse code; draft or rejected only; pool not empty; version |
| POST `/api/bills/:id/approve` ; `.../reject` | `bill.approve` | S26 | it is the user's seat; four eyes; reject needs a comment; the last approval posts the entry (date open) |
| POST `/api/bills/:id/payments` | `payment.register` | S27 | approved; amount <= outstanding |
| POST `/api/bills/bulk/approve` | `bill.approve` | S27 | bulk body (below); each bill is decided in its own transaction and the answer holds a result per bill: approved, or refused with its code (`sameUser`, `notYourSeat`, `notAwaiting`, `periodClosed`); one refusal does not stop the others |
| GET `/api/bank/rules` ; POST ; PUT `/:id` ; DELETE `/:id` ; PUT `/api/bank/rules/order` ; POST `/api/bank/rules/test` ; POST `/api/bank/rules/apply` | `bank.read` ; `bankrule.manage` | S28 | the rule shape of S28, else 422 with the path; account postable |
| GET `/api/reports/aged?side=&at=` ; `/export.csv` | `ledger.read` | S29 (receivables exists) | |
| GET `/api/reminders/candidates` (list: level, customer) ; POST `/api/reminders/runs` ; GET `/api/reminders/runs/:id` ; POST `/api/reminders/:id/cancel` | `invoice.read` ; `reminder.send` ; `invoice.read` ; `reminder.send` | S29 | the timing rules of S29 |
| POST `/api/invoices/:id/hold` ; `.../release` | `invoice.credit` | S29 | date in the future; reason required |

Flags: those of COMMON 1.2, plus `--seed-size empty` (3.5) and the clock flag all ten
applications share (INDEX 4.1): `--clock <RFC 3339>`, built in S5. It is honoured only with
`--demo`; without `--demo` the server refuses to start and says why. Under it `c.now()`
answers the given instant plus the time since the process started, so sessions, the ticker
and "today" advance from it; `seedDemo` gets its Oslo date as `today`, and `/api/meta` sends
that `today` to the client, which uses it for date defaults and for "overdue". It is for
demos and tests, not for operation: a presenter can start on the last day of a VAT term or
after the 15th of a month; the Go harness and the browser files fix
`2026-12-13T09:00:00+01:00`, so term labels such as `2026-T5` are stable. The README says to
use a fresh `--db` with `--clock`: a database seeded under one clock is not adjusted when
opened under an earlier one.

Conventions that several routes share:

- Upload: `POST /api/bank/imports` is the one write that is `multipart/form-data`,
  registered with `s.upload` (COMMON 1.8). The route table marks it
  kind `upload`; the wrapper accepts multipart only on such routes, hashes the parts (field
  name, file name, bytes; not the raw body, whose boundary changes on a retry)
  for the idempotency record, and still requires the Idempotency-Key (recipe 9 reuses it
  on retry). The route walkers (`TestEveryWriteNeedsItsPermission`,
  `TestIdempotencyMissingKeyIs400`) send a one-row CSV part to upload routes.
- Bulk body, the same for every bulk route: `{ "ids": [1, 2] }` (the client's `Picked`),
  or `{ "query": "<the list's query string>", "except": [3] }` (the client's `Matching`);
  the server parses `query` with the list's own `listSpec`, so "all matching" means what
  the list showed. Anything else is 422.
- Lists: `Api.listUrl` writes `page = offset/limit + 1`, `pageSize = limit`, `sort` = the
  first sort column's id, `dir`, `q` = the search text, and one parameter per filter-bar
  condition, read with `Rule.valuesOf`; date conditions become `from`/`to`. Fields are
  declared with `Rule.bareField` and `Rule.withOperators` so the bar offers only what the
  server supports. In Go each list has a `listSpec` with its `sorts` map; an unknown key
  is 422.
- Errors reach `Klar.Form` through `Api.toSubmission` (COMMON 1.11). State codes used:
  `notDraft`, `periodClosed`, `vatTermFiled`, `alreadyMatched`, `sameUser`, `notYours`,
  `noApprover`, `lastAdmin`, `systemAccount`; in the tail `notYourSeat`, `notAwaiting`.
- Optimistic concurrency (`version`, 409 `conflict` with `current`, `ConflictResolver`):
  accounts, customers, draft invoices, users; in the tail suppliers, draft bills, bank
  rules, products, company. Bank lines use the version to stop a double match but need
  no resolver. The budget (S24b) has a version too; its 409 is an `Alert` with Reload,
  because a sheet of a hundred lines does not fit a field-by-field resolver.
- Transactions: every business rule of 3.2 is checked inside the write transaction
  through the `DB` interface. Posting goes through one function, `postEntry`, which is
  the only code that inserts into `journal_entries`, `journal_lines` and
  `period_balances`, takes the journal number, and calls `ensurePeriod`.

Simulated activity (`--simulate`, COMMON 1.17; S23), one event per step, weighted: a
customer pays an open invoice into the bank (60 %; with the KID 85 % of the time, and
then System matches it at once through `matchCore`, so cash and receivables move and the
invoice turns paid); a web-shop order is issued as an invoice by System from two or three
products (20 %); a card purchase appears on the bank (15 %); the day's exchange rates are
written once per day (5 %). A step that would leave a bank line open is replaced by an
invoice event while 20 or more lines are open, so the queue never runs away from the
presenter. The ticker pays only invoices whose `updated_at` is more than 10 minutes old,
never touches closed periods or a filed term, and never deletes. S27 adds "a supplier
bill arrives as `awaiting`". Each step notifies the users it concerns. The client polls
`/api/changes` every 10 s; the dashboard tiles, the reconciliation list, invoices and the
bell refresh with `Remote.refresh` / `ServerList.refresh`.

Export and print: server CSV for journal, account lines, customers, invoices, audit and
the three statements (COMMON 1.18; the tail adds suppliers, bills, aged); bank statement
CSV import; print routes for the invoice, the trial balance and the filed VAT return (S29
adds the reminder letter and the customer statement). Budgets: COMMON 2.6.
Ledger-specific: every report under 150 ms and the account ledger of the busiest account
(1500 or 1920, about 30 000 lines) under 100 ms for page 1 and 250 ms for the last page
at the full seed (the index `(account_id, entry_date, id)` covers it; S34 adds debit and
credit to the index only if the last-page budget is missed); suggestions for one bank
line under 100 ms; first screen after sign-in under 1 s.

---

## 7. Cross-cutting

- Languages: COMMON 1.13. Ledger terms use the words Norwegian accountants use: bilag,
  hovedbok, saldobalanse, resultatregnskap, balanse, kundefordringer, leverandørgjeld,
  kreditnota, purring, MVA-melding, termin, avstemming, periodeavslutning. Account, VAT
  code and product names come from the server in both languages (`name`, `nameNb`);
  everything else from `Copy`. Server messages through `c.say`. Printed documents for a
  customer follow the customer's language, not the user's.
- Preferences: COMMON 1.14 with `Settings.encodePreferences` and `preferencesDecoder`,
  plus `theme` kept in `localStorage` only. Default theme `Theme.slate` (the orchestrator
  may reassign so the ten apps differ).
- Keyboard: `Mod+K` palette; `?` help; `g d` dashboard, `g j` journal, `g i` invoices,
  `g c` customers, `g b` reconciliation, `g r` reports, `g p` periods; `n` new on lists;
  `/` search; on the reconciliation screen the single keys of 5.2. Main builds the
  shortcut list per route. On `/journal/new` and any page with a `DataGrid` in view the
  list holds only shortcuts with `mod` or `alt`, because a focused grid cell is not a
  field and every single key would both fire a shortcut and start an edit; there the help
  opens from a header button and `Mod+/`. Shortcuts that must fire inside a field are
  marked `Shortcut.inInputs`. `Shortcut` has no Insert key; none is used. `ShortcutHelp`
  lists exactly the shortcuts the page listens to.
- Command palette: navigation to every screen the role has; actions (new entry, new
  invoice, import statement, reconcile, request close of last month, switch language,
  toggle dark; with S27 "Bills awaiting my approval"); a remote section with accounts, customers, invoices, entries and bank
  lines by number, name or amount (`CommandPalette.remote`, a ticket per query); the five
  last opened records.
- Saved views: journal, customers, invoices, and with S27 bills; stored per user as
  `SavedViews.encode` JSON; three locked built-in views per list (`SavedViews.asLocked`). On
  bills they are "Awaiting my approval", "Due this week" and "Approved, unpaid".
- Notifications: `NotificationCenter` in a `Popover` behind a bell, and as a page. The
  unread count is `Indicator.count` around the bell's `Button.iconOnly`. It is drawn also at
  zero, so the button stays the same element and keeps focus when the count changes.
  `Indicator.id` and the same id in the button's `aria-describedby` (through
  `Button.htmlAttrs`) make a keyboard user hear "Notifications, 3 new"; `Indicator.settings`
  gives the Norwegian text. Kinds: a close awaits your approval, your close request was
  approved or rejected, a bank import finished, n invoices became overdue today, a VAT term is due in
  7 days (S27 adds: a bill awaits your approval). Texts are built in the client from
  `title_code` and `params_json`.
- Audit: every write (COMMON 1.9); the audit screen and the History of each record.
- Unsaved changes: `LeaveGuard` on every form, on the journal grid and the split modal,
  and in the tail on the budget sheets.
- Accessibility: COMMON 2.8; tables keep amounts right-aligned through `Table.money`;
  status is never colour alone (badge text).
- Responsive floor 390 px (COMMON 2.4). The journal grid and the reconciliation split
  scroll inside their own container; the `Splitter` screens use `Splitter.stacked` below
  900 px.
- Errors: 401 ends the session in the model and returns to the same address after
  sign-in with the draft kept (C13); 403 the No access page or a toast for an action;
  404 Not found inside the shell; 409 `conflict` the resolver, a state code an `Alert`
  with the server's sentence and a Reload action; 422 on the fields; 500 and offline the
  failed state with retry and the draft kept.

---

## 8. Klar coverage

| Module | Where |
|---|---|
| Klar, Settings, Locale, Theme, Layout, Card, Text, Icon | everywhere |
| AppShell, SideNav, PageHeader, Breadcrumbs, Menu, Avatar, Link, Button, Kbd, Tooltip | frame |
| CommandPalette, ShortcutHelp, Shortcut, Toast, Popover, NotificationCenter, Indicator (the unread count on the bell), StatusPage | frame |
| Remote, RemoteView, Format, Ids, Date, Money, Search | everywhere; Search filters the loaded chart |
| ServerList, FilterBar, SavedViews, Rule, Table | all lists |
| DataGrid | journal entry: voucher entry with money columns, paste and a balance check; reconciliation split |
| Money, MoneyInput | every amount; payment and credit limit fields; `Ledger.Vat` (best showcase of exact multi-currency arithmetic) |
| Tree, Splitter, TreeSelect, Picking | chart of accounts; parent picker; reconciliation |
| ListItem | reconciliation lines (trailing amount, badge, accent), sign-in, search |
| ApprovalFlow | period close; bills (tail) |
| UploadQueue, Stepper | statement import |
| Form, Form.Spec, Form.Layout, Form.Submission, Form.Check, Validate | all forms; `Check.roundTrip` per form in elm-test |
| ConflictResolver, LeaveGuard | forms with a version |
| StateMachine, Timeline, AuditLog, Diff | invoice status; customer history; audit drawer |
| Stat, Chart (combo, bar, donut, sparkline) | dashboard, statements, customer |
| PermissionMatrix | roles |
| MaskedInput | organisation number; tail: bank account, IBAN, postal code |
| Select, MultiSelect, DatePicker, DateRangePicker, NumberInput, TextInput, TextArea, PasswordInput, InlineEdit, Switch, Checkbox, SegmentedControl, Radio | forms and filters |
| Modal, Drawer, ConfirmDialog, Overlay | payment, audit detail, new customer, confirmations |
| Tabs, Accordion, DescriptionList, Toolbar, Badge, Tag, Alert, EmptyState, ErrorState, Skeleton, Progress, SplitButton, Pagination | detail pages, checklist, lists |
| Tail: Budget (budget per account; no other application shows it), RuleBuilder and Sortable (bank rules), Compare (credit note), Chart line (rates) | S24b, S28, S30, S31 |

About 91 distinct modules in the core and 95 with the tail (Budget, RuleBuilder, Sortable,
Compare). Not used, on purpose: Kanban, TimeGrid, Workflow*, AiChat, AiReview, Markdown*,
CommentThread, Cascader, `WorkQueue` (nine other plans build a queue on it, and its rows
cannot show an amount: gap 8 and INDEX 3.1), Transfer, Recurrence*, Calendar, and `BulkBar` (it is for selections outside a `Table`,
CAP 2.14; Ledger's bulk actions are `Table.bulkActions` through `ServerList.target`, a
stated reading of COMMON 2.3 item 3).

Library gaps (each: what, the line for HANDOFF-B.md, the app-side fallback):

1. `DataGrid` shows no problem the server found on a cell. Request: an attribute to mark
   cells with a message. Fallback: the `Alert` with focus buttons of 5.1.
2. `DataGrid` cannot add or remove rows. Known (CAP 2.9). Fallback: app buttons and
   spare rows.
3. `DataGrid.choice` matches only a whole label. Request: a choice that matches on a
   prefix or a keyword, so "1920" could select "1920 Operating bank account". Fallback
   (the design): a text column with the code and a read-only name column.
4. `Tree` has no columns, so a balance beside an account is a description string and
   cannot be right-aligned. Request: a trailing slot per node. Fallback: description.
5. `Table.groupBy` is one level and client only; statements want subtotals inside groups.
   Request: nested groups or subtotal rows. Fallback: one level and `Stat` subtotals.
6. Server-mode footers cover one page. Fallback: totals from the server in a `Stat` row.
7. `ApprovalFlow` has no "returned for changes". Fallback: reject returns the document
   to its editable state and the comment is shown.
8. `WorkQueue` rows are plain strings (no amount column, no badge). Request: a trailing
   slot. Fallback (the design): `Splitter` + `ListItem` for reconciliation, and a saved
   view of the bills table for approvals (S27). Ledger uses no `WorkQueue`.
9. No print support in Klar. Fallback: the print routes of COMMON 1.19.
10. `ConflictResolver` values are text. Fallback: format money and dates, parse back.
11. `Form` does not bind `TreeSelect` or `DataGrid`. Fallback: `Form.outside`.
12. `StateMachine` has no disabled event, no per-role control and uses the event text as
    its label. Request: none needed if `view` without `onTransition` is a pure diagram;
    else a read-only attribute. Fallback: `Stepper` for the status, buttons in the header.
13. `Shortcut` cannot tell "a grid cell has focus" from "nothing has focus". Request: a
    way to make single-key shortcuts skip a focused `DataGrid`. Fallback: no single-key
    shortcuts on grid pages (section 7).
14. `Budget` (S24b): every column is an input and the user adds and removes rows, so the
    Account column cannot be a fixed list of accounts, a cell cannot carry a problem the
    server found, and there is a total for the calculated column only. Request: a read-only
    column, a problem per cell, a total per money column. Fallback: the server reads the
    account code at the start of the cell and the page lists refused lines in an `Alert`;
    totals per quarter come from the server with the saved budget.

---

## 9. Tests

Go (`server/*_test.go`, small seed built once per process, `pbkdf2Rounds = 1000`; target
110+ functions in the core, 142+ with the tail). Named, with the slice that adds each group:

- Frame I (S4): `TestMigrateFreshAndTwice`, `TestMigrateFromVersion2ThenEveryListAnswers200`,
  `TestHealth`, `TestSecurityHeaders`, `TestUnknownApiRouteIsJson404`,
  `TestEveryWriteNeedsItsPermission`, `TestSessionCookieAndExpiry`,
  `TestDeactivatedUserIsSignedOut`, `TestSignInThrottle`.
- Frame II (S5): `TestIdempotencyReplay`, `TestIdempotencyReuseIs422`,
  `TestIdempotencyMissingKeyIs400`, `TestFailedWriteStoresNothing`,
  `TestListInjectionAttempts`, `TestUnknownSortIs422`, `TestUnknownFieldIs400`,
  `TestNorwegianMessages`, `TestSeedEmptyHasNoDocuments`, `TestClockFixesToday`,
  `TestClockNeedsDemo`.
- Seed (S17): `TestSeedIsDeterministic`, `TestSeedSmallHasEveryStatusAndEdgeCase`,
  `TestSeedFinancialsArePlausible`, `TestSeededCheckDigitsAreValid`,
  `TestSeedDemoStateAroundToday` (the 14 lines and their order, last month's one open
  bank line; S20 adds the filed and open terms, S21 the checklist), `TestSeedFullVolumes`
  (skipped with `-short`).
- Invariants (one function each; a helper `checkInvariants(t, db)` runs them all after
  the seed and, from S23, after 300 ticker steps): `TestEveryEntryBalances` (S8),
  `TestPeriodBalancesEqualLines` (S8), `TestJournalNumbersHaveNoGap` (S10),
  `TestInvoiceNumbersHaveNoGap` (S12), `TestControlAccountsTieOut` (S12 receivables, S15
  bank identity), `TestBankMatchedMeansFullyAllocated` (S15),
  `TestVatReturnEqualsVatAccounts` (S20; before filing, after filing, and for the term
  after a filed one).
- Ledger (S8): `TestToBaseRoundsHalfAwayFromZero`, `TestSystemAccountCannotBeDeactivated`,
  `TestEnsurePeriodCreatesMissingMonth`, `TestAccountLinesRunningBalance`,
  `TestAccountLinesRefuseSortAndQ`, `TestTreeBalanceEqualsLedgerClosing`.
- Journal (S10): `TestPostNeedsBalance`, `TestPostFieldErrorsAreZeroBased`,
  `TestPostExpandsGrossVatLine`, `TestPostForeignCurrencyBaseBalances`,
  `TestPostRefusedInClosedPeriod`, `TestManualPostToControlAccountIs422`,
  `TestReverseMirrors`, `TestReverseFourEyes`, `TestEntriesCannotBeChanged`,
  `TestRateOnOrBefore`.
- Sales (S7, S12, S13): `TestCustomerConflictHasCurrent`, `TestCustomerOrgNoUnique`,
  `TestExportCsvRowsAndGuard`, `TestInvoiceVatPerRateGroupVectors`,
  `TestIssueAssignsNumberAndKid`, `TestIssuedInvoiceIsImmutable`, `TestKidCheckDigit`,
  `TestPaymentPartialThenFull`, `TestPaymentAboveOutstandingIs422`,
  `TestForeignPaymentInPartsLeavesNoResidue`, `TestForeignPaymentPostsExchangeDifference`,
  `TestFullCreditNote`, `TestBulkIssue`, `TestProductFillsAccountAndVat`,
  `TestForeignCustomerDefaultsTo52AndWarns`, `TestSalesUserOnlyOwnDrafts`,
  `TestSalesUserCannotSetAccount`.
- Bank (S14, S15, S16): `TestImportParsesNorwegianCsv`, `TestImportWindows1252`,
  `TestImportSkipsPreamble`, `TestImportFlagsDuplicatesByFingerprint`,
  `TestImportKeepsTwoEqualRowsOfOneFile`, `TestImportCommitIsIdempotent`,
  `TestImportBadDateIsRowProblem`, `TestSuggestKidExact`, `TestSuggestKidPartial`,
  `TestSuggestInvoiceNumberInText`, `TestSuggestCombination`,
  `TestSuggestExistingPayment`, `TestMatchTwiceIsConflict`, `TestUnmatchReversesPayment`,
  `TestAcceptExactOnlyScore100`, `TestBatchUndo`, `TestMatchSplitMustSum`,
  `TestMatchCreatesEntryWithVat`, `TestOverpaymentGoesToAdvance`, `TestSuggestTransfer`,
  `TestMatchForeignInvoiceImpliedRate`, `TestSearchByAmount`.
- Reports, VAT, close (S19, S20, S21): `TestTrialBalanceBalances`, `TestProfitLossCompare`,
  `TestBalanceSheetEquation` (at a date in each of the three seeded fiscal years),
  `TestDrillDownSumsAgree`, `TestVatTermsAndDueDates`, `TestVatFileLocksTerm`,
  `TestVatSettlementIsDatedToday`, `TestVatReverseChargeNetsToZero`,
  `TestSuggestVatPayment`, `TestChecklistBlocksRequest`, `TestCloseNeedsOtherUser`,
  `TestSubmitWithoutApproverIs409`, `TestRejectReopensWithComment`,
  `TestReopenNeedsAdminAndReason`, `TestReopenRefusedWhenLaterClosed`.
- Dashboard, admin, live (S18, S22, S23): `TestDashboardTiles`, `TestCashForecast`,
  `TestUsersLastAdmin`, `TestRolePermissionsTakeEffect`, `TestOwnPasswordChange`,
  `TestAuditListFilters`, `TestSimulate300StepsKeepsInvariants`,
  `TestTickerLeavesFreshInvoicesAlone`, `TestTickerStopsAt20OpenLines`, `TestChangesSince`,
  `TestNotificationsAreOwn`.
- Full seed (S34, skipped with `-short`): `TestListBudgets`, `TestDefaultListsUseIndexes`;
  and `TestEveryRouteIsHitByATest` (walks the route table against a recorder).
- Tail: S24b `TestBudgetPutReplacesAndBumpsVersion`, `TestBudgetStaleVersionIs409`,
  `TestBudgetRefusesBalanceSheetAccount`, `TestBudgetMonthsSumToQuarter`,
  `TestProfitLossAgainstBudget`; S25 `TestSupplierBankAccountMod11`; S26 `TestBillDuplicateSupplierNumber`,
  `TestBillApprovalOneStep`, `TestBillApproverIsNotAuthor`, `TestBillPostsOnFinalApproval`,
  `TestBillRejectReturnsToDraft`, `TestBillNumbersHaveNoGap`; S27
  `TestBillApprovalTwoStepsAbove`, `TestBillPayment`, `TestSuggestBill`,
  `TestBillsApproverMe`, `TestBillBulkApprovePerRow`; S28
  `TestRuleShapeWhitelist`, `TestRuleAutoApply`, `TestRuleRefusedPostingLeavesLineOpen`;
  S29 `TestAgedEqualsControlAccount`, `TestReminderTimingAndFee`, `TestReminderCancel`,
  `TestHoldExcludesFromRun`; S30 `TestPartialCreditNote`, `TestCreditBeyondRemainingIs422`,
  `TestRefundAfterCreditOfPaidInvoice`, `TestApplyAdvance`, `TestWriteOffPostsLossAndVat`;
  S31 `TestProductConflictHasCurrent`; S32 `TestVatCorrectedReturnPostsDifference`.

Elm (`tests/`, 30+ cases): `Route` round trip for every route; `Api.listUrl`;
`Api.toSubmission`; `Ledger.Vat` (gross split, per-rate-group VAT with the fourteen shared
vectors, the two large-amount cases); `Ledger.Balance` (totals and difference from grid
rows, base amounts, unknown codes); `Ledger.Kid`; `Form.Check.roundTrip` for the
customer, account and invoice forms (the tail adds supplier, bill, bank rule, product,
company, and `Ledger.Budget`: sheet rows to lines and back, the account code at the start
of a cell, an amount that does not parse).

Browser (`scripts/browser.test.mjs`, split by area when over 600 lines: `browser-bank`,
`browser-reports`, each listed for `apps.json`). The 16 common cases of COMMON 4.3 with
these choices: C4 on journal in S3, moved to invoices in S12; C5 and C6 on the customer
form; C7 on the customer form and again on the journal entry; C8 as Vera (auditor) and
Sara (sales, forbidden `/journal`); C11 keys only: sign in, `g c`, open a customer, edit,
save, `Mod+K`, "new invoice"; C15 the invoice CSV and `/print/invoice/:id`; C16 the "cash
at bank" tile. Ledger's core journeys, each ending in an assertion on the API:

- J1 Journal entry (S11): type six lines in the grid in EUR, unbalanced shows the
  difference and a disabled Save, "Balance on last line", `Mod+Enter`; the entry exists,
  base debit = base credit, the trial balance still balances. Also: `?` and `n` typed into
  a memo cell end up in the cell and no overlay opens.
- J2 Grid paste and errors (S11): paste the "Example to paste" text (a `ClipboardEvent`
  with a `DataTransfer`, see S11), in English and in Norwegian number format; change one
  code to 9999: the Alert names it and its button focuses the cell; fix; then deactivate
  one used account through the API as another user and save: the server's 422
  `lines.N.account` appears with a focus button; fix; saved.
- J3 Invoice life (S13): draft with two products and a discount, issue (number is last +
  1, KID valid), part payment, rest; status paid; the receivable account moved by the
  gross and is back at its start.
- J4 Credit in full (S12): credit an issued invoice from its page; both documents link
  to each other; the original cannot be edited (the API says 409 `notDraft`).
- J5 Reconcile (S15): open the workbench, "Accept n exact matches", Undo the batch, accept
  again; `m` on the two-invoice line; `m` on the "Already in the ledger" line and assert
  that no entry was added; the open count and the invoices' status follow each step.
- J6 Import (S14): upload the `cp1252` sample, see æøå right, correct one mapping,
  commit; upload the same file again: 0 new.
- J7 Create and split (S16): `c` on the Telenor line to 6900 with code 1: the entry has a
  generated VAT line; split the overpayment line: invoice + advance; Unmatch it from the
  Matched view; the line is open again and the payment is reversed.
- J8 Close (S21): last month's checklist has one failing item; follow its link, fix it;
  request as Anna; Anna's Approve is disabled with a reason and the API says 403; Kari
  approves; a posting into the month is refused with the period's name; Ingrid reopens
  with a reason.
- J9 VAT (S20): open the last ended term, the return's total equals the VAT accounts;
  code 3 opens its lines; file it as Kari (typed confirmation); the box still shows 0; a
  coded posting dated in the term is refused.
- J10 Drill-down (S19): profit and loss, click an amount, the account ledger shows the
  same sum, click a line, the entry, click the source, the invoice.
- J11 Norwegian and dark (S13, extended S33): J3 in Norwegian and dark mode; amounts use
  a comma and a space; the print page of `K-000007`'s invoice is light and English.
- J12 Keys only (S24): J5's first two steps and J8's approval without the mouse.
- J13 Empty company (S18): a server of its own on `--seed-size empty`; every navigation
  route shows an empty state with an action, no error state, and no chart over zero data.
- J14 Demo script (S35, `scripts/browser-demo.test.mjs`): the eight steps of section 1,
  in English and in Norwegian.

Tail journeys: T0 Budget (S24b): open this year's budget, change Q1 of account 3000, the
line's year and the sheet's total follow, save, reload: the value is there and the API
agrees; profit and loss for January-March with the comparison Budget shows that account's
budget equal to the saved Q1; as Vera the sheets have no inputs. T1 Bill approval (S27):
Anna enters a bill above the threshold and submits; Kari opens "Awaiting my approval" from
the "For you" card, sees the bill with its gross, selects it and presses "Approve selected";
Ingrid approves step 2 on the bill's page; the entry is posted. T2 Bank rule (S28): from a
line coded by hand, "Create rule from this", test count > 0, apply. T3 Reminder run (S29): select all first reminders, send; each invoice's
level is 1 and its outstanding grew by the fee; a held invoice was left out. T4 Partial
credit and refund (S30). T5 Products (S31): change a price, a new draft picks it up. T6
Corrected VAT return (S32).

Total in the core: 16 common + 14 journeys = 30 cases; with the tail 37. Keyboard-only is
C11 and J12; Norwegian + dark is C9, C10, J11, and in S33 the route sweep C3 runs a
second time in Norwegian + dark.

---

## 10. Slices

Every slice: read COMMON 3 first; both languages for every new string (client and
server); every new write audited, idempotent and in `TestEveryWriteNeedsItsPermission`;
every new list and report route in `TestMigrateFromVersion2ThenEveryListAnswers200`;
every new screen added to the route sweep C3 and to the navigation; SPEC, README and
FINDINGS updated; files within the size limits; the seed (all three sizes) extended for
new tables in the same slice, with `checkInvariants` green. "Verify" means the commands
of COMMON 3.6, with the named `-run` pattern while working. "Must not touch" always
includes everything outside `apps/ledger/` and committed migrations; only additions are
listed. A slice builds only the actions whose target exists; "Adds to earlier screens"
lists the links a slice puts on screens built before it. Sizes: each slice is planned at
1 000-2 200 new or changed lines and at most three screens.

**S3 Browser harness first, then client conformance.** Model: sonnet. Goal: the app is
driven in a browser before anything is refactored, and then the frame, the routes and the
four lists follow COMMON 1.13 and 1.15, with the thirteen built screens unchanged for the
user. Starts from `f3bc9d6`: the file table of section 0. Step 1 (first 30 minutes):
`scripts/server.mjs` (uses `apps/testkit/app.mjs` if the orchestrator has written it; if
absent, the helpers of COMMON 4.1 at the top of `server.mjs` with exactly those names) and
`scripts/browser.test.mjs` with C1 and C3 passing against the app as it is, C3 over all
thirteen screens. Step 2, the frame: `Route.elm` with `Url.Parser`, `parse`, `href` and
`title` (recipe 10) for the 20 routes that exist, and every `#/` link in `src` changed to
`Route.href`; `/` redirects to `/journal` until S18; `Context.elm` (with `meta`); `Main.elm`
from 947 lines to under 600 with the `Out` union, by moving the sign-in form to
`Page/SignIn.elm` and the settings page to `Page/Settings.elm`; `Page/NotFound.elm` and
`Page/NoAccess.elm`; `Page/Lists.elm` split into `Page/Accounts.elm`, `Page/Journal.elm`,
`Page/Customers.elm` and `Page/Invoices.elm`, one list each; `Api.elm` from 678 lines to
transport only, with `Api/Session.elm`, `Api/Accounts.elm`, `Api/Journal.elm`,
`Api/Customers.elm` and `Api/Invoices.elm`; a new `Copy.elm` with the shared texts as
functions, and `Copy/Shell.elm` and `Copy/Lists.elm` for the modules this slice writes; the
navigation loses Dashboard, Reconciliation, Periods, Reports and Audit until their slices; a
document title per route. The five page modules of S2b (`Page/Account.elm`,
`Page/Customer.elm`, `Page/Entry.elm`, `Page/EntryForm.elm`, `Page/Invoice.elm`, 2 848
lines) are changed only as far as they must be to compile: imports, links and the `Context`
argument. They keep their texts in the `Key` union, which moves unchanged to
`Copy/Legacy.elm`. Each is replaced by its own slice (S7, S9, S10, S11, S12), and S12
deletes `Copy/Legacy.elm`. This is a stated, temporary deviation from COMMON 1.13:
converting pages that are about to be rewritten does not fit the run. Step 3: C4 on the
journal list; `SPEC.md` rewritten from this plan (sections 1-3 in at most 150 lines, the
screen table with a state per screen, the five S2b pages as `partial`); `package.json`
scripts of COMMON 1.20, with `verify` leaving out `test:elm` until S6 adds `tests/` (COMMON
1.20, last sentence). Server: none (the static fallback to `index.html` exists). Done
when: `npm run build` passes; C1, C3 and C4 pass, and C4 reloads `/journal?page=2` to page
2; a browser case opens `/no-such-page` and sees Not found inside the shell; no Elm module
is over 800 lines and `Main.elm` is under 600; a grep for `"#/` in `src` finds nothing; a
grep for `Copy.Legacy` in `src` finds exactly the five S2b page modules; klar-lint prints 0
findings. Verify: build, lint, elm-format, the browser file. Report for the orchestrator:
the `apps.json` lines. Must not touch: `server/`.

**S4 Server frame I: routes, permissions, roles, users, sessions.** Model: sonnet. Goal:
the server has the route table, the 30 permissions and five roles of section 2, hashed
sessions and the demo users. Server: split `http.go` into `http.go` and `routes.go` (the
table, with `upload` and permission per route); `c.now()`; the permission map and
`can`/`require`; one migration, without rebuilding `users`: `ALTER TABLE users ADD COLUMN
role2 TEXT NOT NULL DEFAULT 'auditor'`; `UPDATE users SET role2 = CASE role WHEN 'viewer'
THEN 'auditor' ELSE role END`; `ALTER TABLE users DROP COLUMN role` (allowed: the CHECK
belongs to the dropped column); `ALTER TABLE users RENAME COLUMN role2 TO role`; `ADD
COLUMN password`, `version`, `created_at`, `last_login_at`; `UPDATE users SET password =
'pbkdf2$100000$' || lower(hex(salt)) || '$' || lower(hex(hash))`; `DROP COLUMN salt`,
`DROP COLUMN hash`; `DROP TABLE sessions` and create it with `token_hash`; rename
`revision` to `version` on the three tables that have it. Nine demo users; session token
stored as SHA-256, `SameSite=Strict`, no bearer header; throttle; `/api/session`,
`/api/health`, `/api/demo-users`; security headers; Origin check; JSON 404 under `/api/`.
`server/testdata/v2.sql`. Client: `version` in decoders and saves, `/api/session`, demo
users on the sign-in page. Done when: the nine Frame I tests of section 9 pass; the 13 old
tests still pass; `go vet` and `gofmt -l` are clean; C1 passes for all eight active demo
users; `http.go` and `routes.go` are under 600 lines. Verify: `-run
'TestMigrate|TestHealth|TestSecurity|TestUnknownApi|TestEveryWrite|TestSession|TestDeactivated|TestSignIn'`,
then the `-short` run and the browser file. Must not touch: page modules beyond the
decoder changes; list and idempotency code (S5).

**S5 Server frame II: idempotency, lists, messages, seed sizes, harness.** Model: sonnet.
Goal: the rest of COMMON 1.2-1.13 on the server, and tests that are fast. Server: one
migration (recreate `idempotency` per user with body hash; `audit_log.summary` and
`.idempotency_key`); the wrapper per COMMON 1.8 with the multipart branch for `upload`
routes; `list.go` with 422 on an unknown sort, filter value or date; `DisallowUnknownFields`;
0-based line errors; `messages.go` with `c.say` and Norwegian for every existing message;
`seedSize` struct with `emptySeed`, `smallSeed`, `fullSeed` and `--seed-size`; `--clock` as
in section 6 (`c.now()` of S4 reads it, the seed's `today` comes from it, and the server
refuses it without `--demo`); `scripts/server.mjs` passes the test clock from now on; flags
`--simulate` and `--simulate-interval` parsed (no ticker yet); `stmtTx`; `harness_test.go`
with the seed-once-and-copy harness and `checkInvariants`; tests split per area under 600
lines; `invoices.go` split under 600. Client: `Accept-Language` header from the settings;
0-based line keys where the journal form reads them. Done when: the eleven Frame II tests
pass; the whole `-short` run takes under 60 s with other lanes working (the report states
the seconds before and after the harness change); no Go file over 600 lines; a request
with `Accept-Language: nb` gets Norwegian messages in three areas; the server started with
`--seed-size empty` in a Go test has users and accounts and no invoices. Must not touch:
the schema of domain tables.

**S6 Preferences, settings page, elm-test, common cases.** Model: sonnet. Goal:
preferences are stored per user and what the first wider browser run shows is fixed.
Server: `preferences` table, in `GET /api/session`, `PUT /api/preferences`. Client:
settings page with language, mode, density and theme, applied at once and stored
(`Settings.encodePreferences`, `Settings.preferencesDecoder`); `savePreferences` port in
`boot.js`. Tests: C2, C9 (what exists), C10, C12 added to the browser file;
`tests/RouteTest.elm`, `tests/ApiTest.elm` (10+ cases); `elm.json` test dependencies as
`apps/calendar/elm.json` (copied by hand, no `elm install`); `package.json`: `verify` now
runs `test:elm` (`(cd $APP && npm run test:elm 2>&1 | tail -30)` is the lane's command from
here on). Done when: the browser file passes alone in under 4 minutes
with 7 cases; `elm-test` passes with 10+ cases; language, mode and density survive a
reload and a new sign-in (C9, C10); every problem the run showed is fixed or listed in
FINDINGS. Report for the orchestrator: `apps.json` gets `"format": ["src", "tests"]`.

**S7 Customers: the reference list, detail and form.** Model: opus. Goal: one list, one
detail page and one form built to the full bar, as the pattern every later slice copies.
Server: migration (customer columns incl. `language`, backfilled from the country;
`saved_views`); list with figures (outstanding, overdue as subqueries on indexed
columns); detail with figures and trail; statement; create and update with all rules;
`/api/views/:list`; `export.go` and the customers export. Client: `Page/Customers.elm`
(ServerList, filter bar, saved views, address query), `Page/Customer.elm` (tabs Overview,
Invoices, Statement, History), `Page/CustomerForm.elm` (Form.Spec, MaskedInput, 409
resolver, LeaveGuard), `Api/Customers.elm`, `Copy/Customers.elm`, `Ui` helpers (money
cell, status badge, page frame). A section "Patterns" in `SPEC.md`: 40 lines that name
the files to copy for a list, a detail page, a form, a CSV export and their tests. Done
when: C5, C6, C7 pass on the customer form; the CSV has `total` + 1 lines and guards the
`=` row (`TestExportCsvRowsAndGuard`); `TestCustomerConflictHasCurrent` and
`TestCustomerOrgNoUnique` pass; the saved view survives a reload (browser);
`Form.Check.roundTrip` passes for the form; the three customer routes are in C3;
`Page/Customer.elm` of S2b is deleted (this slice takes its decoders and its resolver
wiring, not its layout) and no customer module imports `Copy.Legacy`.

**S8 Ledger foundation on the server.** Model: sonnet. Goal: the ledger's data model is
ready for VAT, sub-ledgers and fast reports; no new screen. Server: migration: `name_nb`,
`vat_code`, `system_key` on accounts (backfill `system_key` by code; `INSERT OR IGNORE`
the system accounts the old chart lacks); `vat_codes` with its 13 rows;
`periods.fiscal_year` (backfilled from `start_date`); `journal_lines` additions
(`entry_date` backfilled from the entry, `vat_code`, `vat_base`, `generated`,
`customer_id` backfilled for lines on 1500 from the invoice or payment behind the entry);
`period_balances` filled by `INSERT ... SELECT`. Code: `toBase` fixed for negative
amounts; `postEntry` keeps `period_balances`, copies `entry_date`, calls `ensurePeriod`;
handlers use `system_key`; the 110-account chart in `seed_chart.go` in two languages;
`/api/meta`; tree with balances at a date; account lines with opening, closing, running
balance, fixed order, and its export. Client: only decoder changes so the accounts list
still works. Done when: the six Ledger tests of section 9, `TestEveryEntryBalances` and
`TestPeriodBalancesEqualLines` pass; `TestMigrateFromVersion2ThenEveryListAnswers200`
covers the new routes; `GET /api/accounts/:id/lines?sort=amount` answers 422; the `-short`
run is green; the existing browser cases still pass. Must not touch: invoice posting
amounts (only the account lookup changes).

**S9 Chart of accounts, account ledger, account form.** Model: sonnet. Goal: screens 3, 4
and 5. Client: `Page/Accounts.elm` (Splitter, Tree with `withKeywords`, detail pane with
sparkline and last ten lines), `Page/AccountLedger.elm` (the rules of screen 4),
`Page/AccountForm.elm` (TreeSelect through `Form.outside`, 409 resolver), `Api/Accounts.elm`
extended; S2b's `Page/Account.elm` is deleted. Server: only what the screens show to be
missing. Done when: a browser case
types "1920" in the tree filter and lands on the bank account, opens its ledger, and the
ledger's closing balance equals the tree's balance for the same date; the ledger has no
sortable header and no search box; setting the counterparty filter hides the running
balance; the account form passes a C5-style case (duplicate code lands on the field) and
`Check.roundTrip`; a system account's locked fields say why; the CSV link answers
`total` + 1 lines.

**S10 Journal: posting rules, rates, list, entry page, reversal.** Model: sonnet. Goal:
the posting endpoint has VAT and the control-account rule; screens 6 and 7. Server:
migration (`exchange_rates`, `reversed_by_id`; seed rates for 24 months); the two rate
read routes; `vat.go` (`splitGross`, the vectors file with the first six vectors);
`POST /api/journal` with VAT codes, gross split, generated lines, refusal of control
accounts, journal number taken in the transaction; reversal rules; list filters incl.
number range and amount in `q`; journal export. Client: `Page/Journal.elm` polished (saved
views, filters, row menu with open and reverse), `Page/JournalEntry.elm`, which replaces
S2b's `Page/Entry.elm` (deleted). S2b's `Page/EntryForm.elm`, a `Form` with `Spec.rows`,
stays as the way to post an entry until S11 replaces it; S10 only keeps it compiling. Done when: the
ten Journal tests and `TestJournalNumbersHaveNoGap` pass; C7 passes on reversing an entry
(two fast confirms, one reversal); the entry page shows NOK beside the entry currency and
marks generated lines; a reversal by its own author is refused with the reason shown;
`/journal?source=manual` survives reload.

**S11 Journal entry grid.** Model: opus. Goal: screen 8 as in 5.1. Client:
`Page/JournalNew.elm` (under 800 lines; S2b's `Page/EntryForm.elm` is deleted),
`src/Ledger/Vat.elm`, `src/Ledger/Balance.elm`
with elm-tests (all fourteen vectors), the route's shortcut list without single keys,
"Copy to new" on the journal row menu and the entry page. Server: the vectors file
completed; nothing else unless the editor shows a gap. Browser: J1 and J2. Paste recipe
for J2: focus a cell, then `page.evaluate` a `new ClipboardEvent('paste', { clipboardData:
dt, bubbles: true, cancelable: true })` on `document.activeElement`, with `dt = new
DataTransfer()` holding `text/plain`; if the grid ignores a synthetic event, record it in
FINDINGS and assert the same rows through typed input. Done when: J1 and J2 pass (or J2
with the recorded fallback); `Mod+Enter` saves while a cell is being edited; a typed `?`
lands in the memo cell; an unknown code is listed with a working focus button; the Elm
and Go vector tests hold the same fourteen cases; FINDINGS says which of gaps 1, 2, 3 and
13 were met.

**S12 Invoices I: list, detail, issue, payments, full credit, print, KID, company.**
Model: sonnet. Goal: screens 12 and 13 and the print document. Server: migration
(`company` with row 1; invoice additions incl. `kid`, `base_claim`, `base_settled`
backfilled from what S1 posted; `invoice_lines.account_id`, `vat_code` backfilled;
`payments.rate_ppm`); cores `issueCore`, `payCore`, `creditCore` taking `(db, actor, now,
...)`; VAT per rate group (3.4) for new documents; KID; invariant 4b in pay and credit;
`/api/invoices/summary`; bulk issue with the bulk body; the invoices export; company in
`meta`. Client: `Page/Invoices.elm`, `Page/Invoice.elm` with `Ledger/Actions.elm`,
`/print/invoice/:id` in the customer's language, `print.css`, the `printPage` port; S2b's
`Page/Invoice.elm` and `Copy/Legacy.elm` are deleted. Adds
to earlier screens: the Invoices tab of the customer page lists and links invoices.
Done when: C4 moved to invoices and passing; C15 and J4 pass; `TestIssueAssignsNumberAndKid`,
`TestInvoiceNumbersHaveNoGap`, `TestIssuedInvoiceIsImmutable`, `TestPaymentPartialThenFull`,
`TestForeignPaymentInPartsLeavesNoResidue`, `TestFullCreditNote`, `TestBulkIssue` and
`TestControlAccountsTieOut` (receivables) pass; bulk "issue drafts" works over "all
matching" (browser); the print page under print media has no navigation and shows gross,
KID and "Org.nr."; the status diagram shows no button; a grep for `Copy.Legacy` in `src`
finds nothing.

**S13 Invoice editor with products.** Model: opus. Goal: screen 14 as in 5.6. Server:
migration (`products`, no reference rows: the seed fills it; `quantity_milli`, `unit`,
`discount_bp`, `product_id` on lines, backfilled); `seed_sales.go` gets 320 products (30
at small) and seeded lines use them; `GET /api/products`; draft create/update/delete with
the rules of section 6, the VAT default by country, `warnings`, `notYours`, and "account
and VAT code come from the product when the user lacks `ledger.read`". Client:
`Page/InvoiceEditor.elm` (Spec.rows, product picker, totals card with `Ledger.Vat`, the
new-customer modal; if the modal is not done by minute 55 it is left out and the report
says so), `Api/Products.elm`. Adds to earlier screens: "New invoice" on the invoices list
and the customer page; Edit and "Copy to new draft" on the invoice page. Done when: J3
and J11 pass; `TestProductFillsAccountAndVat`, `TestForeignCustomerDefaultsTo52AndWarns`,
`TestSalesUserOnlyOwnDrafts`, `TestSalesUserCannotSetAccount`,
`TestInvoiceVatPerRateGroupVectors` pass; the invoice form's `Check.roundTrip` passes;
signed in as Sara the editor has no account column (browser); C6 passes on a draft invoice.

Plan correction (B19 L21): `quantity_milli` is not built and quantity stays whole (1 to 1 000 000). Every product and service line in the catalogue sells in whole units (hours, pieces), the server and the editor round-trip a whole quantity, and fractional quantities would change the net and VAT rounding rule shared by client and server; add thousandths only when a product needs them (S31).

**RA Repair and catch-up 1.** Model: sonnet. Goal: nothing left behind by S3-S13. Work:
every item under "Discovered", every "left:" on a `[~]` line of S3-S13, every open entry
in FINDINGS that has an app-side fix, every skipped or flaky browser case; then the route
sweep at 390 px and in Norwegian for the screens built so far. If the lists are empty,
mark the line `[~] nothing to repair` within ten minutes and take the next slice in the
same run. Done when: the three lists are empty or each remaining item has a reason; the
`-short` run and the browser file pass twice in a row.

**S14 Bank I: accounts, statements, CSV import.** Model: sonnet. Goal: screens 15 and 16.
Server: migration (the bank tables with their backfills and three bank accounts by
`INSERT OR IGNORE`); `csvparse.go` (encoding, preamble, separator, dates, decimal comma,
column guess); staging, mapping, commit, discard; the three sample variants; bank
accounts with the figures of invariant 4c; the upload route with the multipart rule of
section 6; seed of the accounts and their lines. Client: `Page/Bank.elm`,
`Page/BankImport.elm` with `UploadQueue` per recipe 9, `Api/Bank.elm`. Done when: J6
passes; the seven import tests pass; a file with a bad date shows the problem on its row
and that row is not imported; the route walkers pass with the upload route; the existing
`/api/bank` client code is gone or moved to `/api/bank/transactions`; the bank card shows
the four figures of screen 15.

**S15 Bank II: matching engine and reconciliation workbench.** Model: opus. Goal: the
workbench with accept, ignore, undo and batch accept. Server: migration (`bank_matches`
with kinds `payment`, `existing`, `entry`, `transfer`, and one row of kind `payment`
backfilled for every legacy line that has `payment_id`; `payments.reversed_entry_id`);
`match.go` (scores 100, 95, 90, 85, 80, 70 with the same-currency rule and the 12-invoice
bound); `matchCore` with parts of kind `payment` and `existing`; unmatch; ignore and
restore; accept-exact with `batch_id` and batch undo; `GET .../suggestions` and
`GET /api/bank/transactions/:id`; the bank part of `TestControlAccountsTieOut`. Client:
`Page/Reconcile.elm` plus `Ledger/Suggest.elm` for the pure parts (Splitter, ListItem
list, cards, keys `j k m 1-5 i u`, Undo toast, the batch button with its confirmation).
Adds to earlier screens: "Reconcile" on the bank page; the "exact match" count and button
on the import review step. Done when: J5 passes; the ten S15 bank tests of section 9
pass (`TestSuggest*` except transfer, `TestMatchTwiceIsConflict`,
`TestUnmatchReversesPayment`, `TestAcceptExactOnlyScore100`, `TestBatchUndo`,
`TestBankMatchedMeansFullyAllocated`); each row shows the amount right-aligned and the
best suggestion as a badge; after `m` the next line is selected and focus is in the list;
accepting an "Already in the ledger" suggestion adds no journal entry; suggestions for a
line answer under 100 ms at the small seed. Must not touch: the scoring table (it is the
whole specification; no fuzzy matching beyond "contains").

**S16 Bank III: create entry, split, find, transfers, matched and ignored lines.** Model:
sonnet. Goal: every bank line can be reconciled. Server: parts of kind `entry` (account,
VAT code, memo; gross split by `vat.go`) and `transfer` (score 40); the rest of an
overpayment to `customer_advance`; the foreign-invoice rule with the implied rate; amount
in `q` for bank lines and invoices. Client: the `c` modal, the `s` split modal with its
small `DataGrid`, `f` find, the Open / Matched / Ignored control with Unmatch and Restore
in the detail pane. Adds to earlier screens: the journal entry page links to its bank
line. Done when: J7 passes; `TestMatchSplitMustSum`, `TestMatchCreatesEntryWithVat`,
`TestOverpaymentGoesToAdvance`, `TestSuggestTransfer`, `TestMatchForeignInvoiceImpliedRate`,
`TestSearchByAmount` pass; with all 14 seeded lines reconciled in a Go test the bank
identity holds and the open count is 0; the split modal refuses parts that do not sum,
with the difference shown.

**S17 The seed: volumes, habits, ratios, speed.** Model: sonnet. Goal: the company of 3.5
at all three sizes; no new screen. Server: `seed*.go` rewritten to the numbers, habits,
ratios and the state around today of 3.5, posting only through cores on `stmtTx`
(`issueCore`, `payCore`, `creditCore`, `matchCore`, `postEntry`); purchases, rent,
salaries as matched bank lines with kind `entry`; the opening entry; periods closed by a
direct, checked status change until S21 replaces it with `closeCore`; VAT terms left
unfiled and VAT payments left out until S20 adds both; partial indexes on
`journal_lines.customer_id`. Done when:
`TestSeedIsDeterministic`, `TestSeedSmallHasEveryStatusAndEdgeCase`,
`TestSeedFinancialsArePlausible`, `TestSeededCheckDigitsAreValid`,
`TestSeedDemoStateAroundToday` pass; `checkInvariants` is green on the small seed;
`TestSeedFullVolumes` exists, logs seconds and megabytes and fails above 15 s / 80 MB;
the report asks the orchestrator to run it and states the measured ratios at the small
seed; the small seed builds in under 1 s; every browser case still passes (stable names
from 3.5 are in the README). Must not touch: handler behaviour.

**S18 Dashboard.** Model: sonnet. Goal: screen 2. Server: one endpoint per tile and
chart (eleven), each from `period_balances` or an indexed query; the forecast rule of
screen 2. Client: `Page/Dashboard.elm` with a `Remote` per tile (recipe 3), drill-down
links, the sales variant, the empty-company state; `/` no longer redirects. Browser: J13
(empty seed sweep) and one case that blocks a tile's endpoint and sees the others drawn
and that tile's retry work. Done when: `TestDashboardTiles` and `TestCashForecast` pass;
J13 passes on every route built so far; a chart click opens a filtered list whose total
equals the bar's value; the "bank lines to reconcile" tile says 14 on the small seed;
Sara sees three tiles and no ledger figure.

**S19 Statements with drill-down.** Model: sonnet. Goal: screens 18-20 as in 5.5.
Server: the three statements from `period_balances` with comparison, the equity lines
computed, their exports. Client: `Page/TrialBalance.elm`, `Page/ProfitLoss.elm`,
`Page/BalanceSheet.elm`, `/print/report/trial-balance`; a Reports group in the
navigation. Done when: J10 passes; `TestTrialBalanceBalances`, `TestProfitLossCompare`,
`TestBalanceSheetEquation`, `TestDrillDownSumsAgree` pass; the balance sheet shows
"Balanced" at a date in each seeded year; "same period last year" shows last year's
figures, not zeros; every amount is a link whose target shows the same sum (browser, three
samples).

**S20 VAT return per term.** Model: opus. Goal: screens 21 and 22 as in 5.4. Server:
migration (`vat_returns`); terms computed from dates; the return from journal lines; the
lines list; `fileVatCore` with the settlement entry dated today and the lock; score 75 in
the engine and `paid_entry_id`; the seed files every term before the last ended one (the
settlement dated a few days before the due date) and pays it through a matched bank line
on the due date, with `TestSeedFinancialsArePlausible` still green; check that invoice posting (S12) and bank entries
(S16) write codes and `vat_base`. Client: `Page/VatTerms.elm`, `Page/VatReturn.elm`,
`/print/vat/:term`. Adds to earlier screens: the dashboard VAT tile links to the open
term. Done when: J9 passes; `TestVatReturnEqualsVatAccounts` (three situations),
`TestVatTermsAndDueDates`, `TestVatFileLocksTerm`, `TestVatSettlementIsDatedToday`,
`TestVatReverseChargeNetsToZero`, `TestSuggestVatPayment` pass; the reconciliation box
shows 0 for every term of the small seed, before and after filing; the page says nothing
is sent to an authority.

**S21 Period close workspace.** Model: opus. Goal: screens 23 and 24 as in 5.3. Server:
migration (period columns, `period_approvals`); the checklist; `closeCore`; request,
approve, reject, reopen with the pool rule and 409 `noApprover`; the snapshot; the seed
closes periods through `closeCore`. Client: `Page/Periods.elm`, `Page/Period.elm`. Adds
to earlier screens: the "Close status" card and the close in "For you" on the dashboard;
the journal entry page shows its period's status as a link. Done when: J8 passes; the six
close tests pass (`TestChecklistBlocksRequest`, `TestCloseNeedsOtherUser`,
`TestSubmitWithoutApproverIs409`, `TestRejectReopensWithComment`,
`TestReopenNeedsAdminAndReason`, `TestReopenRefusedWhenLaterClosed`); at the small seed
last month's checklist has exactly one failing item; a close requested after the 15th
shows Overdue in the flow (a Go test with the clock at the 20th asserts the due date the
flow is given); a closed period shows "Totals unchanged since close".

**RB Repair and catch-up 2.** As RA, for S14-S21, plus: run the demo script's steps 1-7
as far as built through the browser library and fix what stumbles.

**S22 Administration: audit log, users, roles, profile.** Model: sonnet. Goal: screens
25-27 and the profile part of 28. Server: migration (`role_permissions` filled from the
map; cache with reload); users routes with the last-admin and not-self rules; roles
routes; audit list filters and export; profile and own password. Client: `Page/Audit.elm`
(drawer with `Diff.fields`), `Page/Users.elm`, `Page/Roles.elm` (`PermissionMatrix`),
settings profile card. Done when: C8 passes for auditor and sales; `TestUsersLastAdmin`,
`TestRolePermissionsTakeEffect`, `TestOwnPasswordChange`, `TestAuditListFilters` pass;
removing `invoice.issue` from sales hides the button after reload and the API answers 403
(browser, then restored); the audit drawer shows a field-level diff of a customer edit.
Fallback: if the editable matrix is not done by minute 50, ship it read-only (the PUT
route and its test stay) and say so in the report.

**S23 Live data on the server: ticker, changes, notifications, search.** Model: sonnet.
Goal: the company moves and the server can tell the client. Server: migration
(`notifications`); `ticker.go` and `simulateStep` with the events and rules of section 6;
`/api/changes`; notification writes in the close, import and VAT handlers and a daily
"became overdue" step; the notification routes; search by kind with amounts. Client:
polling in Main (`onVisibilityChange`, 10 s) that refreshes the pages named, without a
visible control yet. Done when: `TestSimulate300StepsKeepsInvariants`,
`TestTickerLeavesFreshInvoicesAlone`, `TestTickerStopsAt20OpenLines`, `TestChangesSince`,
`TestNotificationsAreOwn` pass; C16 passes on the cash tile with focus kept in a search
field; a refresh from polling does not close an open modal (browser case on the payment
modal); 300 steps take under 5 s in the test.

**S24 Shell: palette, shortcuts, bell, Live mark.** Model: sonnet. Goal: the frame of
section 7, screens 29 and 30. Client: `CommandPalette` with navigation, actions, the
remote section and recents; `Page/Search.elm`; `ShortcutHelp` and the `g` sequences with
the per-route list; the bell (`Popover` + `NotificationCenter`, the unread count as
`Indicator.count` wired as section 7 says) and
`Page/Notifications.elm`; the Live mark with pause. Server: only gaps. Done when: C11,
C13 and J12 pass; `?` lists the shortcuts of the current page and, on `/journal/new`,
only the `Mod` ones; the palette finds an invoice by number and by amount; a
notification opens its record and is marked read in the API; the bell button's
`aria-describedby` names an element whose text is "1 new" after one notification and empty
at zero, and the button is the same element before and after; pausing Live stops the
polling (no `/api/changes` request for 15 s in the browser).

**S24b Budget per account** (tail, taken first). Model: sonnet. Goal: screen 37, and the
profit and loss read against the budget. Server: migration (`budgets`, `budget_lines`);
`budget.go` with the two reads and the PUT of section 6 (audited, idempotent, versioned);
`monthBudget`, which spreads a quarter over its three months by largest remainder;
`compare=budget` in the profit and loss and in its export; the seed of 3.5 at the small and
the full size (the empty seed has no budget). Client: `Page/Budget.elm` with two
`Budget.State`s (`Budget.init "budget-income" Money.nok` and `"budget-costs"`), the columns
and formula of screen 37, `Budget.title`, `Budget.totalLabel`, `Budget.settings` and
`Budget.readOnly`; `src/Ledger/Budget.elm`, pure: API lines to `Budget.row`s, and back
through `Budget.rows`, `Budget.cellValue` and `Money.parse`, the account code being the
digits at the start of the Account cell; `Api/Budget.elm`, `Copy/Budget.elm`; `LeaveGuard`
on a changed sheet. Adds to earlier screens: "Budget" in the Reports group of the navigation
and in the palette; the Budget choice of the comparison control on the profit and loss
(5.5). Done when: T0 passes; the five S24b tests of section 9 pass; at the small seed `GET
/api/budgets/<this year>` answers a line for every postable income and cost account, and for
each the twelve month budgets sum to its four quarters; on the page the Year of a line
equals Q1 + Q2 + Q3 + Q4, and an emptied amount blocks Save with the sheet's own message; a
PUT with a balance sheet account answers 422 `lines.N.account` and the page lists that line;
for a range that is not whole months the Budget choice is disabled with its reason;
`/budget/<next year>` shows the empty state with both fill buttons; the route is in C3.
Fallback: if five columns or the nested `Budget.add` formula do not behave, use the columns
Account, Per month and Months with `Budget.multiply "months" (Budget.amount "monthly")`,
store equal quarters, and record it in FINDINGS. Must not touch: the S19 statements beyond
the comparison choice; `period_balances`.

**S25 Suppliers** (tail). Model: sonnet. Goal: screens 31-33 by the S7 pattern. Server:
migration (`suppliers`; `journal_lines.supplier_id` with its partial index); CRUD, list
with figures, export; seed: 400 suppliers (12 small), of which about 40 domestic and 25
foreign goods suppliers named as the bank counterparties the seed already uses. Client:
the three pages, `Api/Suppliers.elm`. Done when: a C5-style and a C6-style case pass on
the supplier form; `TestSupplierBankAccountMod11` passes; the export has `total` + 1
lines; `Check.roundTrip` passes.

**S26 Bills: entry, one-step approval, posting** (tail). Model: sonnet. Goal: screens
34-36 with a working path from entry to a posted bill. Server: migration (`bills`,
`bill_lines`, `bill_approvals`); CRUD, submit (seats from the pool, 409 `noApprover`),
void, approve and reject with one step, posting on approval through `approveBillCore`
(invariant 4b for `ap`), `/api/bills/summary`, export; `seed_purchases.go` turns the
goods and utility purchases into approved bills paid by the existing matched bank lines
(kind `entry` to `ap`), six bills awaiting approval. Client: the three pages. Adds to
earlier screens: the checklist item "no bills awaiting approval"; bills in "For you".
Done when: the six S26 tests pass; `TestSeedFinancialsArePlausible` and `checkInvariants`
stay green; the form shows a duplicate supplier invoice number on its field with a link;
the author's Approve is disabled with a reason and the API says 403.

**S27 Bills: threshold step, "Awaiting my approval" view, payments from the bank** (tail).
Model: sonnet. Goal: screen 35 with two steps, approvals worked from the bills list, and
bills paid from the bank. Server: migration (`company.bill_approval_threshold`,
`bill_payments`, `bank_matches.bill_payment_id` and kind `bill_payment`); step 2 for bills
at or above the threshold; bill payments; scores 60 and 90; the list filter `approver=me`;
`POST /api/bills/bulk/approve` with the bulk body and a result per bill; the payables tile;
the ticker's bill event and its notification; the seed's bill payments become `bill_payment`
matches. Client: on `Page/Bills.elm` the saved views (`SavedViews`, stored through
`/api/views/bills`) with the three locked views of section 7; `Table.selectable` and
`Table.bulkActions` with "Approve selected" through `ServerList.target`, and a result that
says how many were approved and names each refused bill with its reason; the two-step flow
on the bill page. There is no `/approvals` page and no `WorkQueue` (INDEX 3.1). Adds to
earlier screens: the "For you" card and the bill notification open `/bills` with the
"Awaiting my approval" view; the palette action of section 7. Done when: T1 passes;
`TestBillApprovalTwoStepsAbove`, `TestBillPayment`, `TestSuggestBill`, `TestBillsApproverMe`
and `TestBillBulkApprovePerRow` pass; a bill payment matched from the bank sets the bill
`paid`; signed in as Kari the view lists only bills whose pending seat is hers, each with
its gross right-aligned, and its count equals the "For you" card's; "Approve selected" over
a selection that holds one bill Kari entered herself approves the others and names that one
as refused; the view survives a reload.

**S28 Bank rules with RuleBuilder** (tail). Model: sonnet. Goal: screen 38 and score 50.
Server: migration (`bank_rules`, 12 seeded); `rule_json` is `Rule.encode` of the settled
rule, stored verbatim; Go decodes exactly the documented shape (`type`, `combinator`
`all`/`any`, `not` false, `children`; conditions with `field`, `operator`, `values`),
depth at most 2, fields `text` and `counterparty` (contains, does not contain, starts
with, is), `amount` (greater than, less than, between, is), `direction` and `account`
(is, any of); the lane copies the operator keys from the `encode` section of
`ai/modules/Klar.Rule.md`; anything else is 422 with the path. `memo_template` is plain
text with `{text}` and `{counterparty}`. Test count; apply to open lines; auto-apply per
line inside the import commit, where a line whose posting is refused stays open and is
counted in the import result. Client: `Page/BankRules.elm` (`Sortable`, drawer,
`Form.ruleBuilder` with `Rule.withOperators` and `RuleBuilder.maxDepth 2`,
`RuleBuilder.matchCount`). Adds to earlier screens: after `c` in the workbench the toast
offers "Create rule from this", which opens the drawer prefilled (counterparty contains,
direction, account, VAT code) with the live count; a score-50 card names its rule. Done
when: T2 passes; the three rule tests pass; an operator outside the list cannot be chosen
in the builder; reordering persists.

**S29 Aged, reminder run, holds, customer statement print** (tail). Model: sonnet. Goal:
screens 39 and 40. Server: migration (`reminders`, `reminder_runs`; `invoices.fees`,
`reminder_level`, `last_reminder_at`, `hold_until`, `hold_reason`; `company.reminder_fee`,
`reminder_fee_max`); aged at a date for receivables (and payables when `bills` exists);
candidates: issued, overdue by 14 days or more, 14 days since the last reminder, not on
hold; a run posts each fee as a journal entry (source `reminder`: debit `ar` with the
customer, credit `reminder_income`, no VAT), adds it to `fees` and `base_claim`, raises
the level and sets a new due date; the fee is refused above `reminder_fee_max`; cancel
reverses the entry while the invoice is unpaid; hold and release. No interest is
computed. Client: `Page/Aged.elm`, `Page/Reminders.elm` (levels in a `SegmentedControl`,
select all matching, a confirmation with count and total fee, the run's result with a
printable letter per invoice in the customer's language), `/print/reminder/:id`,
`/print/statement/:customerId`. No e-mail is sent and the page says so. Adds to earlier
screens: Hold on the invoice page with a badge; "Send reminders" in the invoices bulk
actions; Print on the customer statement tab. Done when: T3 passes; the four S29 tests
pass; a bucket cell opens exactly the invoices that sum to it; `TestControlAccountsTieOut`
stays green with fees.

**S30 Credit note wizard, refunds, advances, write-off** (tail). Model: sonnet. Goal:
screen 41 and the remaining invoice actions. Server: migration
(`invoice_lines.credits_line_id`; status `written_off` allowed); partial credit notes
(remaining quantity per line = quantity_milli less the crediting lines); refund; apply
advance (posts `customer_advance` to `ar`, a payment without a bank line); write-off
(net to `bad_debt`, the VAT part back against the output VAT account, terminal status,
left out of aged and reminders). Client: `Page/CreditNote.elm` (three steps, `Compare`),
the Refund, "Apply credit" (an `Alert` with the action when the customer has an advance)
and Write off actions in `Ledger/Actions.elm`. Done when: T4 passes; the five S30 tests
pass; the wizard refuses more than what remains on a line with the message on that row.

**S31 Products, company settings, exchange rate table** (tail). Model: sonnet. Goal:
screens 42-44. Server: product create and update; `PUT /api/company`. Client:
`Page/Products.elm` (ServerList, filter by kind and active, edit in a `Drawer`),
`Page/Company.elm` (name, organisation number, address, bank account, invoice terms; the
threshold and reminder fee fields when their slices are built), `Page/Rates.elm` (a
read-only table of the last 60 days per currency and a `Chart.line`; the page says the
rates are synthetic). Done when: T5 passes; `TestProductConflictHasCurrent` passes; C6
passes on the company form; the three routes are in C3.

**S32 Corrected VAT return** (tail). Model: sonnet. Goal: a filed term can be corrected
the way the Norwegian return is. Server: migration (`vat_returns.revision`,
`vat_return_versions`); reopen for correction (typed reason, audited) sets the term
`open`; filing again stores revision n+1 and posts a settlement entry for the difference
from what earlier revisions settled. Client: on screen 22 the "Reopen for correction"
action and a `Diff` (`Diff.fields`, one field per code) between the last two filed
versions. Done when: T6 passes; `TestVatCorrectedReturnPostsDifference` passes;
`TestVatReturnEqualsVatAccounts` stays green after a correction.

**S33 Language, dark, density, narrow, keyboard pass.** Model: sonnet. No new feature.
Walk every built route in Norwegian, in dark, in compact, at 390 px and with keys only;
fix what is wrong; write real Bokmål with the terms of section 7. Done when: C9, C10,
C14, J11 and J12 pass; the route sweep C3 passes a second time in Norwegian + dark; a
grep shows no user-visible string literal outside `Copy*` in `src/Page`;
`TestNorwegianMessages` covers one failing request per built area (at least eight); every
dialog returns focus to its opener (checked on five dialogs in a browser case).

**S34 Performance and hardening on the full seed.** Model: sonnet (the orchestrator runs
the full-seed commands). `scripts/perf.mjs`; `TestListBudgets`, `TestDefaultListsUseIndexes`;
fix every query over budget (indexes by a new migration); `public/embed.go`; coverage to
70 %; `TestEveryRouteIsHitByATest`. Done when: every budget of COMMON 2.6 and section 6
is met and written into the README with the date; the Go test count is at or above the
target of section 11 for what is built; `go test -cover` prints 70 % or more; `main.js`
is under 3.5 MB; the seed time and size from `TestSeedFullVolumes` are in the README.

**S35 Measure against the bar and close gaps.** Model: opus. Fill the table of section 11
with measured numbers; fix each miss or cut it by section 12; write
`scripts/browser-demo.test.mjs` (J14: the eight demo steps, in both languages, with the
alternatives for unbuilt tail slices) and fix what stumbles; README with demo users, the
guided tour, the edge-case list, the numbers against the bar, deploy, and, if S24b was not
built, the sentence that no application shows `Klar.Budget` (INDEX 2.1); FINDINGS final with
each gap of section 8 confirmed or struck; HANDOFF-B requests listed for the orchestrator.
Done when: section 11 is all met or each miss has a line saying why; klar-lint 0 errors
and 0 warnings; every browser case of the built slices passes, J14 included; the README's
tour matches J14 step for step.

---

## 11. Definition of done

Two columns: the core (S3-S24 and S33-S35), which is the bar, and what the full tail adds.

| Measure | Core | With the tail |
|---|---|---|
| Routed screens with own content (section 4) | 30, plus 3 print documents | 44, plus 5 |
| Application code | 22 000+ lines: Elm 11 000+, Go 7 500+, Go tests 3 500+ | 30 000+ |
| Seed, full | 130 000 journal lines; 340 000+ rows in all; six tables over 5 000; under 15 s; under 80 MB | + 25 000 rows |
| Seed, small / empty | at most 900 journal lines, under 1 s / no documents | same |
| Roles, permissions, demo users | 5, 30, 9 (one deactivated); four per-record rules | same |
| Go test functions; coverage; `-short` time | 110+; 70 %+; 20 s idle | 142+ |
| elm-test cases | 30+ | 35+ |
| Browser cases; time alone | 30 (16 common + J1-J14); under 4 minutes per file, 6 minutes for all files together (COMMON 4.2) | 37 |
| Invariants | the seven invariant tests pass after the seed and after 300 ticker steps | same |
| Seed realism | `TestSeedFinancialsArePlausible` green at small and full | same |
| Performance | COMMON 2.6; reports under 150 ms; busiest account ledger under 100 ms page 1; suggestions under 100 ms; first screen under 1 s | same |
| Lint and format | klar-lint 0 errors, 0 warnings (or verified markers); elm-format, gofmt, go vet clean | same |
| Sizes | no Elm module over 800 lines, no Go file over 600; `main.js` under 3.5 MB | same |
| Documents | README (run, test, demo users, guided tour, edge cases, numbers against the bar, deploy), SPEC in step with the code, FINDINGS with each gap of section 8 confirmed or struck | same |

Measured 24 December 2026 (S35); the full table is "Against the bar" in the application's README:

| Measure | Now |
|---|---|
| Routed screens | 44 addresses in SPEC section 4, plus 5 print documents |
| Application code | Elm 45 700, Go 24 500, of which 7 400 tests |
| Seed, full | 136 400 journal lines; 51.1 MB; 11-13 s when the test runs alone, up to 25 s on a full one (124 s before S34) |
| Roles, permissions, demo users | 5, 30, 10 (two deactivated) |
| Go tests; coverage; `-short` | 214; 78.6 % (S34); 21-37 s on a busy machine |
| elm-test; browser cases | 188; 127 in 26 files, no file over 4 minutes |
| Performance | lists 1-62 ms, tiles 1-157 ms, reports 2-94 ms; all within budget in `scripts/perf.mjs` (R5); aged balances 158 ms once on a full machine |
| klar-lint, formats, sizes | clean; Elm at most 797 lines, Go under 600 |
| `main.js` | **6.7 MB**, missed: 4.4 MB is Klar itself (all ten applications are at 5.5-7.4 MB); 1.07 MB with gzip |

---

## 12. Risks and cut lines

Risks for an unattended lane, most likely first:

1. **S3 refactors 6 077 lines of Elm it did not write (S2b, `f3bc9d6`).** Its first step is
   the browser harness against the thirteen screens as they are, so the refactor has a
   safety net. It converts only the frame and the four lists; the five S2b page modules keep
   their texts in `Copy/Legacy.elm` until S7, S9, S10, S11 and S12 replace them one by one.
   If one of them stops compiling and is not fixed in ten minutes, S3 takes its route out of
   the navigation, marks it `partial` in SPEC and says so in its report.
2. **The DataGrid editor (S11)** is the least-trodden path: row adding, code validation
   outside the grid, server errors per cell, synthetic paste in a test. The design already
   uses the conservative column types; the slice is given to Opus and reports which gaps
   it met.
3. **Arithmetic drift between Elm and Go.** The fourteen shared vectors are in both test
   suites from S10/S11; Elm uses only `Klar.Money`; the server is the truth and pages show
   the server's numbers after save.
4. **Seed time.** 48 000 entries through the cores. `stmtTx`, the measured test in S17,
   then the cuts of 3.5. Test time: the seed-once harness of S5.
5. **The seed is extended by later slices** (S20 files VAT terms, S21 closes periods
   through the core, S26 turns purchases into bills). Each must keep
   `TestSeedFinancialsArePlausible`, `TestSeedDemoStateAroundToday` and `checkInvariants`
   green; a slice that turns one red stops and fixes it first.
6. **Matching engine scope creep.** The scoring table is the whole specification.
7. **Modules growing past 800 lines**, most likely the invoice editor, reconciliation and
   close workspace: each is planned as a page module plus one `Ledger/*` logic module.
8. **Migrating an old database.** Reference data in migrations and the growing
   `TestMigrateFromVersion2ThenEveryListAnswers200` guard it. An old database may show
   an øre of difference between aged receivables and the control account for invoices
   settled before S12; the README says so.
9. **A migration that SQLite refuses** (S4's `DROP COLUMN`). If `TestMigrateFreshAndTwice`
   is not green in 20 minutes: keep `role`, `salt`, `hash`, add `access` (the real role)
   and `password`, write `viewer` into `role` for new roles, and say so in SPEC.
10. **`Klar.Budget` is made for quantity times price** (S24b), and Ledger uses it with four
    money columns that are added. The slice names its fallback (per month times months), and
    gap 14 says what the sheet cannot do.

Cut order. The tail is cut first, simply by not being started (the closing rule on the
board). If the core itself is late on Fri 18 Dec 22:00, cut in this order; each leaves a
whole product:

1. S24: the `/notifications` page and the palette's recents (the bell popover stays).
2. S22: the editable role matrix (the read-only matrix stays).
3. S16: transfers, the foreign implied rate and `f` find (`c` and split stay).
4. S18: the cash forecast becomes a 90-day balance line (`Chart.line`).
5. S13: the new-customer modal in the editor.
6. S9: the account form (the tree and the account ledger stay; the chart is the seed's).
7. S23-S24 reduced to one slice: ticker with one event, `/api/changes`, palette with
   navigation and remote search, shortcut help; notifications are left out and the
   README says which line of COMMON 2.3 is missed.

Never cut: the double-entry invariants and their tests; immutability of posted entries
and issued invoices; gapless numbers; the control-account and bank-identity rules;
period lock with a second approver; the journal grid; KID matching and "Already in the
ledger" in reconciliation; the VAT return from the ledger with its reconciliation box;
drill-down from the three statements; both languages; the 16 common browser cases;
server-side permission checks; S33-S35.

---

## Discovered

(Lanes add proposed slices here, one line each, with the run that found it.)

- Plan review, 14 Dec: bill documents (an `attachments` table, `UploadQueue` on the bill
  form, a server-drawn SVG for seeded bills, the document beside the approver's decision).
  One slice, after S27.
- (built as S36) Plan review, 14 Dec: supplier payment run (`/bills/pay`: select approved bills, total
  against the bank balance, a remittance CSV, status `scheduled`, score 95 for a
  scheduled item). One slice, after S27.
- Plan review, 14 Dec: recurring journal entries (monthly-on-day and weekly rules only,
  expanded in Go; `RecurrencePicker` for the preview). One slice, after S21.
- Plan review, 14 Dec: a EUR bank account (statement lines in EUR, exact matching of EUR
  invoices, a total per currency on the bank page). One slice, after S16.
- Plan review, 14 Dec: SAF-T Financial export (`GET /api/export/saft.xml?year=`, not
  validated against the official schema, linked from the periods page). Half a slice.
- Plan review, 14 Dec: currency revaluation of open foreign receivables at a month end,
  posted to a separate account (not to `ar`). One slice, after S21.


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.
