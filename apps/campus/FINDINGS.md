# Campus: findings

## S1 (server only, runs B6 to B8)

- No Klar friction: S1 has no Elm client, so no Klar module was used yet.
- The B7 "hang" of `go test ./server -short` was not a hang: under the load of that run the
  first compile of the test binary (SQLite included) took more than three minutes with no
  output. Built alone, the whole `-short` suite runs in about 20 s. Lesson for later runs:
  when a Go test seems stuck, `go test -c` first, then run the binary with `-test.run`.
- The full seed failed with `UNIQUE constraint failed: rooms.code`: the extra classrooms
  (`C2nn`) and the art and music rooms (`C11n`) reused home-room codes of years 12 and 13,
  which only exist at six groups per year. Extra classrooms now take the free numbers of
  floor C2; art and music rooms are `C12n` and `C13n`. The small seed is unchanged.
- The full seed then failed with `UNIQUE constraint failed: students.number`: the seat key
  of the named students was `year*100 + group*10 + place`, which repeats once a group has
  more than 10 places, so a numbered edge case was added twice. The key is now
  `specialKey(year, group, place)`. `TestFullSeed` counted only `active` students
  (1 079 with the one on leave); it now counts active and on leave (1 080).
- Go 1.22+ query parsing drops a parameter that contains a raw `;`, so
  `sort=id;DROP TABLE users` reaches the handler as no sort at all (200). The injection
  test now sends the semicolon encoded (`%3B`), which does reach the sort check (422).

## S2 (client shell, run B8)

- Back after sign-out showed the old page: Chromium restores the previous document from the
  back/forward cache with its data, and `Cache-Control: no-cache` on `index.html` does not stop
  that. The server now sends `no-store` on HTML documents (scripts and styles stay `no-cache`):
  a small deviation from COMMON 1.16, kept because browser case C2 needs it. Not a Klar issue.
- A write needs a JSON body and a JSON `Content-Type` (415 otherwise). `Http.emptyBody` on the
  sign-out `DELETE` therefore failed on the server while the client already showed sign-in, so the
  session stayed alive; found because C3 started signed in as the wrong person. `Main` now sends
  `{}`. A helper in `Api.request` that always sends a JSON body for a non-GET would remove the trap
  for every page (not done: Campus has two writes so far).
- `ServerList` with the page's own filters kept in the address (ledger's pattern, copied): the
  filters are `SegmentedControl`s and one `Select` outside the table; `Select.setValue` must be
  called when the address changes, and the group options arrive after the list. It works, but it is
  about 150 lines of glue per list (address to filters, filters to address, loop guard). A
  `ServerList` that owned simple choice filters would remove most of it (KLAR GAP request, no
  workaround marker needed: nothing is missing, it is only long).
- No Klar component was missing for S2. `Stat.remote` with its own retry, `StatusPage`, `CardList`
  and `Popover` did what their docs say.
