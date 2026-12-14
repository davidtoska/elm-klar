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
