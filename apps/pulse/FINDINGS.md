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
