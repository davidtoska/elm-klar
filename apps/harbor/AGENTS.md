# Working on Harbor

Read `../../AI.md`, the generated public references and `SPEC.md`. Keep the client
on public Klar APIs, Go on ordinary HTTP, and state in SQLite. Do not modify Klar
as part of this consumer experiment. Do not add application CSS or a Node server.

`README.md` owns run instructions, `COVERAGE.md` owns requirement status and
`FINDINGS.md` owns observed gaps. Keep them accurate; a visible screen is not a
module pass. `npm run verify` checks the optimized client, server and real browser
workflows. `node scripts/accounting.mjs` refreshes the code accounting after final
formatting. No commit, push or publication without the owner's request.

Keep authorization, version comparison, business effects, audit and command
outcomes in the same transaction. Never infer failure from a missing HTTP reply.
Do not seed or reset an existing database. Test only with named temporary data.
