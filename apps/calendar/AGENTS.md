# Northstar (calendar) agent notes

Act as a library client. Read `../../AI.md`, generated public references under
`../../ai/modules/` and application code only. Do not read Klar implementation
source under `../../src/`, and do not change the library to make this experiment
pass. Record observed friction, reproduction and suggested library changes in
`FINDINGS.md`; distinguish product responsibilities from library gaps.

Use Elm, Go and SQLite. Synthetic employees are directory entries, not login
accounts; only the demo identities of `config.json` sign in. SQL owns searching,
sorting, filters, counts and pages. Never download the whole task/directory corpus
into Elm. **Preserve existing databases, routes and handlers**: the frozen contract
(plan section 0.1, `server/contract_test.go`) must stay green, and request URLs in Elm
stay relative because the app is also mounted under `/calendar-app/`.

Where to look: `SPEC.md` (screens, roles, data model), `README.md` (run, test, bar),
`apps/AGENTS.md` (klar-lint), and the common rules and this app's slice plan under
`.autobuild/apps/` (`COMMON.md`, `calendar.md`). A lane builds one slice and follows COMMON
section 3.

Verify from `apps/calendar` with `npm run build`, `npm test` (Go, short), `npm run test:elm`
and `npm run test:browser`; the three frozen browser files in the root `scripts/` belong
to the orchestrator.
