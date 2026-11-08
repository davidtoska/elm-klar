# Harbor implementation coverage

This matrix describes the current implementation. **Partial** means that working
capabilities exist but the complete module acceptance contract is not met. Server
business tests are not full journey passes: human comprehension, visual quality,
assistive technology and independent AI operation require separate evidence.

## Modules

| ID | Implemented and exercised | Remaining scope |
| --- | --- | --- |
| M01 | Real demo sessions, two organizations, current roles, revocation, scoped reads/writes, cross-tab actor/organization binding, language/density persistence | Production identity, time-zone preference UI, timed delegation, complete localized product copy |
| M02 | Persistent notifications and task assignment; links to underlying records | Unified keyboard work queue, saved views, queue advancement and delegated work |
| M03 | Customer identity, similar names, twelve sites, contact/access edits, intake, request revision history and quotation conversion | Rich customer/contact CRUD, duplicate suggestions, message intake and extraction review |
| M04 | Server-searched/paged catalogue, discontinued eligibility, immutable order prices, atomic price import | Deep category navigation, variants, effective-dated price lists, customer-specific pricing, 100,000-option trial |
| M05 | Site lines, raw validation, independent exact-revision approval, shared offer/customer acceptance, atomic eligible reservation, backorders, cancel remainder and reviewed delivery changes | General repeating-line creation/deletion, 250-line form probe, broader material-change repricing and a complete three-way conflict resolver |
| M06 | Scoped supplier RFQs/offers, quantity/date/MOQ/charge validation, frozen currency conversion, independent purchase approval, durable placement/outbox, delay and cancel remainder | Rich supplier offer editing, price-file normalization and automated integration reconciliation |
| M07 | Partial receipt/damage split, movement ledger, reservations, full/partial holds, transfer dispatch/receipt, signed stock adjustment, concurrent allocation tests | Excess-receipt approval, bin/scope management, full count-session and short-pick flows |
| M08 | Order projects, assigned tasks, dependency cycles, exclusive team bookings, explicit offset/IANA validation, retained superseded bookings | Dependency-chain date propagation, negotiated site access-window validation, richer capacity/calendar views |
| M09 | Site-specific partial shipments, accepted date allocations, eligible pick/dispatch, append-only stock effects, failed delivery/retry and delivery evidence | Carrier event inbox, partial delivery within one shipment, explicit source-warehouse selection and short-pick recovery |
| M10 | Incidents, quality hold, quantity-bounded returns, receipt in quarantine, inspection disposition and finance credit | Full corrective-action verification, actual repair/replacement workflow and dispute reopening |
| M11 | Customer invoice after delivery, supplier duplicate/price/currency/receipt validation, partial payment, append-only credit and order settlement | Duplicate-invoice resolution/void decision UI, broader mismatch corrections and detailed settlement reporting |
| M12 | Safe Markdown, immutable stored versions, explicit staging/attachment, authorized download, exact policy revision checks | Version comparison UI, sharing controls, processing pipeline, search by historic version, twenty-file transfer queue |
| M13 | Deterministic preparation, target/evidence citations, rejection, revision/permission revalidation, manual alternatives, cancellation rejecting late results | Chat, partial answer display, provider retry/backoff, broad structured mutation subsets, all adversarial fixtures, optional live providers |
| M14 | Klar visual workflow builder, ordered steps, branches, bounded returns, graph validation, immutable publication and new draft versions | Complete action binding editor, shared Klar/Go transition fixtures and full W01–W08 business bindings |
| M15 | Durable run snapshots and attempts, explicit step advancement, current-role review, real allowlisted domain actions, server wait deadline, pause/resume/cancel | Autonomous leased worker, unknown external outcome reconciliation, retry/compensation UI and review-timeout branches |
| M16 | Price CSV validation, deterministic row errors, duplicate/SKU/currency checks, reviewed expected-revision plan, atomic commit/cancel, scoped safe CSV export, captured bulk reassignment | Mapping/locale UI, customer/product/order-line imports, explicit exclusions, chunked jobs, selected/page export and 100,000-row evidence |
| M17 | Scoped current record-count catalogue and matching list drill-down | Delivery-risk, margin, supplier, returns and AI metrics, historical snapshots, mixed-panel failure analysis and charts |
| M18 | Restricted customer/supplier navigation and server projections, quotation and order-change acceptance, supplier offers/acknowledgements/delays, returns/incidents | Complete portal intake/product selection, explicit comment/document sharing and all selected mobile journeys |
| M19 | Current membership/role changes and revocation, connector version rotation, durable simulated outbound messages | Timed delegated authority, policy editing, richer health/backoff/secret configuration |
| M20 | Atomic action audit, exact command/actor/revision, immutable record snapshots, related-record traversal | Dedicated audit search/filter interface, before/after reconstruction and denied-attempt audit |

All twenty modules remain **partial** against the full specification. Listing a
module or showing its screen is not counted as passing its acceptance contract.

## Business and invariant tests

The Go suite includes named assertions for:

- J01 business path: 120 units, initial reservation 80, purchase 40, twelve deliveries,
  NOK 228,000 accepted invoice and settlement; twelve installation task bookings.
- J02 quantity/date recovery: 75 original eligible units, five transferred units,
  25 East and 15 West units; 105 original-date and 15 accepted-late shipments; no
  movement from the held batch. The full J02 human explanation, messages,
  installation rebooking and margin-report gates remain open.
- I01: organization and portal scope, current session expiry/revocation, scoped
  file downloads and cross-tab binding. Warehouse-specific membership scopes and
  all audit projection combinations still need implementation/evaluation.
- I02/I04: stale revision rejection, changed reviewed content, self-approval
  rejection and customer acceptance of a reviewed immutable offer.
- I03: identical command replay across restart, differing-payload key rejection,
  one placement/outbox record and real dropped-HTTP-acknowledgement reconciliation.
- I05/I06: concurrent five-unit allocation, held goods blocked at picking,
  receipt damage split and partial-hold reservation transfer.
- I07: stock transfer and shipment movement preservation; separate payment/credit
  records. Exhaustive financial reversal scenarios are not covered.
- I08: cancelled AI attempt and cancelled upload reject later application.
- I09/I17/I18: transactional acceptance and receipt; an injected SQLite trigger
  failure rolls back cross-record acceptance and its command outcome.
- I10: captured bulk plan with three changed targets and 27 successes; retry does
  not repeat the successful assignments. The exact fifty-record fault is pending.
- I11: integer minor units, half-away-from-zero line rounding, currency mismatch,
  shipping-inclusive offers. All mixed-currency reporting remains open.
- I12/I16: explicit appointment offset versus IANA zone, capacity overlap and
  dependency-cycle rejection. Complete DST fixtures and dependent replanning remain open.
- I13: command audit and immutable version snapshots written with each mutation.
- I14: invalid, unsupported and outdated AI changes remain unapplied; the assistant
  cannot obtain a privileged role from retrieved text. A full retrieval benchmark is pending.
- I15: real-browser raw input and saved draft recovery, dirty-route guard, language
  switch and input/focus preservation across a failed refresh.

## Browser evidence

The automated browser suite uses an optimized Elm build and real Chromium
mouse/keyboard events. It checks initial sign-in, navigation, field errors, summary
errors, dirty navigation/Escape, explicit draft save/recovery, locale preservation,
restricted 390px portal layout, unknown-outcome reconciliation, retained-focus
offline refresh, changed-role cache removal, visual workflow editing, one page
heading and existing label/description ARIA targets.

Screenshots are review artifacts, not independent visual-quality ratings. Manual
NVDA/Firefox, VoiceOver/Safari, Windows high contrast, touch, 200% zoom and a
30-minute session have **not** been completed. Do not claim those combinations.

## Delivery slices and evaluation

A–H have working capabilities but none is declared to meet every exit gate.
Slice I is not run: no preregistered independent builder, human or operator trial,
no held-out private seeds and no measured standard/stress performance profile.

The deterministic learning fixtures are intentionally smaller than the specified
profiles. Timestamped record counts, eight draft templates and available screens
must not be reported as the complete benchmark. `ACCOUNTING.json` records this
implementation and public-library/doc hashes after construction; it does not
retroactively freeze the start of an independent trial.
