package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"strconv"
	"strings"
	"time"
)

// logTemplate is one kind of line. The numbers in format are filled from the random source; a line
// with http set carries a status, a duration (its last number) and a trace id.
type logTemplate struct {
	level  int
	format string
	http   bool
	status int
	count  int // how many %d the format has
}

const (
	levelDebug = 1
	levelInfo  = 2
	levelWarn  = 3
	levelError = 4
	levelFatal = 5
)

var logLevelNames = []string{"", "debug", "info", "warn", "error", "fatal"}

// logTemplates are the shapes of a line, by index (the template_id column). Their weights are in
// logTemplateFor.
var logTemplates = []logTemplate{
	{levelInfo, "GET /api/v1/items/%d 200 in %dms", true, 200, 2},
	{levelInfo, "POST /api/v1/orders 201 in %dms", true, 201, 1},
	{levelDebug, "cache miss for key item:%d", false, 0, 1},
	{levelDebug, "worker %d picked up a job", false, 0, 1},
	{levelInfo, "worker %d finished a batch of %d items", false, 0, 2},
	{levelInfo, "connection pool at %d of 50 connections", false, 0, 1},
	{levelWarn, "retrying upstream call, attempt %d", false, 0, 1},
	{levelWarn, "GET /api/v1/items/%d 429 in %dms", true, 429, 2},
	{levelWarn, "slow query took %dms", false, 0, 1},
	{levelError, "POST /api/v1/payments 500 in %dms", true, 500, 1},
	{levelError, "upstream request timeout after %dms", true, 504, 1},
	{levelError, "connection refused by upstream", false, 0, 0},
	{levelError, "timeout while waiting for a lock, waited %dms", false, 0, 1},
	{levelFatal, "out of memory: worker %d was killed", false, 0, 1},
}

// logTemplateCuts are cumulative weights per thousand: errors are about 4 % of the lines.
var logTemplateCuts = []int{300, 450, 600, 700, 800, 880, 920, 945, 960, 975, 985, 992, 998, 1000}

func logTemplateFor(rng *rand.Rand) int {
	n := rng.IntN(1000)
	for i, cut := range logTemplateCuts {
		if n < cut {
			return i
		}
	}
	return len(logTemplates) - 1
}

type logService struct {
	id     int64
	key    string
	weight int
	hosts  []int64
	names  []string
}

// logSource is the services and hosts lines are written for.
type logSource struct {
	services []logService
	total    int
	hostName map[string]int64
}

// loadLogSource is what new lines are written for: the live services that have a host.
func loadLogSource(db DB) (*logSource, error) {
	src, err := logSourceOf(db, `WHERE archived_at IS NULL`)
	if err != nil {
		return nil, err
	}
	kept := src.services[:0]
	for _, s := range src.services {
		if len(s.hosts) > 0 {
			kept = append(kept, s)
			src.total += s.weight
		}
	}
	src.services = kept
	return src, nil
}

// loggedSource is what a search may ask for: every service, since the lines of an archived one are still there and a
// new one without a host has none yet.
func loggedSource(db DB) (*logSource, error) { return logSourceOf(db, "") }

func logSourceOf(db DB, which string) (*logSource, error) {
	src := &logSource{hostName: map[string]int64{}}
	byID := map[int64]int{}
	rows, err := db.Query(`SELECT id,key,tier FROM services ` + which + ` ORDER BY id`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var s logService
		var tier int
		if err = rows.Scan(&s.id, &s.key, &tier); err != nil {
			rows.Close()
			return nil, err
		}
		s.weight = 4 - tier
		byID[s.id] = len(src.services)
		src.services = append(src.services, s)
	}
	rows.Close()
	hosts, err := db.Query(`SELECT id,name,service_id FROM hosts ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer hosts.Close()
	for hosts.Next() {
		var id, service int64
		var name string
		if err = hosts.Scan(&id, &name, &service); err != nil {
			return nil, err
		}
		if i, ok := byID[service]; ok {
			src.services[i].hosts = append(src.services[i].hosts, id)
			src.services[i].names = append(src.services[i].names, name)
			src.hostName[name] = id
		}
	}
	return src, hosts.Err()
}

func (src *logSource) pick(rng *rand.Rand) *logService {
	n := rng.IntN(src.total)
	for i := range src.services {
		n -= src.services[i].weight
		if n < 0 {
			return &src.services[i]
		}
	}
	return &src.services[0]
}

type logRow struct {
	ts       int64
	service  int64
	host     int64
	level    int
	template int
	message  string
	trace    any
	status   any
	duration any
	finger   any
}

// traceOf is the trace a request at ts belongs to. A request passes several services within a moment, so the
// neighbouring lines share an id, about four of them (at most 64 traces a minute): the Correlated tab
// has something to show at any rate.
func traceOf(ts, minuteNo int64, rate int) int64 {
	groups := int64(max(1, min(rate/4, 64)))
	return minuteNo*64 + ts%60000*groups/60000 + 1
}

// line makes one line of a service on a host at ts, where rate lines are written a minute.
func (src *logSource) line(rng *rand.Rand, ts, minuteNo int64, rate int, s *logService, host int64) logRow {
	t := logTemplateFor(rng)
	tpl := logTemplates[t]
	row := logRow{ts: ts, service: s.id, host: host, level: tpl.level, template: t}
	args := make([]any, tpl.count)
	for i := range args {
		args[i] = 1 + rng.IntN(900)
	}
	if tpl.http && tpl.count > 0 {
		args[tpl.count-1] = 5 + rng.IntN(400)
	}
	if strings.Contains(tpl.format, "%d of 50") {
		args[0] = args[0].(int)%50 + 1 // a pool of 50 has at most 50 in use
	}
	row.message = fmt.Sprintf(tpl.format, args...)
	if tpl.http {
		row.status = tpl.status
		row.duration = args[tpl.count-1]
		rng.IntN(64) // the draw this once made is kept: the lines after it stay the same
		row.trace = traceOf(ts, minuteNo, rate)
	}
	if tpl.level >= levelError {
		row.finger = s.id*100 + int64(t) + 1
	}
	return row
}

// logRollupBucket is the five-minute bucket (Unix seconds) of a line's time (invariant L2).
func logRollupBucket(ts int64) int64 { return ts / 1000 / 300 * 300 }

// logSink writes lines 100 at a time and counts them into the rollup.
type logSink struct {
	tx     DB
	ins    *rowInserter
	rollup map[[3]int64]int64
	n      int
}

func newLogSink(tx DB) *logSink {
	return &logSink{tx: tx, ins: newRowInserter(tx, `INSERT INTO logs(ts,service_id,host_id,level,template_id,message,trace_id,status,duration_ms,fingerprint) VALUES`, 10), rollup: map[[3]int64]int64{}}
}

func (k *logSink) add(r logRow) error {
	k.rollup[[3]int64{logRollupBucket(r.ts), r.service, int64(r.level)}]++
	k.n++
	return k.ins.add(r.ts, r.service, r.host, r.level, r.template, r.message, r.trace, r.status, r.duration, r.finger)
}

// finish writes the last lines and adds the counts to the rollup.
func (k *logSink) finish() error {
	if err := k.ins.flush(); err != nil {
		return err
	}
	for key, n := range k.rollup {
		if _, err := k.tx.Exec(`INSERT INTO log_rollup(bucket,service_id,level,n) VALUES(?,?,?,?) ON CONFLICT(bucket,service_id,level) DO UPDATE SET n=n+excluded.n`, key[0], key[1], key[2], n); err != nil {
			return err
		}
	}
	return nil
}

// seedLogs writes the lines of the last logMinutes before now, oldest first, so ids follow time (L1).
// The small seed pins every second line to host payments-1 (plan 3.4).
func seedLogs(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	src, err := loadLogSource(tx)
	if err != nil {
		return err
	}
	if len(src.services) == 0 || size.logs == 0 {
		return nil
	}
	sink := newLogSink(tx)
	var pinned *logService
	var pinHost int64
	if size.logPin != "" {
		if id, ok := src.hostName[size.logPin]; ok {
			pinHost = id
			for i := range src.services {
				for _, h := range src.services[i].hosts {
					if h == id {
						pinned = &src.services[i]
					}
				}
			}
		}
	}
	end := now.Unix() / 60
	start := end - int64(size.logMinutes)
	for m := int64(0); m < int64(size.logMinutes); m++ {
		n := size.logs / size.logMinutes
		if int(m) < size.logs%size.logMinutes {
			n++
		}
		minute := start + m
		for i := 0; i < n; i++ {
			ts := minute*60000 + int64(i)*60000/int64(n)
			var row logRow
			if pinned != nil && i%2 == 0 {
				row = src.line(rng, ts, minute, n, pinned, pinHost)
			} else {
				s := src.pick(rng)
				row = src.line(rng, ts, minute, n, s, s.hosts[rng.IntN(len(s.hosts))])
			}
			if err = sink.add(row); err != nil {
				return err
			}
		}
		if sink.n%100000 < n {
			seedProgress("Seeding logs " + strconv.Itoa(sink.n/100000*100000) + " / " + strconv.Itoa(size.logs))
		}
	}
	return sink.finish()
}

// logKeepDays is how long lines are kept.
const logKeepDays = 7

// writeLogs adds the lines of the whole minutes since the newest stored line, up to the minute before
// now (plan 6.4 step 2 and the catch-up over the whole gap). A gap over seven days empties the table
// first. The rate is the one of the newest stored minute, so a small database stays small.
func writeLogs(tx DB, now time.Time) error {
	var newest sql.NullInt64
	if err := tx.QueryRow(`SELECT MAX(ts) FROM logs`).Scan(&newest); err != nil {
		return err
	}
	if !newest.Valid {
		return nil
	}
	last := now.Unix()/60 - 1
	from := newest.Int64/60000 + 1
	rate := 0
	if err := tx.QueryRow(`SELECT COUNT(*) FROM logs WHERE ts>=? AND ts<?`, (from-1)*60000, from*60000).Scan(&rate); err != nil {
		return err
	}
	if rate == 0 {
		rate = 100
	}
	if last-from+1 > logKeepDays*1440 {
		if _, err := tx.Exec(`DELETE FROM logs`); err != nil {
			return err
		}
		if _, err := tx.Exec(`DELETE FROM log_rollup`); err != nil {
			return err
		}
		from = last - logKeepDays*1440 + 1
	}
	if from <= last {
		src, err := loadLogSource(tx)
		if err != nil {
			return err
		}
		if len(src.services) > 0 {
			sink := newLogSink(tx)
			rng := rand.New(rand.NewPCG(uint64(from), 77))
			for m := from; m <= last; m++ {
				for i := 0; i < rate; i++ {
					s := src.pick(rng)
					if err = sink.add(src.line(rng, m*60000+int64(i)*60000/int64(rate), m, rate, s, s.hosts[rng.IntN(len(s.hosts))])); err != nil {
						return err
					}
				}
			}
			if err = sink.finish(); err != nil {
				return err
			}
		}
	}
	return retainLogs(tx, now)
}

// retainLogs drops lines older than seven days, on a bucket edge so the rollup stays equal to the lines (L2).
func retainLogs(tx DB, now time.Time) error {
	cut := now.Add(-logKeepDays*24*time.Hour).Unix() / 300 * 300
	if _, err := tx.Exec(`DELETE FROM logs WHERE ts<?`, cut*1000); err != nil {
		return err
	}
	_, err := tx.Exec(`DELETE FROM log_rollup WHERE bucket<?`, cut)
	return err
}
