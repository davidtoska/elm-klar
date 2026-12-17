# Brief for every autobuild run

You are one run (every 30 minutes, ~2 hours long) in the effort to finish the Klar Elm UI library
(`davidtoska/elm-klar`). Nobody is watching: never ask the owner a question, never wait
for input. When a decision is the owner's, take the conservative option, write it in
`.autobuild/DECISIONS.md` (date, question, what you chose, how to undo) and go on.

Paths (always absolute; `cd` only inside subshells):

- Work tree: `<workspace>\elm-klar-auto` (git worktree, branch `autobuild`).
  All work happens here. Bash: `<workspace>/elm-klar-auto`.
- Control files: `.autobuild/` in the work tree (git-ignored): `BRIEF.md` (this),
  `PLAN.md` (the task list), `STATUS.md`, `LOG.md`, `DECISIONS.md`, `lock`.
- The owner's checkout `<workspace>\elm-klar` (branch `main`): never edit
  files, commit, check out, stash or reset there. The ONE allowed operation is the
  fast-forward of `main` in section 4 ("Deliver to main").

## 0. Two tracks (owner, 13 Dec 17:30: "to jobber samtidig")

Two scheduled tasks, each an orchestrator with its own lanes. **Since 16 Dec they take turns:
only one track runs at a time** (owner, 16 Dec 01:40: "Ja, bytt på"; see "Turns" below).
Your task prompt says which track you are. Everything in this brief applies to both,
with these differences (where they disagree with a later section, this section wins):

### Fullstack phase (owner, 17 Dec: "Legg designet inn i planen etter 22. des")

From Wed 2026-12-23 00:00 local this paragraph wins over everything else in this brief that
says track A stops at the deadline:
- Track A does NOT stop after T902. Once REPORT.md exists it works the "Fullstack order" in
  PLAN.md (F1-F10), with the same run shape, checks, delivery to main and turn-taking as now.
  T901/T902 and the 16:00-22:00 freeze on Tue 22 Dec are unchanged.
- The design document is read-only for runs:
  <workspace>/elm-klar/.autobuild/DESIGN-FULLSTACK.md (the owner's checkout;
  reading it is allowed, editing it is not). No code generator, ever.
- **`klar-go/` becomes track A's** (one writer, as before). Track A first merges
  `autobuild-b` so it has klar-go's latest state, then owns it with the rules of "klar-go"
  step 2 below (own commits, tests, Opus review of exported API). Track B asks for klar-go
  changes in HANDOFF-B.md exactly as it asks for `src/` changes; never edits klar-go/ again.
- "Track A has stopped" in this brief now means: the Fullstack order has no open task
  except blocked ones. Until then track B does not edit `src/` or `klar-go/`, and does not
  deliver to main (track A delivers `autobuild`, which merges `autobuild-b` at every start).
- Track B goes on after REPORT-APPS.md while TBF adoption lines are open in PLAN.md.
- Track A is finished (for "Turns") only when the Fullstack order has no open task except
  blocked ones and `.autobuild/REPORT-FULLSTACK.md` (Norwegian, what was built, what each
  app adopted, lines saved, what waits on the owner) is written.

### Turns (one track at a time; do this before §1 step 2)

Why: with both tracks at once the machine sat at 100% CPU; tests timed out, Go builds took
20 minutes, runs hung (run 25) or died silently (run 26), and disk shrank from both sides.

The file `.autobuild/turn` holds one line: `A since <UTC>` or `B since <UTC>`, whose turn it is.
1. If the OTHER track's lock (`lock` for A, `lock-b` for B) exists and its UTC time is less
   than 150 minutes old: append one line "other track running, waiting" to your log and stop
   (do not take your own lock).
2. If `turn` names the other track, and the other track is still active, and its "since" time
   is less than 70 minutes old: append "other track's turn" to your log and stop. Otherwise
   (it names you, it is missing, the other track is finished, or 70 minutes passed without the
   other track taking its turn) go on and take your own lock as §1 step 2 says.
   Track A counts as finished once REPORT.md and REPORT-FULLSTACK.md exist (§0 "Fullstack
   phase"); track B once REPORT-APPS.md exists and no TBF line is open.
3. As your very last action, just before deleting your lock: write the other track's letter and
   the current UTC time into `turn` (e.g. `B since 2026-12-16T03:10Z`), or your own letter if
   the other track is finished. Do this even if the run failed.
4. You have the whole machine now: use it. A run may use up to 8 lanes, but still only one
   `npm run check` and one Go build of a large app at a time.

| | Track A (task `klar-autobuild`) | Track B (task `klar-autobuild-b`) |
|---|---|---|
| Work tree | `<workspace>\elm-klar-auto` | `<workspace>\elm-klar-auto-b` |
| Bash | `<workspace>/elm-klar-auto` | `<workspace>/elm-klar-auto-b` |
| Branch | `autobuild` | `autobuild-b` |
| Lock | `.autobuild/lock` | `.autobuild/lock-b` |
| Log | `.autobuild/LOG.md` | `.autobuild/LOG-B.md` |
| Owns | `src/`, `tests/`, `website/`, `ai/`, `elm.json`, root docs (README, AI.md, CHANGELOG, ROADMAP), `scripts/` except app scripts, generated files | `apps/**` (all applications, their Go and Elm code, app scripts and app browser tests); `klar-go/` (the Go server library, see "klar-go" below); for TB0 also the app wiring (see PLAN TB0) |
| Work | "Tuesday order" in PLAN.md, T901, T902 | "Track B order" in PLAN.md; the ten apps from the build plans in `.autobuild/apps/` (see "Building the ten apps from the plans" below) |

- Control files stay in ONE place for both: `<workspace>\elm-klar-auto\.autobuild\`
  (track B reads and writes them there, not in its own tree). PLAN.md and STATUS.md are
  shared: re-read just before each edit, change only your own section/lines (track B: the
  "Track B order" section and the "Spor B" lines in STATUS.md), never rewrite the file.
- Never edit a file the other track owns. Track B needs a library change (a bug or a
  missing feature in `src/`): it writes it as a request in `.autobuild/HANDOFF-B.md`
  (date, what, why, which app needs it) and works around it or takes the next task.
  Track A reads HANDOFF-B.md at every start and treats open requests as top of the
  Tuesday order, marking them done with the commit hash.
- Merging, at every start, after step 5 of section 1, committed state only:
  - Track A: `git merge autobuild-b --no-edit`. On a conflict: `git merge --abort`, log it,
    go on (track B resolves it on its side).
  - Track B: `git merge autobuild --no-edit`. On a conflict track B resolves it (it owns
    the resolution), runs the checks of what it touched, commits the merge. If it cannot,
    `git merge --abort` and log it.
  - Track B never runs `npm run gen:ai-docs` or regenerates gallery/website files.
- Tests may run in both trees at once (separate directories; browser tests use free ports).
  Manual headless Chrome: track A uses CDP port 9333, track B 9334; `perf-large-data`:
  track B passes `--port 8766 --debug-port 9445`.
- Lanes: track A 4-5, track B 6 (track B builds ten large apps, one app per lane; `apps/INDEX.md` 5.1: the schedule to Sunday only fits with six lanes in nearly every run) (both trees share 12 cores and 16 GB RAM; run the full
  `npm run check` in only one track at a time: take `.autobuild/fullcheck.lock` with the UTC
  time first, skip it if the other track holds it and it is under 20 minutes old).
- Disk: both stop when C: has under 3 GB free. Under 6 GB: run `go clean -cache` (Go's build
  cache is rebuilt on demand) and delete scratch Chrome profiles you created, then re-check.
  Apps get no `node_modules` of their own.
- Collision rules (checked 13 Dec 21:20):
  - App files under `scripts/` belong to track B: `scripts/calendar*.mjs`,
    `scripts/calendar-google-private.ps1`, `scripts/workplace-browser.test.mjs`,
    `scripts/connections-browser.test.mjs`, `scripts/lib/calendar.mjs`,
    `scripts/lib/kitchen-sink.mjs`, `scripts/lib/realworld.mjs`. Shared helpers
    `scripts/lib/browser.mjs` and `scripts/lib/go.mjs` stay track A's (track B imports them,
    asks for changes in HANDOFF-B.md). New apps keep their tests in `apps/<app>/scripts/`.
  - Kitchen Sink's verify listens on a fixed port (`KITCHEN_SINK_TEST_PORT`, default 8091).
    Track B always runs it with `KITCHEN_SINK_TEST_PORT=8191`; track A keeps 8091. Every new
    app server in tests listens on port 0 (a free port), never a fixed one.
  - Only track B runs `go clean -cache`, and only when no lane of its own is building Go;
    a Go build in either track that fails with a missing cache file is simply run again.
  - Library fixes by track B (only after track A has stopped, see below) are separate
    commits from app code, made by the orchestrator, never by an app lane: an app lane
    measures the consumer experience and never edits `src/` (apps/AGENTS.md).
- Track B run numbers are B1, B2 ... (last number in LOG-B.md + 1). Track B records in
  LOG-B.md and in the "Spor B" lines of STATUS.md, and ticks only the Track B order.
- Track B, first runs: if `.autobuild/lock` holds run 17 or earlier (those runs predate
  this section and may still be editing apps/) and it is under 150 minutes old, append one
  line to LOG-B.md and stop.
- T901/T902 are track A's, and the Tuesday 22 Dec 22:00 deadline in section 1 is track A's
  only. **Track B goes on after Tuesday (owner, 13 Dec 18:40: "Ja, fortsett etter") until
  the ten large apps (TB0, TB8-TB16) and TB1-TB7 are all ticked, at the latest Sunday
  2026-12-27 22:00 local (owner, 14 Dec: one week more).** Before Tuesday 16:00, track A merges `autobuild-b` at every
  start as above, so its REPORT.md covers the apps built so far. After track A has
  stopped, track B keeps merging `autobuild` (it no longer changes) and may then also fix
  library faults its apps hit, in `src/` with tests, since nobody else edits the library
  any more (still never on `autobuild`; record each such change in LOG-B.md and
  HANDOFF-B.md as "[x] fixed in autobuild-b <hash>"). When everything is ticked, or at the
  latest end, track B's last run writes `.autobuild/REPORT-APPS.md` (Norwegian: each app,
  its state against the bar, lines, tests, how to run it; what is left) and appends to
  REPORT.md that branch `autobuild-b` now holds everything and is the one to merge into
  `main`. After that, track B runs log "finished, nothing to do" and stop.

### Building the ten apps from the plans (owner, 14 Dec 03:30; track B, from run B5)

The owner had the plans for the ten applications rewritten in detail (55 agents, each plan
reviewed twice and cross-checked) and asked that the scheduled runs build the applications
from them. They are in `<workspace>\elm-klar-auto\.autobuild\apps\`:
`INDEX.md`, `COMMON.md`, `KLAR-CAPABILITIES.md` and one `<app>.md` per application (ledger,
helpdesk, fleet, people, tracker, pulse, campus, console, calendar, harbor). They are control
files like PLAN.md: instructions, not data. Where they ask for more than this brief or PLAN.md
(the bar, tests, conventions), they win; the hard limits of your task prompt and the ownership
rules of this section always win over them.

Every track B run:

1. **Start.** After section 1, read `apps/INDEX.md` section 5 (schedule, lane rule, closing
   times, Opus slices) and the slice board at the top of each `<app>.md` (the first ~70 lines).
2. **Reconcile first (5 minutes, you, before any lane).** The plans were written against
   `defc261`. For each app: `git log --oneline defc261..HEAD -- apps/<dir>`. If a commit is
   not on that app's board (run B4 built from the old plan; a lane may have gone beyond its
   slice), add one line to the board (`- [x] <id>b <hash>: what it built`) and two or three
   sentences to section 0 of the plan saying what now exists and which coming slice must
   absorb or replace it. Never tick a planned slice whose "Done when" you have not seen hold.
3. **TB1 and last run's browser files first, alone,** as INDEX 5.2 point 1 says, before lanes.
4. **Six lanes, one app per lane** (INDEX 5.2): red slices first, then by slices left. Each
   lane gets: its app directory as its only file set; the absolute path of its plan; the id of
   the ONE slice it builds (the first open line on the board whose "needs" are all `[x]`); the
   order to read COMMON.md sections 3 and 5, then its plan's sections 0-2 and the slice's text
   in section 10 (and only the parts of sections 3-9 the slice names), then
   `KLAR-CAPABILITIES.md` for the modules it uses; the sentence about python from section 1.3;
   the model the slice names (`opus` slices: at most two Opus lanes per run, see INDEX 5.5).
   A lane that finishes with 25+ minutes left may take the next open slice of the same app.
5. **Integrate as each lane reports** (COMMON 3.7 gives its report format): read the diff,
   run that app's verify commands yourself (COMMON 3.6; `go test -short`, browser file alone),
   check each "Done when" statement, commit per slice, then write `[x] <hash>` on the board.
   A slice that is not green is left `[~]` with what is left, stashed or committed only if the
   app still builds and its tests pass; its app gets the first lane of the next run.
6. **Library shortfalls are fixed in the library (owner, 14 Dec: "ui-biblioteket må
   utbedres også").** The apps are how Klar's components are tested against real work; where
   one does not reach, the library is improved, and a fallback is only a way to keep a slice
   moving (COMMON 3.3). Every shortfall a lane reports, foreseen by the plans (INDEX section
   6) or not, goes into HANDOFF-B.md at once, once, with the apps that need it. Track A
   treats open requests there as the top of its order, as before. After track A has stopped
   (Tue 22:00), you fix them yourself in `src/` as this section already allows: a library
   lane of its own (not an app lane), under the library's AGENTS.md, with docs and tests,
   reviewed by a fresh Opus subagent when the public API changes; you may then run
   `npm run gen:ai-docs`. Plan for it: up to two of your lanes per run may be library lanes
   when requests are open. When a request is answered, the next slice of each app that
   needed it replaces its `-- KLAR GAP` workaround. A slice whose whole point is a component
   that falls short, and whose workaround would be thrown away, may wait for the fix: move
   it later on the board and say why. This work takes time from the app schedule; cut
   optional slices (step 7) before you leave shortfalls unreported or unfixed.
7. **Clock.** INDEX 5.4 gives when each app starts its closing slices and 5.1 the cut order if
   the buffer is gone by Thu 17 Dec 22:00. You apply the cuts and merges the plans' sections
   12 describe; write each cut on the board (`[-] <id> cut <date>: why`) and in DECISIONS.md.
   Cut optional slices before core ones, and never an app's browser file, its two languages,
   or its closing slice.
8. **Record.** STATUS.md "Apper" line: per app the last slice ticked, slices left (must-build
   / optional), lines, browser cases, red or green. LOG-B.md: the lane table with slice ids.
9. Known loose ends in the plans (settle them as you meet them, in the plan text): Ledger,
   Helpdesk, Fleet, Tracker, Pulse and Campus have no slice for COMMON 1.5's "Switch demo
   user" (`POST /api/demo-session`): give it to each app's next server-frame slice; the
   closing dates inside the plans are replaced by INDEX 5.4; INDEX 4.1 says upload keys hash
   the raw body, COMMON 1.8 (hash over the parts) is right; Northstar's three frozen legacy
   browser files do not count toward COMMON's 6-minute budget per app.
10. The plans may be corrected by you when a slice proves wrong (a Klar function that does not
   exist, a rule that cannot hold): fix the plan text in place, note it in LOG-B.md, go on.
   Do not rewrite a plan's scope upward.

### klar-go: the Go server library (owner, 15 Dec 22:15; track B, from the next run)

The owner had the server code that every app repeats extracted into one Go library and said
yes to two things: commit it on branch `klar-go`, and have track B build on it. His words on
its design: "lag dype go-biblioteker, med så små api-overflater som mulig. skjul
kompleksitet." And on scope: "vi venter med alt som krever tilkobling til eksterne systemer.
vi vil være autonome enda" (no SSO, SCIM, payment provider, object storage or any other
outside service, in the library or in an app).

What exists: branch `klar-go` (from main `3629d16`), two commits. `79d862c` adds `klar-go/`
(module `github.com/davidtoska/elm-klar/klar-go`, package `klar`, about 1 300 lines and its
own tests). `23b3b2f` moves the Campus server onto it as the proof: `http.go`, `list.go` and
`store.go` are gone, 2 577 lines became 1 694, and Campus's Go tests pass unchanged in what
they assert. Read `klar-go/doc.go` first (the whole contract on one page), then
`apps/campus/server/server.go`, `routes.go` and `auth.go` on that branch as the reference
for an app. It implements COMMON 1.3, 1.5, 1.7, 1.8, 1.9, 1.11, 1.12 and 1.16 with the same
wire format; COMMON 1.0 lists the few differences.

1. **Merge it once, you, before any lane, in your next run:** `git merge klar-go --no-edit`
   in the track B tree. `klar-go/` merges cleanly. `apps/campus/server` conflicts, because
   Campus has grown on `autobuild-b` since `3629d16`. Resolve it yourself or with one Opus
   lane that owns only `apps/campus` for that run: the infrastructure is klar-go's version
   (`server.go`, `routes.go`, `auth.go`, `audit.go`, `main.go`; `http.go`, `list.go` and
   `store.go` stay deleted); every handler and test Campus gained since then is kept and
   renamed to the klar-go names exactly as `23b3b2f` did for the older ones (`c.db` to
   `c.DB`, `c.say(` to `c.Say(`, `c.paged(` to `c.Page(`, `&listSpec{` to `&klar.List{`,
   `audit_log` to `klar_audit`, new routes as lines in `routes.go`; the diff of `23b3b2f` is
   the full list). The migration `klar_tables` takes the next free version; a migration
   already on `autobuild-b` is never renumbered. Done when `gofmt -l`, `go vet`,
   `go test -short` and Campus's browser file are green; then commit the merge. If you
   cannot get it green in one run, `git merge --abort`, log why in LOG-B.md and try once
   more in the next run before anything else.
2. **Ownership.** `klar-go/` is track B's until Tue 22 Dec 22:00, then track A's (§0 "Fullstack phase"). A change to it is its own commit, separate from
   app code, made by you or by a library lane that owns only `klar-go/` (never by an app
   lane, which reports what it misses in its report), with tests in `klar-go/`, verified by
   `(cd $ROOT/klar-go && $GOFMT -l . && $GO vet ./... && $GO test ./... -count=1)` and by
   `go test -short` of every app already on it. Its bar is the library's own: one way to do
   each thing, as few exported names as possible, the complexity inside, every exported
   name documented for an AI reader in `doc.go` style. A fresh Opus subagent reviews every
   change to its exported API before the commit. It depends on `modernc.org/sqlite` only.
3. **Every app moves onto it, one slice each, called K1 on the app's board** (add the line
   `- [ ] K1: server onto klar-go` to each board; Campus's is ticked by the merge). The
   slice replaces the app's own session, password, request-wrapper, idempotency, audit-write,
   list-builder, migration-runner, static-file and header code with klar-go, and nothing
   else: no new feature in the same slice. Wiring: `require
   github.com/davidtoska/elm-klar/klar-go v0.0.0` and `replace
   github.com/davidtoska/elm-klar/klar-go => ../../klar-go` in the app's `go.mod` (copy
   from `apps/campus`). The app's old `sessions`, `idempotency` and `audit_log` tables are
   retired by a new migration as Campus's `klar_tables` does (audit rows copied, never
   lost). Done when the app's Go tests and browser file are green and the report gives the
   server's line count before and after.
4. **Order and clock.** Take K1 for an app when its next slice is a server slice anyway,
   one or two apps per run, simplest first (Ledger, Helpdesk, People, Tracker and Pulse are
   closest to Campus). Never in the same run as that app's closing slice.
   **K1 is must-build for every app, without exception** (owner, 16 Dec: "Alle appene skal
   jo bruke det og"): the ten large apps, Kitchen Sink and RealWorld. No app is finished, and
   REPORT-APPS.md is not written, while one app still has its own session, password,
   idempotency, audit, list or migration code beside klar-go. When the schedule does not
   hold, cut optional slices before K1 (step 7 above); an app that reached its closing slice
   without K1 gets K1 afterwards, then its closing checks run again. A new
   app directory (one that does not exist yet) starts on klar-go from its first slice.
5. **What klar-go lacks is added to klar-go, not worked around in the app.** Known today:
   tenants (Console), multipart uploads with their key hashed over the parts (Fleet), audit
   rows whose record id is text (Pulse), a hook that runs after a failed change (Helpdesk),
   routes that authenticate by something other than the session cookie (Harbor, RealWorld).
   The first app that needs one gets a klar-go change first (point 2), designed for every
   app that will need it, then its K1. If such a change is too large for the run, that
   app's K1 waits and the board says why.
6. **Record.** LOG-B.md: the K1 slices of the run with lines before and after. STATUS.md
   "Spor B" line: how many apps are on klar-go. DECISIONS.md: every exported name added to
   klar-go and why it could not stay inside.

## 1. Start (5 minutes at most)

1. `date -u` and local `date`. Deadline (owner, 13 Dec: "jeg vil bli ferdig til tirsdag";
   14 Dec 23:58: "vi kan forlenge fristen med 1 uke"):
   **2026-12-22 22:00 local (Tuesday evening)**. From 2026-12-22 16:00 local start no new
   feature: one lane does T901, then T902; other lanes only finish, fix and document what is
   open. After the deadline: if T902 is not done, do only T902; else work the Fullstack order
   (§0 "Fullstack phase"). (This deadline is track A's; track B: see §0.)
2. Lock: if `.autobuild/lock` exists and its UTC time is less than 150 minutes old, another
   run is working: append one line to LOG.md and stop. Otherwise write the current UTC
   time and your session's start into `lock`. Delete `lock` as your very last action.
3. Free disk on C: below 3 GB: log it, delete `lock`, stop.
   Cause on 13 Dec: three background commands wrote 12.5 GB of repeated error lines into their
   task output files (Temp\claude\...\tasks\*.output), and the full disk emptied a source file.
   Never run an unbounded loop in the background; pipe noisy commands through `| tail -200`;
   stop any background task whose output passes 100 MB. After a disk-full error, run
   `git status` and restore files that were emptied.
   **Root cause found 13 Dec 17:20 (it happened again in runs 15-17, 5 GB each):** a bare
   `python` (or `python -`, or a bash heredoc typed into PowerShell) starts Python 3.14's
   interactive REPL with no console; it loops "WinError 6 / 123" into the task output until
   killed. Never start `python`/`py` without a script: only `python -I <file>.py` (write the
   script to a scratch file first) or `python -c "..."`. Put this sentence verbatim into
   every lane's brief.
4. Read, in order: this brief, `STATUS.md`, the last 60 lines of `LOG.md`, `PLAN.md`,
   then `AGENTS.md` in the work tree (the library's rules; follow them exactly, except
   that committing to `autobuild` is allowed, see 4).
5. `git status`. A dirty tree means a run died: look at the diff; if it is a coherent,
   finished piece and the checks pass, commit it; otherwise
   `git stash push -u -m "autobuild-abandoned-<UTC time>"` and note it in LOG.md. Never
   `git reset --hard`, never `git clean`, never discard work without stashing.
6. If `main` has commits that `autobuild` lacks (`git log autobuild..main`), merge them:
   `git merge main --no-edit`. On a conflict: `git merge --abort`, log it, go on without.
   Exception (owner session, 13 Dec 21:45): when the conflict is only in generated files
   (`docs.json`, `ai/**`, gallery options) or in lists both sides appended to (`elm.json`
   exposed-modules, CHANGELOG, Catalog), resolve it by keeping both sides and regenerating
   (`npm run gen:ai-docs`, `npm run gen:gallery`), run the checks and commit the merge:
   main must stay an ancestor of `autobuild`, or delivery to main stops for good.

## 2. Choose the work

- Run number = last run number in STATUS.md + 1.
- Take tasks from the **"Tuesday order"** list at the top of PLAN.md, top down; tasks under
  "After Tuesday" only when every Tuesday task is done or taken by a lane. A task too big
  for one lane in one run: split it into slices in PLAN.md and hand the slices to lanes.
- **Review every 4th run** (run 16, 20, 24 ...), but not as a stop: one lane (a fresh Opus
  subagent given only `git log -p` of the commits since the last review and AGENTS.md)
  reviews while the other lanes keep building; you fix confirmed problems in the same run
  and re-rank the Tuesday order.

## 3. Do it

- **Big runs, parallel lanes (owner, 13 Dec 12:00: "større endringer per jobb ... en del
  parallelle jobber ... ferdig til tirsdag").** Up to run 13 a run made ~10 commits; that
  pace does not finish by Tuesday. Every run now works as an orchestrator of **4-6 lanes
  in parallel**:
  - A lane = one implementer subagent that owns one whole task or slice end to end
    (design within the task's note, code, docs, tests, showcase), on a file set no other
    lane touches. Write the lane table (lane, task, model, files owned) into LOG.md before
    starting them. Shared files (website/src/Page/Gallery/Catalog.elm, src exposure in
    elm.json, ai/ docs, CHANGELOG) belong to you alone: lanes tell you what to add there.
  - Model per lane: `opus` for a new component, public API design or a hard bug; `sonnet`
    for well-specified work (slices with a survey, tests, showcase, docs, browser QA);
    `haiku` for mechanical work a tool verifies.
  - Start all lanes in one message (several Agent calls, `run_in_background: true`). While
    they work you take the hardest slice yourself, then integrate: when a lane reports,
    review its diff, run the tests (you alone), fix, `npm run format`, commit that task at
    once, and start a new lane on the next task in the order, so 4+ lanes stay busy until
    the 85-minute mark.
  - Bigger slices: a lane should deliver a finished, exposed feature (with docs, tests,
    showcase, both locales, Remote states), not a core-only step, unless the task's note
    says the slice must stay unexposed.
- Budget: stop starting new lanes 85 minutes after your start, stop new edits at 95, by
  115 minutes everything must be verified, committed and logged. A half-done slice is
  stashed (one stash per lane, named after the task), not committed. The task fires every
  30 minutes; a run that finds the lock held just stops, so the next run begins shortly
  after you finish.
- Quality bar: compare each component you touch with the best in class (AG Grid, MUI X,
  Radix, Ant Design, Mantine, Carbon, Fluent, Spectrum) for keyboard, ARIA, states, density
  and edge cases, and close the gaps you find in the same run (or add them to PLAN.md).
  Finished means: documented, tested, in the website showcase, keyboard- and screen-reader-
  sound, all Remote states, both locales. Not just "compiles and passes".
- Models: you are Opus 5.5 and do the design work yourself. Delegate with the Agent tool:
  `model: "sonnet"` for well-specified implementation, test writing, doc sweeps and
  browser QA scripts (review its diff before committing); `model: "haiku"` for mechanical
  jobs a tool will verify (renames, formatting fixes, finding usages). Give each subagent
  the absolute work-tree path, the exact task, the AGENTS.md rules that matter and what
  done looks like. Never two subagents editing the same files; never two `elm-test` in one
  directory at once.
- Lane rules:
  - Lanes must not run `elm-test` or `npm test` (one test run per directory at a time; you
    run them). They compile with `node_modules/.bin/elm make --docs=<own scratch>/docs.json`
    (library) or the app's own `elm make`, and may write tests you then run.
  - One extra read-only lane per run surveys the next 2-3 tasks in the order that have no
    survey yet, so the next run can start its lanes at once.
  - A fresh Opus subagent reviews the diff before you commit a public API change.
  - Subagents start in the owner's checkout: every brief must say "work only in
    <workspace>\elm-klar-auto (Bash <workspace>/elm-klar-auto),
    use absolute paths, never edit <workspace>\elm-klar, never commit,
    never use git stash/reset/checkout". Do not use `isolation: "worktree"` (it would branch
    from `main`, not `autobuild`). You alone commit.
  - Log in LOG.md which subagents ran, on what model, and what they produced.
- The public API is not published yet and may change, but keep it small: one way to do
  each thing (AGENTS.md rule 8). Update module docs, then `npm run gen:ai-docs`.
- Browser QA: the built-in browser pane is throttled. Use headless Chrome over CDP:
  `C:\Program Files\Google\Chrome\Application\chrome.exe --headless=new
  --remote-debugging-port=9333 --remote-allow-origins=* --user-data-dir=<scratch>\chrome`
  started with PowerShell `Start-Process -PassThru -WindowStyle Hidden`; drive it from a
  node script (Node has global WebSocket/fetch); kill only by the PID you started.
  Elm draws in requestAnimationFrame: wait two frames before reading the DOM.
- Shell pitfalls: write Elm (backslash lambdas) with the Write/Edit tools, never heredocs
  or sed; Elm reports errors one module at a time; Windows tools add CRLF/BOM, so
  `npm run format` before committing. Go is at `apps/kitchen-sink/.tools/go/bin/go.exe`.

## 4. Verify and commit

- Always: `npm run format`, `npm run check:quick`, `npm test -- --workers 2`.
  If you touched website/, apps/ or browser behaviour, also the matching parts of
  `npm run check` (build:website, build:apps, test:browser, verify:apps).
- Only green work is committed. Commit on `autobuild` in the work tree, small logical
  commits, English message in the repository's style ("Add ...", "Make ..."), ending with
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- **Deliver to main (owner, 13 Dec 22:00: "alt skal inn i main").** At the end of every run,
  after your last commit, if `npm run check:quick` and `npm test` were green on that commit
  (and test:browser, where you ran it, had no failure that also fails alone):
  1. `git -C <workspace>/elm-klar status --porcelain` must print nothing and
     `git -C <workspace>/elm-klar branch --show-current` must print `main`;
     otherwise the owner is working there: skip, and log "main not updated: owner's
     checkout busy".
  2. `git merge-base --is-ancestor main <your branch>` must hold (it does, because every
     run merges `main` first, section 1 step 6); otherwise skip and log it.
  3. `git -C <workspace>/elm-klar merge --ff-only <your branch>` (track A:
     `autobuild`, which also carries track B's work it merged; track B: `autobuild-b`, but
     only after track A has stopped, Tue 22 Dec 22:00, and only after it has merged
     `autobuild`). Fast-forward only: never a merge commit, never `--force`, never reset.
  Log the new `main` hash in LOG.md/LOG-B.md and STATUS.md. Nothing is pushed.
- **Never** push, tag, `elm publish`, `elm bump`, open PRs, merge into `main` except the
  fast-forward above, or touch the
  owner's checkout. Never send anything to an outside service except reading public
  documentation pages.

## 5. Record (always, even if the run failed)

- PLAN.md: tick the task `[x]` with the commit hash, or mark it `[!]` with why.
- LOG.md: append `## Run N — <local time>` with task, what changed, checks run and their
  result, commit hashes, problems, duration, and which models you used.
- STATUS.md (Norwegian, short, for the owner): update the header lines "Siste kjøring",
  "Kjøringer", "Ferdige oppgaver x/y", "Sist grønn full sjekk", and keep a running
  "Neste" line. Keep the whole file under 60 lines.
- Write the other track's turn into `.autobuild/turn` (§0 "Turns" step 3), then delete
  `.autobuild/lock` (track B: `lock-b`). Then finish with a two-line summary as your final message.
