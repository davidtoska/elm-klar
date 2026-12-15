package main

import (
	"database/sql"
	"math/rand/v2"
	"sort"
	"strconv"
	"strings"
	"time"
)

// seedEpisode is one fault episode before it is written.
type seedEpisode struct {
	service    string
	kind       string
	cause      string
	magnitude  float64
	start      time.Time
	planned    time.Time
	ended      bool
	deployAt   time.Time // the deploy it follows, matched by service and moment; zero for none
	hasDeploy  bool
	deployByID int64
}

// scriptedEpisodes are the five faults of the last 24 hours (plan 3.4), relative to now. The four
// that follow a deploy match the deploys of seedDeploys (scriptedDeploys) to the minute.
var scriptedEpisodes = []struct {
	service   string
	kind      string
	cause     string
	magnitude float64
	before    time.Duration // start, before now
	length    time.Duration
	ongoing   bool
	deployAgo time.Duration // the deploy before now; 0 for none
}{
	{"orders-db", "saturation", "capacity", 10, 14*time.Hour + 50*time.Minute, 60 * time.Minute, false, 0},
	{"search", "errors", "deploy", 6, 5*time.Hour + 25*time.Minute, 40 * time.Minute, false, 5*time.Hour + 35*time.Minute},
	{"invoicing", "latency", "deploy", 3, 3 * time.Hour, 60 * time.Minute, false, 3*time.Hour + 8*time.Minute},
	{"image-proxy", "latency", "deploy", 3, 40 * time.Minute, 90 * time.Minute, true, 52 * time.Minute},
	{"shipping", "errors", "deploy", 4, 25 * time.Minute, 60 * time.Minute, true, 37 * time.Minute},
}

// rowInserter writes rows 100 at a time with one prepared statement per shape.
type rowInserter struct {
	tx      *sql.Tx
	head    string
	tuple   string
	perRow  int
	pending []any
	rows    int
}

func newRowInserter(tx *sql.Tx, head string, columns int) *rowInserter {
	return &rowInserter{tx: tx, head: head, tuple: "(" + placeholders(columns) + ")", perRow: columns}
}

func (r *rowInserter) add(values ...any) error {
	r.pending = append(r.pending, values...)
	r.rows++
	if r.rows == 100 {
		return r.flush()
	}
	return nil
}

func (r *rowInserter) flush() error {
	if r.rows == 0 {
		return nil
	}
	query := r.head + strings.TrimSuffix(strings.Repeat(r.tuple+",", r.rows), ",")
	_, err := r.tx.Exec(query, r.pending...)
	r.pending, r.rows = r.pending[:0], 0
	return err
}

// seedTelemetry writes the series, the episodes and both tiers of points. Every point is valueAt of
// the model, and the hour point is the mean of the hour's minute values, so stored equals model.
func seedTelemetry(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	type svc struct {
		id        int64
		key, kind string
		tier      int
	}
	var services []svc
	rows, err := tx.Query(`SELECT id,key,kind,tier FROM services ORDER BY id`)
	if err != nil {
		return err
	}
	byKey := map[string]svc{}
	for rows.Next() {
		var s svc
		if err = rows.Scan(&s.id, &s.key, &s.kind, &s.tier); err != nil {
			rows.Close()
			return err
		}
		services = append(services, s)
		byKey[s.key] = s
	}
	rows.Close()

	// Deploys the episodes can follow: one per row, oldest first.
	type deployRef struct {
		id      int64
		service int64
		at      time.Time
	}
	var deploys []deployRef
	byAt := map[string]int64{}
	rows, err = tx.Query(`SELECT id,service_id,at FROM deploys ORDER BY at,id`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var d deployRef
		var at string
		if err = rows.Scan(&d.id, &d.service, &at); err != nil {
			rows.Close()
			return err
		}
		d.at = parseStamp(at)
		deploys = append(deploys, d)
		byAt[at+"/"+fmtID(d.service)] = d.id
	}
	rows.Close()

	var episodes []seedEpisode
	for _, e := range scriptedEpisodes {
		s, ok := byKey[e.service]
		if !ok {
			continue
		}
		ep := seedEpisode{service: e.service, kind: e.kind, cause: e.cause, magnitude: e.magnitude, start: now.Add(-e.before)}
		ep.planned = ep.start.Add(e.length)
		ep.ended = !e.ongoing
		if e.deployAgo > 0 {
			if id, found := byAt[stamp(now.Add(-e.deployAgo))+"/"+fmtID(s.id)]; found {
				ep.hasDeploy, ep.deployByID = true, id
			}
		}
		episodes = append(episodes, ep)
	}

	// Random episodes: 70 % start 3-15 minutes after a deploy of the same service. They stay out of
	// the last 26 hours so the scripted faults are the whole of "now".
	latest := now.Add(-26*time.Hour - 130*time.Minute)
	earliest := now.Add(-time.Duration(size.episodeDays) * 24 * time.Hour)
	var candidates []deployRef
	for _, d := range deploys {
		if d.at.After(earliest) && d.at.Before(latest) {
			candidates = append(candidates, d)
		}
	}
	serviceByID := map[int64]svc{}
	var weighted []svc
	for _, s := range services {
		serviceByID[s.id] = s
		w := 1
		switch s.tier {
		case 1:
			w = 4
		case 2:
			w = 2
		}
		for i := 0; i < w; i++ {
			weighted = append(weighted, s)
		}
	}
	for len(episodes) < size.episodes && len(weighted) > 0 {
		kind := "errors"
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
		mag := 1.0
		switch kind {
		case "latency":
			mag = 0.3 + 0.6*rng.Float64()
			if !minor {
				mag = 2 + 4*rng.Float64()
			}
		case "errors":
			mag = 0.5 + 1.3*rng.Float64()
			if !minor {
				mag = 3 + 12*rng.Float64()
			}
		case "saturation":
			mag = 2 + 4*rng.Float64()
			if !minor {
				mag = 8 + 12*rng.Float64()
			}
		}
		length := time.Duration(10+rng.IntN(50)) * time.Minute
		if !minor {
			length = time.Duration(30+rng.IntN(90)) * time.Minute
		}
		ep := seedEpisode{kind: kind, magnitude: float64(int(mag*10)) / 10, ended: true}
		if len(candidates) > 0 && rng.IntN(100) < 70 {
			d := candidates[rng.IntN(len(candidates))]
			ep.service = serviceByID[d.service].key
			ep.start = d.at.Add(time.Duration(3+rng.IntN(13)) * time.Minute)
			ep.cause, ep.hasDeploy, ep.deployByID = "deploy", true, d.id
		} else {
			s := weighted[rng.IntN(len(weighted))]
			ep.service = s.key
			span := latest.Sub(earliest)
			ep.start = earliest.Add(time.Duration(rng.Int64N(int64(span))))
			switch {
			case s.kind == "external":
				ep.cause = "external"
			case kind == "saturation":
				ep.cause = "capacity"
			default:
				ep.cause = "dependency"
			}
		}
		ep.start = ep.start.Truncate(time.Minute)
		ep.planned = ep.start.Add(length)
		if ep.planned.After(latest.Add(130 * time.Minute)) {
			continue
		}
		episodes = append(episodes, ep)
	}
	sort.SliceStable(episodes, func(i, j int) bool { return episodes[i].start.Before(episodes[j].start) })
	for i, e := range episodes {
		var ended, deploy any
		if e.ended {
			ended = stamp(e.planned)
		}
		if e.hasDeploy {
			deploy = e.deployByID
		}
		if _, err = tx.Exec(`INSERT INTO fault_episodes(id,service_id,kind,cause,magnitude,started_at,planned_end,ended_at,deploy_id) VALUES(?,?,?,?,?,?,?,?,?)`,
			i+1, byKey[e.service].id, e.kind, e.cause, e.magnitude, stamp(e.start), stamp(e.planned), ended, deploy); err != nil {
			return err
		}
	}

	model, err := loadModel(tx)
	if err != nil {
		return err
	}
	seriesID := int64(0)
	series := newRowInserter(tx, `INSERT INTO metric_series(id,service_id,metric,unit) VALUES `, 4)
	points := newRowInserter(tx, `INSERT INTO metric_points(series_id,tier,ts,value,peak) VALUES `, 5)
	nowMinute := minuteOf(now)
	firstMinute := nowMinute - int64(size.minutePoints) + 1
	currentHour := now.Unix() / 3600
	for _, s := range services {
		ms := model.byID[s.id]
		for _, metric := range metricNames {
			seriesID++
			if err = series.add(seriesID, s.id, metric, metricUnits[metric]); err != nil {
				return err
			}
			for m := firstMinute; m <= nowMinute; m++ {
				v := valueAt(ms, metric, m)
				if err = points.add(seriesID, tierMinute, m*60, v, v); err != nil {
					return err
				}
			}
			for h := currentHour - int64(size.hourPoints) + 1; h <= currentHour; h++ {
				mean, peak, ok := hourStats(ms, metric, h*3600, nowMinute)
				if !ok {
					continue
				}
				if err = points.add(seriesID, tierHour, h*3600, mean, peak); err != nil {
					return err
				}
			}
		}
	}
	if err = series.flush(); err != nil {
		return err
	}
	return points.flush()
}

func fmtID(n int64) string { return strconv.FormatInt(n, 10) }
