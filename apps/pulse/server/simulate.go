package main

import (
	"fmt"
	"math/rand/v2"
	"strings"
	"sync"
	"time"
)

// The simulated platform (plan 6.4). One step brings the system to `now` in the caller's
// transaction: episodes that are due end, new faults and deploys may start, then the minute points
// and the running hour's point of every series are written from the model. Logs, rule evaluation,
// escalation and maintenance posts join in their own slices.

// simClock is the server clock of a demo that does not run on the wall clock: virtual (it moves
// 60 s per tick) or frozen (it moves only through POST /simulator/step).
type simClock struct {
	mu   sync.Mutex
	t    time.Time
	mode string // "virtual" or "frozen"
}

func newSimClock(t time.Time, mode string) *simClock { return &simClock{t: t.UTC(), mode: mode} }

func (c *simClock) now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *simClock) advance(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

func (c *simClock) set(t time.Time) {
	c.mu.Lock()
	c.t = t
	c.mu.Unlock()
}

// pointBatch writes metric points 100 rows at a time as upserts, on a pool or a transaction.
type pointBatch struct {
	db      DB
	pending []any
	rows    int
}

const pointHead = `INSERT INTO metric_points(series_id,tier,ts,value,peak) VALUES `
const pointTail = ` ON CONFLICT(series_id,tier,ts) DO UPDATE SET value=excluded.value, peak=excluded.peak`

func (b *pointBatch) add(series, tier, ts int64, value, peak float64) error {
	b.pending = append(b.pending, series, tier, ts, value, peak)
	b.rows++
	if b.rows == 100 {
		return b.flush()
	}
	return nil
}

func (b *pointBatch) flush() error {
	if b.rows == 0 {
		return nil
	}
	q := pointHead + strings.TrimSuffix(strings.Repeat("(?,?,?,?,?),", b.rows), ",") + pointTail
	_, err := b.db.Exec(q, b.pending...)
	b.pending, b.rows = b.pending[:0], 0
	return err
}

// newestMinute is the newest stored minute point (a Unix minute), 0 when there is none. Every series
// is written together, so the first series speaks for all.
func newestMinute(db DB) (int64, error) {
	var ts int64
	err := db.QueryRow(`SELECT COALESCE(MAX(ts),0) FROM metric_points WHERE tier=? AND series_id=(SELECT COALESCE(MIN(id),0) FROM metric_series)`, tierMinute).Scan(&ts)
	return ts / 60, err
}

// writePoints stores the minute points from `from` to now's minute and the hour points of every hour
// from hourFrom to now's hour, for every series, as the model gives them. The running hour's value
// is the mean of the minutes so far (hourStats with lastMinute). Writing a point again changes
// nothing unless an episode changed.
func writePoints(db DB, now time.Time, from, hourFrom int64) error {
	nowMin := minuteOf(now)
	if from > nowMin {
		from = nowMin
	}
	if lo := nowMin - retentionMinutes + 1; from < lo {
		from = lo
	}
	if lo := nowMin/60 - retentionHours + 1; hourFrom < lo {
		hourFrom = lo
	}
	if hourFrom > from/60 {
		hourFrom = from / 60
	}
	model, err := loadModel(db)
	if err != nil {
		return err
	}
	type series struct {
		id, service int64
		metric      string
	}
	var all []series
	rows, err := db.Query(`SELECT id,service_id,metric FROM metric_series ORDER BY id`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var s series
		if err = rows.Scan(&s.id, &s.service, &s.metric); err != nil {
			rows.Close()
			return err
		}
		all = append(all, s)
	}
	rows.Close()
	batch := &pointBatch{db: db}
	for _, s := range all {
		ms := model.byID[s.service]
		if ms == nil {
			continue
		}
		for m := from; m <= nowMin; m++ {
			v := valueAt(ms, s.metric, m)
			if err = batch.add(s.id, tierMinute, m*60, v, v); err != nil {
				return err
			}
		}
		for h := hourFrom; h <= nowMin/60; h++ {
			if mean, peak, ok := hourStats(ms, s.metric, h*3600, nowMin); ok {
				if err = batch.add(s.id, tierHour, h*3600, mean, peak); err != nil {
					return err
				}
			}
		}
	}
	return batch.flush()
}

// retention deletes machine data only: minute points past 24 hours and hour points past 90 days
// (idempotency keys are klar's to prune). Naming the series lets each delete start at its oldest point; without it
// SQLite reads the whole table.
func retention(db DB, now time.Time) error {
	nowMin := minuteOf(now)
	if _, err := db.Exec(`DELETE FROM metric_points WHERE series_id IN(SELECT id FROM metric_series) AND tier=? AND ts<?`, tierMinute, (nowMin-retentionMinutes+1)*60); err != nil {
		return err
	}
	_, err := db.Exec(`DELETE FROM metric_points WHERE series_id IN(SELECT id FROM metric_series) AND tier=? AND ts<?`, tierHour, (nowMin/60-retentionHours+1)*3600)
	return err
}

// systemUser is the seeded "System" person that automation writes audit rows as.
func systemUser(db DB) (int64, error) {
	var id int64
	err := db.QueryRow(`SELECT id FROM users WHERE name='System'`).Scan(&id)
	return id, err
}

// endDueEpisodes closes the episodes whose planned end has come.
func endDueEpisodes(db DB, now time.Time) error {
	rows, err := db.Query(`SELECT e.id,e.planned_end,s.key,e.kind FROM fault_episodes e JOIN services s ON s.id=e.service_id WHERE e.ended_at IS NULL AND e.planned_end<=?`, stamp(now))
	if err != nil {
		return err
	}
	type due struct {
		id       int64
		end, key string
		kind     string
	}
	var list []due
	for rows.Next() {
		var d due
		if err = rows.Scan(&d.id, &d.end, &d.key, &d.kind); err != nil {
			rows.Close()
			return err
		}
		list = append(list, d)
	}
	rows.Close()
	if len(list) == 0 {
		return nil
	}
	sys, err := systemUser(db)
	if err != nil {
		return err
	}
	for _, d := range list {
		if _, err = db.Exec(`UPDATE fault_episodes SET ended_at=? WHERE id=?`, d.end, d.id); err != nil {
			return err
		}
		if err = systemAudit(db, now, sys, "episode.end", "episode", fmtID(d.id), "The "+d.kind+" fault on "+d.key+" ended"); err != nil {
			return err
		}
	}
	return nil
}

// faultTargets are the services faults and deploys can land on, with their weight by tier.
type faultTarget struct {
	id        int64
	key, kind string
	tier      int
}

func loadTargets(db DB) ([]faultTarget, error) {
	rows, err := db.Query(`SELECT id,key,kind,tier FROM services WHERE archived_at IS NULL ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []faultTarget
	for rows.Next() {
		var t faultTarget
		if err = rows.Scan(&t.id, &t.key, &t.kind, &t.tier); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

func weightedPick(rng *rand.Rand, list []faultTarget, deployable bool) (faultTarget, bool) {
	total := 0
	weight := func(t faultTarget) int {
		if deployable && t.kind == "external" {
			return 0
		}
		switch t.tier {
		case 1:
			return 4
		case 2:
			return 2
		}
		return 1
	}
	for _, t := range list {
		total += weight(t)
	}
	if total == 0 {
		return faultTarget{}, false
	}
	n := rng.IntN(total)
	for _, t := range list {
		if n -= weight(t); n < 0 {
			return t, true
		}
	}
	return list[0], true
}

// randomFault draws a kind, a magnitude and a length the way the seed does.
func randomFault(rng *rand.Rand) (kind string, magnitude float64, length time.Duration) {
	switch r := rng.IntN(100); {
	case r < 35:
		kind = "latency"
	case r < 75:
		kind = "errors"
	case r < 80:
		kind = "outage"
	default:
		kind = "saturation"
	}
	minor := rng.IntN(100) < 66
	switch kind {
	case "latency":
		magnitude = 0.3 + 0.6*rng.Float64()
		if !minor {
			magnitude = 2 + 4*rng.Float64()
		}
	case "errors":
		magnitude = 0.5 + 1.3*rng.Float64()
		if !minor {
			magnitude = 3 + 12*rng.Float64()
		}
	case "saturation":
		magnitude = 2 + 4*rng.Float64()
		if !minor {
			magnitude = 8 + 12*rng.Float64()
		}
	default:
		magnitude = 1
	}
	length = time.Duration(10+rng.IntN(50)) * time.Minute
	if !minor {
		length = time.Duration(30+rng.IntN(90)) * time.Minute
	}
	return kind, float64(int(magnitude*10)) / 10, length
}

// nextVersionTag is the tag after the service's newest deploy: patch plus one.
func nextVersionTag(db DB, serviceID int64) string {
	var tag string
	if err := db.QueryRow(`SELECT version_tag FROM deploys WHERE service_id=? ORDER BY at DESC, id DESC LIMIT 1`, serviceID).Scan(&tag); err != nil {
		return "v1.0.1"
	}
	var a, b, c int
	if _, err := fmt.Sscanf(tag, "v%d.%d.%d", &a, &b, &c); err != nil {
		return "v1.0.1"
	}
	return fmt.Sprintf("v%d.%d.%d", a, b, c+1)
}

// recordDeploy writes one deploy row at `at` and returns its id.
func recordDeploy(db DB, serviceID, authorID int64, at time.Time, note string, rng *rand.Rand) (int64, error) {
	sha := fmt.Sprintf("%07x", rng.Uint64()>>36)
	res, err := db.Exec(`INSERT INTO deploys(service_id,version_tag,commit_sha,author_id,at,status,note) VALUES(?,?,?,?,?,'succeeded',?)`,
		serviceID, nextVersionTag(db, serviceID), sha, authorID, stamp(at), note)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// insertEpisode writes one fault episode; deploy and injectedBy may be nil.
func insertEpisode(db DB, serviceID int64, kind, cause string, magnitude float64, start, end time.Time, deployID, injectedBy any, scenario any) (int64, error) {
	res, err := db.Exec(`INSERT INTO fault_episodes(service_id,kind,cause,magnitude,started_at,planned_end,deploy_id,injected_by,scenario) VALUES(?,?,?,?,?,?,?,?,?)`,
		serviceID, kind, cause, magnitude, stamp(start), stamp(end), deployID, injectedBy, scenario)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// startEvents is step 3: with small probabilities a fault starts (about one in ten hours, two
// random ones at most) or a deploy is recorded in working hours, often followed by a waiting fault.
func startEvents(db DB, now time.Time, rng *rand.Rand, minutes int64) error {
	if minutes < 1 {
		minutes = 1
	}
	if minutes > 60 {
		minutes = 60
	}
	targets, err := loadTargets(db)
	if err != nil || len(targets) == 0 {
		return err
	}
	var active int
	if err = db.QueryRow(`SELECT COUNT(*) FROM fault_episodes WHERE ended_at IS NULL AND injected_by IS NULL AND planned_end>?`, stamp(now)).Scan(&active); err != nil {
		return err
	}
	sys, err := systemUser(db)
	if err != nil {
		return err
	}
	minute := now.Truncate(time.Minute)
	if active < 2 && rng.Float64() < float64(minutes)/600 {
		t, _ := weightedPick(rng, targets, false)
		kind, mag, length := randomFault(rng)
		cause := "dependency"
		switch {
		case t.kind == "external":
			cause = "external"
		case kind == "saturation":
			cause = "capacity"
		}
		id, err := insertEpisode(db, t.id, kind, cause, mag, minute, minute.Add(length), nil, nil, nil)
		if err != nil {
			return err
		}
		active++
		if err = systemAudit(db, now, sys, "episode.start", "episode", fmtID(id), "A "+kind+" fault started on "+t.key); err != nil {
			return err
		}
	}
	local := now.Unix() + osloOffset(now.Unix())
	hour := (local % 86400) / 3600
	if hour >= 7 && hour < 16 && rng.Float64() < float64(minutes)/45 {
		t, ok := weightedPick(rng, targets, true)
		if !ok {
			return nil
		}
		var author int64
		if err = db.QueryRow(`SELECT id FROM users WHERE active=1 AND role IN('admin','lead','engineer') ORDER BY id LIMIT 1 OFFSET ?`, rng.IntN(8)).Scan(&author); err != nil {
			if err = db.QueryRow(`SELECT id FROM users WHERE active=1 AND role='admin' ORDER BY id LIMIT 1`).Scan(&author); err != nil {
				return err
			}
		}
		id, err := recordDeploy(db, t.id, author, now, deployNotes[rng.IntN(len(deployNotes))], rng)
		if err != nil {
			return err
		}
		if err = systemAudit(db, now, sys, "deploy.record", "deploy", fmtID(id), "Deployed "+t.key); err != nil {
			return err
		}
		if active < 2 && rng.IntN(100) < 25 {
			kind, mag, length := randomFault(rng)
			start := minute.Add(time.Duration(3+rng.IntN(13)) * time.Minute)
			eid, err := insertEpisode(db, t.id, kind, "deploy", mag, start, start.Add(length), id, nil, nil)
			if err != nil {
				return err
			}
			if err = systemAudit(db, now, sys, "episode.start", "episode", fmtID(eid), "A "+kind+" fault is coming on "+t.key); err != nil {
				return err
			}
		}
	}
	return nil
}

// simulateStep brings the system to now (plan 6.4 steps 1 and 3, plus the hourly retention). It takes
// the clock and the random source as arguments so a test can run 300 steps with a fixed seed.
func simulateStep(db DB, now time.Time, rng *rand.Rand) error {
	now = now.UTC().Truncate(time.Second)
	newest, err := newestMinute(db)
	if err != nil {
		return err
	}
	nowMin := minuteOf(now)
	if err = endDueEpisodes(db, now); err != nil {
		return err
	}
	gap := nowMin - newest
	if newest == 0 {
		gap = 1
	}
	if err = startEvents(db, now, rng, gap); err != nil {
		return err
	}
	from := nowMin
	if newest > 0 && newest+1 < from {
		from = newest + 1
	}
	hourFrom := nowMin / 60
	if newest > 0 {
		hourFrom = newest / 60
	}
	if err = writePoints(db, now, from, hourFrom); err != nil {
		return err
	}
	if err = writeLogs(db, now); err != nil {
		return err
	}
	if err = syncErrors(db, now); err != nil {
		return err
	}
	if err = evaluateAlerts(db, now); err != nil {
		return err
	}
	if err = escalateDue(db, now); err != nil {
		return err
	}
	if err = advanceMaintenance(db, now); err != nil {
		return err
	}
	if err = simulateResponders(db, now); err != nil {
		return err
	}
	if newest > 0 && newest/60 != nowMin/60 {
		return retention(db, now)
	}
	return nil
}

// catchUp fills the gap between the newest stored minute and now, so a database seeded on Monday and
// opened on Thursday shows Thursday with no hole. It does nothing when the gap is under a minute.
// Logs follow over the whole gap, up to seven days (S9).
func catchUp(store *Store, now time.Time) error {
	now = now.UTC().Truncate(time.Minute)
	tx, err := store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	newest, err := newestMinute(tx)
	if err != nil {
		return err
	}
	if newest == 0 || minuteOf(now)-newest < 1 {
		return nil
	}
	if err = endDueEpisodes(tx, now); err != nil {
		return err
	}
	if err = writePoints(tx, now, newest+1, newest/60); err != nil {
		return err
	}
	if err = retention(tx, now); err != nil {
		return err
	}
	if err = writeLogs(tx, now); err != nil {
		return err
	}
	if err = syncErrors(tx, now); err != nil {
		return err
	}
	if err = evaluateAlerts(tx, now); err != nil {
		return err
	}
	return tx.Commit()
}
