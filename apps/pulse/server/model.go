package main

import (
	"database/sql"
	"hash/fnv"
	"math"
	"sort"
	"time"
)

// The simulated system (plan 3.3). valueAt is a pure function of the service's parameters, the
// metric, the minute and the episodes that reach the service: no clock, no random source. Noise
// is splitmix64 of (service, metric, minute). So the seed, the start-up catch-up, the ticker, the
// comparison series and the seeded alert history all give the same number for the same minute.

const (
	tierMinute = 60
	tierHour   = 3600
)

// metricNames are the stored metrics, in series order. error_rate is derived on read.
var metricNames = []string{"requests", "errors", "latency_p50", "latency_p95", "cpu", "memory", "saturation"}

var metricUnits = map[string]string{
	"requests": "req/min", "errors": "err/min", "latency_p50": "ms", "latency_p95": "ms",
	"cpu": "%", "memory": "%", "saturation": "%", "error_rate": "%",
}

func metricIndex(metric string) int {
	for i, m := range metricNames {
		if m == metric {
			return i
		}
	}
	return -1
}

// svcParams are the constants of one service, derived from its key, kind and tier.
type svcParams struct {
	kind         string
	baseRequests float64 // per minute at full load
	baseLatency  float64 // p50 in ms at no load
	baseErrors   float64 // ratio, 0.001 to 0.004
	stateful     bool
	nightZero    bool // legacy-batch: no requests between 22:00 and 06:00 local time (the zero case)
}

func paramsFor(key, kind string, tier int) svcParams {
	h := fnv.New64a()
	_, _ = h.Write([]byte(key))
	sum := h.Sum64()
	f1 := float64(sum&0xffff) / 65535
	f2 := float64((sum>>16)&0xffff) / 65535
	f3 := float64((sum>>32)&0xffff) / 65535
	p := svcParams{kind: kind, baseErrors: 0.001 + 0.003*f3, stateful: kind == "datastore" || kind == "queue"}
	switch {
	case kind == "datastore":
		p.baseRequests, p.baseLatency = 800+2200*f1, 3+9*f2
	case kind == "queue":
		p.baseRequests, p.baseLatency = 500+1500*f1, 5+15*f2
	case kind == "external":
		p.baseRequests, p.baseLatency = 200+1000*f1, 150+250*f2
	case tier == 1:
		p.baseRequests, p.baseLatency = 3000+6000*f1, 40+80*f2
	case tier == 2:
		p.baseRequests, p.baseLatency = 600+1900*f1, 40+80*f2
	default:
		p.baseRequests, p.baseLatency = 100+500*f1, 40+80*f2
	}
	p.nightZero = key == "legacy-batch"
	return p
}

// effect is one episode as it reaches one service: factor 1 for the service itself, 0.6 one hop
// away along a critical sync edge, 0.3 two hops away.
type effect struct {
	kind       string
	magnitude  float64
	factor     float64
	start, end int64 // Unix seconds, end exclusive
}

// modelService is everything valueAt needs to know about one service.
type modelService struct {
	svcParams
	id      int64
	key     string
	effects []effect // sorted by start
	maxLen  int64    // the longest effect, so the scan can start late
	deploys []int64  // Unix seconds, sorted
}

// splitmix64 maps a 64-bit input to a well-mixed 64-bit output.
func splitmix64(x uint64) uint64 {
	x += 0x9e3779b97f4a7c15
	x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9
	x = (x ^ (x >> 27)) * 0x94d049bb133111eb
	return x ^ (x >> 31)
}

// noiseAt is a number in [-1, 1] for one service, metric and minute.
func noiseAt(serviceID int64, metric int, minute int64) float64 {
	v := splitmix64(uint64(serviceID)<<40 ^ uint64(metric)<<32 ^ uint64(minute))
	return float64(v>>11)/float64(1<<52) - 1
}

// ---- calendar arithmetic without the time package (this runs tens of millions of times) ----

func daysFromCivil(y, m, d int64) int64 {
	if m <= 2 {
		y--
	}
	era := y / 400
	if y < 0 {
		era = (y - 399) / 400
	}
	yoe := y - era*400
	mp := (m + 9) % 12
	doy := (153*mp+2)/5 + d - 1
	doe := yoe*365 + yoe/4 - yoe/100 + doy
	return era*146097 + doe - 719468
}

func civilFromDays(z int64) (y, m, d int64) {
	z += 719468
	era := z / 146097
	if z < 0 {
		era = (z - 146096) / 146097
	}
	doe := z - era*146097
	yoe := (doe - doe/1460 + doe/36524 - doe/146096) / 365
	y = yoe + era*400
	doy := doe - (365*yoe + yoe/4 - yoe/100)
	mp := (5*doy + 2) / 153
	d = doy - (153*mp+2)/5 + 1
	m = mp + 3
	if m > 12 {
		m -= 12
	}
	if m <= 2 {
		y++
	}
	return
}

// weekdayOf is 0 for Sunday of the day number (days since 1970-01-01, a Thursday).
func weekdayOf(days int64) int64 { return ((days+4)%7 + 7) % 7 }

// lastSundayUTC is the Unix second of 01:00 UTC on the last Sunday of the month: the moment Norway
// changes its clocks.
func lastSundayUTC(year, month int64) int64 {
	days := daysFromCivil(year, month, 31)
	days -= weekdayOf(days)
	return days*86400 + 3600
}

// osloOffset is the UTC offset of Europe/Oslo in seconds at ts.
func osloOffset(ts int64) int64 {
	y, _, _ := civilFromDays(ts / 86400)
	if ts >= lastSundayUTC(y, 3) && ts < lastSundayUTC(y, 10) {
		return 7200
	}
	return 3600
}

func smoothstep(t float64) float64 { return t * t * (3 - 2*t) }

// dailyCurve is 1 from 10:00 to 21:00 local time, 0.35 at night, with smooth ramps.
func dailyCurve(minuteOfDay int64) float64 {
	h := float64(minuteOfDay) / 60
	switch {
	case h >= 10 && h <= 21:
		return 1
	case h >= 6 && h < 10:
		return 0.35 + 0.65*smoothstep((h-6)/4)
	case h > 21 && h < 24:
		return 1 - 0.65*smoothstep((h-21)/3)
	}
	return 0.35
}

// shape is daily curve x weekly factor x season at ts for a service of this kind.
func shape(p *svcParams, ts int64) float64 {
	local := ts + osloOffset(ts)
	day := local / 86400
	minute := (local % 86400) / 60
	if p.nightZero && (minute < 360 || minute >= 1320) {
		return 0
	}
	v := dailyCurve(minute)
	wd := weekdayOf(day)
	if p.kind != "external" {
		switch wd {
		case 6:
			v *= 0.8
		case 0:
			v *= 0.7
		}
	}
	y, m, d := civilFromDays(day)
	doy := day - daysFromCivil(y, 1, 1) + 1
	isoWd := wd
	if isoWd == 0 {
		isoWd = 7
	}
	week := (doy - isoWd + 10) / 7
	switch {
	case week == 47 || week == 48:
		v *= 2.2
	case m == 12 && d >= 20:
		v *= 1.4
	case m == 7:
		v *= 0.8
	}
	return v
}

// activeEffects adds up the episodes that are on at ts: the latency multiplier part, the error
// percent, the request multiplier and the saturation floor.
func (ms *modelService) activeEffects(ts int64) (lat, errPct, reqMul, sat float64) {
	reqMul = 1
	if len(ms.effects) == 0 {
		return
	}
	lo := sort.Search(len(ms.effects), func(i int) bool { return ms.effects[i].start > ts-ms.maxLen })
	for i := lo; i < len(ms.effects) && ms.effects[i].start <= ts; i++ {
		e := &ms.effects[i]
		if ts >= e.end {
			continue
		}
		switch e.kind {
		case "latency":
			lat += e.magnitude * e.factor
		case "errors":
			errPct += e.magnitude * e.factor
		case "outage":
			errPct += 100 * e.factor
			if e.factor == 1 {
				reqMul = 0.05
			}
		case "saturation":
			lat += e.magnitude / 2 * e.factor
			errPct += e.magnitude / 2 * e.factor
			if e.factor == 1 {
				sat = 97
			}
		}
	}
	return
}

func clamp(v, lo, hi float64) float64 { return math.Max(lo, math.Min(hi, v)) }

// valueAt is the model: the value of one metric of one service in one minute (Unix minutes).
func valueAt(ms *modelService, metric string, minute int64) float64 {
	ts := minute * 60
	mi := metricIndex(metric)
	if mi < 0 {
		return 0
	}
	n := noiseAt(ms.id, mi, minute)
	load := shape(&ms.svcParams, ts)
	lat, errPct, reqMul, sat := ms.activeEffects(ts)
	ld := math.Min(1.3, load)
	switch metric {
	case "requests":
		return math.Max(0, ms.baseRequests*load*(1+0.06*n)*reqMul)
	case "errors":
		req := math.Max(0, ms.baseRequests*load*(1+0.06*noiseAt(ms.id, 0, minute))*reqMul)
		ratio := ms.baseErrors*(1+0.3*n) + errPct/100
		return math.Min(req, req*ratio)
	case "latency_p50":
		return ms.baseLatency * (1 + 0.6*ld*ld) * (1 + lat) * (1 + 0.05*n)
	case "latency_p95":
		p50 := ms.baseLatency * (1 + 0.6*ld*ld) * (1 + lat) * (1 + 0.05*noiseAt(ms.id, 2, minute))
		return p50 * (2.2 + 0.3*n)
	case "cpu":
		// The busiest day of the year ends below 80 %, so the CPU rules (over 85) tell of a fault, not of the hour.
		return clamp(18+45*ld+3*n, 0, 100)
	case "memory":
		since := float64(72)
		if i := sort.Search(len(ms.deploys), func(i int) bool { return ms.deploys[i] > ts }); i > 0 {
			since = float64(ts-ms.deploys[i-1]) / 3600
		}
		return clamp(40+0.4*math.Min(since, 100)+n, 0, 100)
	case "saturation":
		base := 10 + 30*ld
		if ms.stateful {
			base = 25 + 40*ld
		}
		return math.Max(clamp(base+3*n, 0, 100), sat)
	}
	return 0
}

// hourStats is the mean and the largest of the minute values of one hour, using the minutes up to
// and including lastMinute (the running hour holds fewer than 60). ok is false when none are in range.
func hourStats(ms *modelService, metric string, hourStart, lastMinute int64) (mean, peak float64, ok bool) {
	first := hourStart / 60
	last := first + 59
	if last > lastMinute {
		last = lastMinute
	}
	if last < first {
		return 0, 0, false
	}
	sum := 0.0
	for m := first; m <= last; m++ {
		v := valueAt(ms, metric, m)
		sum += v
		if m == first || v > peak {
			peak = v
		}
	}
	return sum / float64(last-first+1), peak, true
}

// ---- loading the model from the database ----

// telemetryModel holds every service's model and the episodes behind it.
type telemetryModel struct {
	byID  map[int64]*modelService
	byKey map[string]*modelService
}

// loadModel reads services, critical sync edges, episodes and deploys, and works out which
// episodes reach which services.
func loadModel(db DB) (*telemetryModel, error) {
	m := &telemetryModel{byID: map[int64]*modelService{}, byKey: map[string]*modelService{}}
	rows, err := db.Query(`SELECT id,key,kind,tier FROM services ORDER BY id`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var id int64
		var key, kind string
		var tier int
		if err = rows.Scan(&id, &key, &kind, &tier); err != nil {
			rows.Close()
			return nil, err
		}
		ms := &modelService{id: id, key: key, svcParams: paramsFor(key, kind, tier)}
		m.byID[id], m.byKey[key] = ms, ms
	}
	rows.Close()
	dependents := map[int64][]int64{} // depends_on -> services that depend on it critically, synchronously
	rows, err = db.Query(`SELECT service_id,depends_on_id FROM service_dependencies WHERE critical=1 AND mode='sync'`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var a, b int64
		if err = rows.Scan(&a, &b); err != nil {
			rows.Close()
			return nil, err
		}
		dependents[b] = append(dependents[b], a)
	}
	rows.Close()
	rows, err = db.Query(`SELECT service_id,kind,magnitude,started_at,planned_end,ended_at FROM fault_episodes`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var sid int64
		var kind, started, planned string
		var mag float64
		var ended sql.NullString
		if err = rows.Scan(&sid, &kind, &mag, &started, &planned, &ended); err != nil {
			rows.Close()
			return nil, err
		}
		end := planned
		if ended.Valid {
			end = ended.String
		}
		e := effect{kind: kind, magnitude: mag, start: parseStamp(started).Unix(), end: parseStamp(end).Unix()}
		m.spread(e, sid, dependents)
	}
	rows.Close()
	rows, err = db.Query(`SELECT service_id,at FROM deploys WHERE status IN('succeeded','rolled_back') ORDER BY at`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var sid int64
		var at string
		if err = rows.Scan(&sid, &at); err != nil {
			rows.Close()
			return nil, err
		}
		if ms := m.byID[sid]; ms != nil {
			ms.deploys = append(ms.deploys, parseStamp(at).Unix())
		}
	}
	rows.Close()
	for _, ms := range m.byID {
		sort.SliceStable(ms.effects, func(i, j int) bool { return ms.effects[i].start < ms.effects[j].start })
		sort.Slice(ms.deploys, func(i, j int) bool { return ms.deploys[i] < ms.deploys[j] })
	}
	return m, nil
}

// spread gives an episode to its service (factor 1) and, along critical sync edges, to what depends
// on it: 0.6 one hop away, 0.3 two hops away (plan 3.3).
func (m *telemetryModel) spread(e effect, serviceID int64, dependents map[int64][]int64) {
	seen := map[int64]bool{serviceID: true}
	frontier := []int64{serviceID}
	for hop, factor := range []float64{1, 0.6, 0.3} {
		var next []int64
		for _, id := range frontier {
			if ms := m.byID[id]; ms != nil {
				x := e
				x.factor = factor
				ms.effects = append(ms.effects, x)
				if l := x.end - x.start; l > ms.maxLen {
					ms.maxLen = l
				}
			}
			if hop < 2 {
				for _, d := range dependents[id] {
					if !seen[d] {
						seen[d] = true
						next = append(next, d)
					}
				}
			}
		}
		frontier = next
	}
}

// minuteOf is the Unix minute of a moment.
func minuteOf(t time.Time) int64 { return t.Unix() / 60 }
