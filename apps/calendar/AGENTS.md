# Northstar calendar and workplace experiment

Act as a library client. Read `../../AI.md`, generated public references under
`../../ai/modules/` and application code only. Do not read Klar implementation
source under `../../src/`, and do not change the library to make this experiment
pass. Record observed friction, reproduction and suggested library changes in
`FINDINGS.md`; distinguish product responsibilities from library gaps.

Use Elm, Go and SQLite. Synthetic employees are directory entries, not login
accounts; only six identities are exposed by demo sign-in. SQL owns searching,
sorting, filters, counts and pages. Never download the whole task/directory corpus
into Elm. Preserve existing databases and calendar routes.

Verify with `npm run calendar:build`, `npm run test:calendar-server`,
`npm run calendar:test -- --workers 2`, and `npm run test:workplace` from the root.
