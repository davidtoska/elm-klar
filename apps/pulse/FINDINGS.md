# Pulse: findings

Written by the orchestrator of track B run B3 from lane L6's report (the lane could not write
this file itself).

## Library friction

1. `ServerList`'s request has no fixed wire format. Pulse takes `offset`, `limit`, `q`, `sort`,
   `dir` and a `rule` holding the JSON of `Rule.encode (Rule.settled ...)`. Every app writes its
   own JSON-rule-to-SQL translation; a Go reference for the rule format would help.
2. The server refuses operators a field does not offer (`inPeriod`, and `gt` on text). The Elm
   side should limit them with `Rule.withOperators`.
3. Counting 1 000 000 rows on every page costs too much: the server keeps a 30 s count cache
   keyed by the filter, so it can always send a total.

## Application notes

- Sorting the log explorer by an unindexed column (duration, status, host) over 1 000 000 rows
  takes about 4.8 s. Add indexes or offer sorting only on indexed columns (S2).
- Seeding 1 000 000 log lines plus 80 640 metric samples took 223 s on a heavily loaded machine
  (target: under a minute). Next: `PRAGMA synchronous=OFF` during the seed, bigger batches, and
  indexes built after the bulk load.
- Measured on the full seed: first page 0.29 s, offset 900 000 0.10 s, filtered at offset 20 000
  0.11 s.

## Slice S2 (lane L6, run B4)

4. `Klar.Chart` has no time axis: `line` takes `categories` (strings) or `dates`
   (`Date.Date`, whole days). Five-minute samples over 1 h to 7 d are drawn as categories
   (`HH:MM`, or `DD. HH:MM` beyond two days) with `Chart.maxLabels 8`; the gaps between
   samples are not to scale. A `Chart.times : List Time.Posix -> Attribute msg` is wanted.
5. `Settings.encodePreferences` writes `mode` and the density `normal`; the S1 server took
   `theme` and only `comfortable`/`compact`, so PUT /preferences with the Klar body was a 422.
   The server now takes both shapes. The wire format of preferences could be in the docs of
   `Klar.Settings` next to a server example.
6. klar-lint reports `Drawer.open ""` (opener without id), while the `Klar.Drawer` docs say a
   drawer opened from `Table.onRowClick` must pass `""`. Marked `klar-lint: verified` in
   `Page/Logs.elm`; the lint rule should accept a drawer opened from a row click.
7. elm/time has no RFC 3339 parser and `Klar.Timeline.event` needs a `Time.Posix`; the app
   carries its own (`Session.parseTime`). A `Klar.Date`/`Settings` helper would save every app
   this.
8. Restricting sorting to indexed columns needs `Table.unsortable` on each other column of the
   ServerList table; there is no list-level "sortable columns" setting.

## Application notes (S2)

- Sorts by host, status and duration are now refused (422 on `sort`) instead of scanning a
  million rows; the table marks those columns `unsortable`.
- Seed: `PRAGMA synchronous=OFF` for the seed, 500 log rows and 1 000 samples per insert, log
  indexes dropped and rebuilt inside the seed transaction. The full seed was not re-timed in
  this slice (the machine was shared); the Go tests use a 200 to 5 000 line seed.
