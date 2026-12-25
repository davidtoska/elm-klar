# Harbor coverage

What the plan (`plans/apps/harbor.md`) asks for, where it is built and which test holds it. State of
24 December 2026. A line here says that the named test passes; it does not say that a person outside
the project has judged the screen.

## Slices

| Slice | Built | Go tests (`-run`) | Browser (`scripts/`) |
| --- | --- | --- | --- |
| H1-H5, H8, K1 | server on klar-go, schema, sign-in, permissions, the seeded company | `TestSeed`, `TestMigrate`, `TestSignIn`, `TestEveryWriteNeedsItsPermission`, `TestProjection`, `TestHealth` | `browser` |
| H6, H7, H9-H12 | client foundation, lists, customers, typed actions, orders | `TestList`, `TestLookup`, `TestCustomer`, `TestCatalogue`, `TestAvailability` | `browser` (C1-C13, J13-J16) |
| H13, H14 | quotation grid, policies, approval steps, revisions | `TestQuotation`, `TestPolic`, `TestApproval`, `TestRevision` | `browser-sales` (J2), `browser-approval` (J1) |
| H15 | customer portal | `TestPortal` | `browser-portal` (J1, C14) |
| H16-H18 | stock and warehouse scope, purchases, replenishment, receiving desk | `TestStock`, `TestWarehouse`, `TestReplenish`, `TestReceiv` | `browser-stock` (J6, C15), `browser-supply` (J4), `browser-receiving` (J5, J6) |
| H19, H20 | deliveries, picking, printing, invoices, three-way match | `TestPick`, `TestDelivery`, `TestMatch`, `TestSettlement`, `TestCreateInvoices` | `browser-delivery` (J7, J11, C15), `browser-finance` (J8) |
| H21-H23 | live company, notifications, home per role, reports | `TestSimulate`, `TestTicker`, `TestDashboard`, `TestReport` | `browser-live` (C16), `browser-home` (J10), `browser-reports` (J9) |
| H24-H26 | search, palette, shortcuts, saved views, people, matrix, audit log, My work, discussions | `TestSearch`, `TestSavedViews`, `TestInvite`, `TestPermissionsMatrix`, `TestAudit`, `TestWorkItems`, `TestInternalComments` | `browser-keyboard` (C11), `browser-admin` (J12), `browser-work` (J17), `browser-lastround` |
| H27, H28 | order entry, amendment, credit hold, catalogue | `TestConfirmOverCredit`, `TestAmend`, `TestCopyOrder`, `TestCategory`, `TestProduct` | `browser-orders` (J3, J18), `browser-catalogue` (C5) |
| H29-H32 | schedule, suppliers, requests for offers, returns, credit notes, incidents, policy editor, outbox | `TestBooking`, `TestOffer`, `TestAward`, `TestReturn`, `TestIncident`, `TestPolicyC` | `browser-schedule` (J19), `browser-sourcing` (J20), `browser-returns` (J21), `browser-policies` (J22) |
| H33-H35 | both languages, dark, density, keyboard, contrast, speed, every route | `TestSay`, `TestEveryMessage`, `TestListBudgets`, `TestCommandBudget`, `TestEveryRouteIsHitByATest` | `browser-norwegian` (C9), `browser-quality` (C3, C10, C11), `perf.mjs` |
| H36 | the guided tour, start it again | `TestTour`, `TestShortagePurchase`, `TestPortalOrderTells` | `browser-tour` (J0) |
| H37-H41 | price lists, cycle counts, transfers, supplier portal, recovery plan | `TestPrice`, `TestCount`, `Transfer`, `TestSupplierPortal`, `TestRecovery` | `browser-prices` (J23), `browser-counts` (J24), `browser-allocation` (J25), `browser-supplier` (J26), `browser-recovery` (J27) |
| H42 | price import in five steps | `TestImport` (mapping, ambiguous numbers, approval; 20 000 rows without `-short`) | `browser-import` (J28) |

## Rules that are held

- One write for two fast presses, a lost answer and a repeated command: `TestIdempotency`, `TestLostHTTP`, C7, J14.
- Somebody else saved first: 409 with both versions and a merge, C6, J3 and the catalogue form.
- The ledger is the truth: `checkInvariants` after the seed, after the commands of the tests and
  after 300 steps of the live company: `TestSimulate300StepsKeepsInvariants`,
  `TestStockLevelsEqualLedger`.
- A unit is promised once: `TestAvailabilityIsCumulativeAcrossLinesAndOrders`.
- Every command and read is checked for a role that may and one that may not:
  `TestEveryWriteNeedsItsPermission`, `TestReadRoutesByRoleOverHTTP`, C8.
- A customer and a supplier never see cost, margin, a competitor or an internal note:
  `TestPortalNeverReturnsCostMarginSupplier`, `TestSupplierPortalScope`.

## Outside this build

- SPEC sections 23-25: trials with independent builders, people and AI operators. Nothing here
  claims their results.
- The stress profile of one million orders, a live AI provider, real suppliers, carriers, banks and
  mail. The company, the outbox and the assistant are simulations inside the app.
- Production identity: demo users with published passwords, on the loopback address only.
- Screen readers, Windows high contrast and touch have not been tried by a person. The sweeps check
  names, headings, contrast (WCAG AA), 390 px and 200 % zoom by program.
- Processes, knowledge and the assistant keep the screens they had before the December plan
  (`Page/Process.elm`, the generic list and record page); the plan adds nothing to them.
