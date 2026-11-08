# Conduit / RealWorld

Read `../../AI.md`, the generated module index and the relevant public references.
This is a documentation-only consumer experiment: do not inspect or modify Klar
component implementations to finish this app. Record any limitation and consumer
workaround in `FINDINGS.md`; distinguish observed defects from suggestions.

Edit `src/` and `server/` directly; there is no source generator. Keep the client
in Elm, the HTTP server in Go, and persistence in SQLite. Keep password-free local
demo identities unless the owner explicitly changes that requirement.

Run `npm run verify` here after changes. Keep `README.md` and `coverage.json`
accurate about what was tested and what remains outside this experiment.
