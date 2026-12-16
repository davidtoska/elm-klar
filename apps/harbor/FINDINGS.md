# Harbor consumer findings

The app consumes public generated Klar documentation and exposed modules. It does
not modify Klar, import internals, add application CSS or implement custom popup,
focus-trap, keyboard or layout behavior. The existing repository browser driver
and Go toolchain helper are reused as tooling. Existing application source was
not copied into Harbor. This is an implementation exercise, not a preregistered
independent first-time builder trial.

## Confirmed application findings

| Requirement | Observation and classification | Resolution and verification |
| --- | --- | --- |
| I15 / forms | `Submission.view` displays submission status; field problems need a separate `FormLayout.errorSummary`. Omitting it hid unknown repeating-line problems. Application mistake, not a library defect. | Added the public error summary, labels and focus callback. Browser test now sees the missing site contact and retains raw invalid input. |
| I01 / sessions | A shared session cookie can change in a second tab without changing the first tab's model. Organization correlation only at reply time is insufficient. Application/server concern. | Every browser API request carries an expected organization and actor in its scoped route. A mismatch clears inaccessible cached content and requires sign-in. API test verifies no disclosure. |
| I01 / changed authority | Previously loaded content must not remain as old data when a record becomes inaccessible. A role change also invalidates the old editor's authority. Application lifecycle concern. | A missing detail removes its retained content and hides its editor. Workspace polling detects role/scope changes and requires sign-in; draft restoration requires the same complete identity and authority. A real-browser test narrows an open staff membership to a supplier role. |
| I03 / submissions | A disconnected mutation reply cannot establish failure. Repeating with a newly generated ID can duplicate business work. Service boundary. | Persist the logical command and its payload. Offer outcome lookup or exact replay; reject ID reuse with different payload. HTTP and browser tests drop the acknowledgement after commit. |
| I15 / late acknowledgement | A matching save may acknowledge older submitted fields while newer input exists. Application lifecycle concern. | Store the editor session and edit generation with the submission. Keep newer fields and do not navigate a departed editor back to an old record. |
| M16 / imports | Klar provides file/input/table and review primitives, but the application still owns CSV parsing, plan capture, row provenance and transactional publication. Composition/application boundary. | Go prepares a price plan and the client displays captured rows. General mapping and large-job UI remain open. |
| M14–M15 / processes | The public Elm workflow builder is reusable; durable Go execution cannot run the Elm engine without a prohibited hidden runtime. Expected application duplication. | A small adapter maps the visual definition to Go's bounded ordered runner. No JavaScript runtime. Shared transition fixtures and the complete template bindings remain open. |
| M04 / large choices | The current action-schema option lookup caps results at 100. Exact-ID entry is available, but this is not a satisfactory large-catalogue selector. Application limitation, not a measured Klar defect. | Kept the limitation explicit in hints and coverage. A remote `Select.serverSearch` composition is required before the 100,000-option gate. |
| M17 / reports | Current report tiles count authorized records, not operational risk or financial variance. Product scope gap. | Labels state their definition and snapshot; no claim that these are the required operational intelligence reports. |
| Locale | Navigation, common actions and Klar built-in text switch language without replacing inputs. Business action descriptions and server validation text are still predominantly English. Application localization gap. | Language/density preferences persist. Complete Bokmål product copy remains open. |
| Schema-generated actions | Typed server action descriptors avoid duplicating field labels, allowed transitions and role filtering in Elm. The generic editor still needs stronger domain-specific compositions for large orders and comparisons. Application tradeoff. | Business operations stay in named Go functions. This is not presented as a new Klar API or free library complexity. |
| H4 / projections | A projection column is only as good as its single writer: a second place that writes `records` without `project` leaves columns stale. Application concern. | `project(r)` is the only writer; `TestProjectionMatchesData` compares columns with `data` for every record. Per-order sums over child records (planned shipments) run in Go over the `parent` column rather than reading `data` in SQL. No library request. |
| H7 / permission map | The client needs the area read permission of a kind to hide navigation and show No access, but the session answer lists only permission names, not which kind needs which. Application duplication. | `Route.permission` copies `areaOf` of `server/permissions.go`; a drift shows as a page that loads for a person the server refuses (a 403 inside the page). A server `GET` listing the map would remove the copy. No library request. |
| H7 / zone | `Time.customZone` applies an era from the minute after its start. Library-adjacent (elm/time), not Klar. | `Zone.toZone` passes the server's start minus one minute; `ZoneTest` checks both clock changes of 2027. |
| K1 / klar-go | The server moved onto klar-go (16 Dec 2026). Library shortfalls met on the way, each reported. (1) An application route could not end only its own session; fixed in klar-go bb127558 (`Ctx.SignOut`), used by `DELETE /api/v1/session`. (2) A list's page size was fixed at 25/200; fixed in bb127558 (`List.PageSize`, `MaxPageSize`), Harbor uses 50/100. (3) A list's conditions were not readable for a summary query; fixed in bb127558 (`Ctx.Filter`), used by the stock ledger. (4) Still open (`// KLAR-GO GAP` in `server/list.go`): `klar.List` pages only; a scrolling block (offset, limit) with the sum of a column is Harbor's own query over `Ctx.Filter`'s conditions. (5) Text ids: the tenant wildcard must be a positive number, so Harbor checks its own `{org}/{actor}` in `Config.Tenant` and answers the organisation's rowid; doc note, no request. (6) Sign-in by email alone does not fit an address that belongs to two organisations; Harbor keeps its own sign-in route calling `Ctx.SignIn` (`Credentials` finds nobody). (7) A request sorted without `dir` keeps the list's default direction in klar-go (Harbor used ascending); the client always sends both. | Go tests and the browser file pass on klar-go; the plan's K1 report lists the steps. |

## Verified boundaries

`npm run verify` is the application check: optimized Elm, Go transaction/API tests
and Chromium workflows. The coverage file records the assertions and explicit
limits. Passing this check does not imply all forty journeys, eighteen invariants,
eight templates and twenty-four faults have full independent evidence.

No new library API has been proposed from this single consumer. Broader claims
need a domain-distinct second composition and matched evaluation as specified.
