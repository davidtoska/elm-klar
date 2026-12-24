package main

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
)

// Log routes (plan 5.2, 6.1). Lines are only appended and ts never decreases as id grows (L1), so a
// time range is an id range and "newest first" is ORDER BY id DESC. Filters the indexes answer give an
// exact total; any other filter scans the newest logScanCap ids of the range and says so.

// logScanCap is how many of the newest ids a filter without an index looks at.
var logScanCap int64 = 250_000

// logFields is what a rule (the filter bar's chips) may talk about on the log table.
func logFields(src *logSource) map[string]ruleField {
	serviceIDs := map[string]int64{}
	var serviceKeys, hostNames []string
	for _, s := range src.services {
		serviceIDs[s.key] = s.id
		serviceKeys = append(serviceKeys, s.key)
	}
	for name := range src.hostName {
		hostNames = append(hostNames, name)
	}
	return map[string]ruleField{
		"service": {kind: kindChoice, column: "l.service_id", choices: serviceKeys, convert: func(v string) (any, bool) { id, ok := serviceIDs[v]; return id, ok }},
		"level": {kind: kindChoice, column: "l.level", choices: logLevelNames[1:], convert: func(v string) (any, bool) {
			for i, name := range logLevelNames {
				if i > 0 && name == v {
					return i, true
				}
			}
			return nil, false
		}},
		"host":     {kind: kindChoice, column: "l.host_id", choices: hostNames, convert: func(v string) (any, bool) { id, ok := src.hostName[v]; return id, ok }},
		"status":   {kind: kindNumber, column: "l.status"},
		"duration": {kind: kindNumber, column: "l.duration_ms"},
		"trace":    {kind: kindNumber, column: "l.trace_id"},
		"pattern":  patternField(),
	}
}

// logRequest is one reading of the parameters shared by the list, the histogram, the tail and the export.
type logRequest struct {
	src      *logSource
	conds    []string
	args     []any
	indexed  bool
	rollupOK bool
	since    int64
	until    int64
	// lo and hi are the ids of the range; capped says lo was moved up to the newest logScanCap ids.
	lo, hi int64
	capped bool
}

func (r *logRequest) where() (string, []any) {
	cond := "l.id BETWEEN ? AND ?"
	for _, c := range r.conds {
		cond += " AND " + c
	}
	return cond, append([]any{r.lo, r.hi}, r.args...)
}

func (r *logRequest) empty() bool { return r.hi == 0 || r.lo > r.hi }

// readLogFilter reads q and rule into conditions, and records problems in l.
func (c *Ctx) readLogFilter(l *filter, src *logSource) (conds []string, args []any, indexed, rollupOK bool) {
	indexed, rollupOK = true, true
	if raw := c.Param("q"); raw != "" {
		f, problem := compileLogQuery(raw, src)
		if problem != nil {
			l.bad("q", c.Say(problem.en, problem.nb))
		} else {
			conds, args, indexed, rollupOK = f.conds, f.args, f.indexed, f.rollupOK
		}
	}
	if c.Param("rule") != "" {
		indexed, rollupOK = false, false
		c.ruleFilter(l, logFields(src))
	}
	conds = append(conds, l.where...)
	args = append(args, l.args...)
	return
}

func (c *Ctx) millisParam(l *filter, name string, fallback int64) int64 {
	v := c.Param(name)
	if v == "" {
		return fallback
	}
	ms, err := strconv.ParseInt(v, 10, 64)
	if err != nil || ms < 0 {
		l.bad(name, c.Say("Use Unix milliseconds.", "Bruk Unix-millisekunder."))
		return fallback
	}
	return ms
}

// readLogRequest reads the range and the filters; a problem is a 422 with the parameter names.
func (c *Ctx) readLogRequest(l *filter) (*logRequest, error) {
	src, err := loadLogSource(c.DB)
	if err != nil {
		return nil, err
	}
	r := &logRequest{src: src}
	r.until = c.millisParam(l, "until", c.Now().UnixMilli())
	r.since = c.millisParam(l, "since", r.until-3600_000)
	if r.since >= r.until {
		l.bad("since", c.Say("The start must be before the end.", "Starten må være før slutten."))
	} else if r.until-r.since > 91*24*3600_000 {
		l.bad("since", c.Say("The range is at most 90 days.", "Perioden er høyst 90 dager."))
	}
	var hasRule bool
	r.conds, r.args, r.indexed, r.rollupOK = c.readLogFilter(l, src)
	hasRule = c.Param("rule") != ""
	if len(l.fields) > 0 {
		return nil, c.invalid(l.fields)
	}
	var lo, hi sql.NullInt64
	// The ends by walking one step in logs_ts: MIN(id) and MAX(id) would read every line of the range. Ids follow time.
	if err = c.DB.QueryRow(`SELECT id FROM logs WHERE ts>=? ORDER BY ts,id LIMIT 1`, r.since).Scan(&lo); err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	if err = c.DB.QueryRow(`SELECT id FROM logs WHERE ts<? ORDER BY ts DESC,id DESC LIMIT 1`, r.until).Scan(&hi); err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	if lo.Valid && hi.Valid {
		r.lo, r.hi = lo.Int64, hi.Int64
	}
	if !r.empty() && (!r.indexed || hasRule) && r.hi-r.lo+1 > logScanCap {
		r.lo, r.capped = r.hi-logScanCap+1, true
	}
	return r, nil
}

// total is the exact count, or ok=false when the scan was capped.
func (r *logRequest) total(db DB) (int64, bool, error) {
	if r.capped {
		return 0, false, nil
	}
	if r.empty() {
		return 0, true, nil
	}
	if len(r.conds) == 0 { // lines are written in a row and leave from the oldest end, so their ids have no hole
		return r.hi - r.lo + 1, true, nil
	}
	cond, args := r.where()
	var n int64
	err := db.QueryRow(`SELECT COUNT(*) FROM logs l WHERE `+cond, args...).Scan(&n)
	return n, true, err
}

type logRef struct {
	Key  string `json:"key"`
	Name string `json:"name"`
}

type logHost struct {
	Name   string `json:"name"`
	Region string `json:"region"`
	Zone   string `json:"zone"`
}

type logHTTP struct {
	Status     int `json:"status"`
	DurationMs int `json:"durationMs"`
}

type logTrace struct {
	ID int64 `json:"id"`
}

type logDeploy struct {
	ID         int64  `json:"id"`
	VersionTag string `json:"versionTag"`
	At         string `json:"at"`
}

// LogLine is one line as the list and the detail show it; service, host, http and trace are objects.
type LogLine struct {
	ID          int64      `json:"id"`
	Ts          int64      `json:"ts"`
	At          string     `json:"at"`
	Level       string     `json:"level"`
	Message     string     `json:"message"`
	Service     logRef     `json:"service"`
	Host        logHost    `json:"host"`
	HTTP        *logHTTP   `json:"http"`
	Trace       *logTrace  `json:"trace"`
	Fingerprint *int64     `json:"fingerprint"`
	Deploy      *logDeploy `json:"deploy,omitempty"`
}

const logColumns = `l.id,l.ts,l.level,l.message,l.trace_id,l.status,l.duration_ms,l.fingerprint,s.key,s.name,h.name,h.region,h.zone`
const logFrom = `logs l JOIN services s ON s.id=l.service_id JOIN hosts h ON h.id=l.host_id`

func scanLogLine(rows interface{ Scan(...any) error }) (LogLine, error) {
	var ln LogLine
	var level int
	var trace, status, duration, finger sql.NullInt64
	err := rows.Scan(&ln.ID, &ln.Ts, &level, &ln.Message, &trace, &status, &duration, &finger, &ln.Service.Key, &ln.Service.Name, &ln.Host.Name, &ln.Host.Region, &ln.Host.Zone)
	if err != nil {
		return ln, err
	}
	ln.Level = logLevelNames[level]
	ln.At = time.UnixMilli(ln.Ts).UTC().Format("2006-01-02T15:04:05.000Z")
	if trace.Valid {
		ln.Trace = &logTrace{ID: trace.Int64}
	}
	if status.Valid {
		ln.HTTP = &logHTTP{Status: int(status.Int64), DurationMs: int(duration.Int64)}
	}
	if finger.Valid {
		ln.Fingerprint = &finger.Int64
	}
	return ln, nil
}

func queryLogLines(db DB, query string, args ...any) ([]LogLine, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	lines := []LogLine{}
	for rows.Next() {
		ln, err := scanLogLine(rows)
		if err != nil {
			return nil, err
		}
		lines = append(lines, ln)
	}
	return lines, rows.Err()
}

// GET /logs: one block of the explorer's scrolling list (COMMON 1.12: offset and limit).
func (s *Server) listLogs(c *Ctx) (any, error) {
	l := &filter{}
	offset, limit := 0, 100
	intParam := func(name string, min, max int, into *int) {
		if v := c.Param(name); v != "" {
			n, err := strconv.Atoi(v)
			if err != nil || n < min || n > max {
				l.bad(name, c.Say("Use a whole number from "+strconv.Itoa(min)+" to "+strconv.Itoa(max)+".", "Bruk et helt tall fra "+strconv.Itoa(min)+" til "+strconv.Itoa(max)+"."))
				return
			}
			*into = n
		}
	}
	intParam("offset", 0, 100_000_000, &offset)
	intParam("limit", 1, 200, &limit)
	dir := "DESC"
	if v := c.Param("sort"); v != "" && v != "time" {
		l.bad("sort", c.Say("Unknown sort key: "+v, "Ukjent sorteringsnøkkel: "+v))
	}
	switch strings.ToLower(c.Param("dir")) {
	case "", "desc":
	case "asc":
		dir = "ASC"
	default:
		l.bad("dir", c.Say("Use asc or desc.", "Bruk asc eller desc."))
	}
	r, err := c.readLogRequest(l)
	if err != nil {
		return nil, err
	}
	items := []LogLine{}
	var total any
	if n, exact, err := r.total(c.DB); err != nil {
		return nil, err
	} else if exact {
		total = n
	}
	if total == r.hi-r.lo+1 { // every line of the range: the ids run without a hole, so the offset is a sum
		if dir == "DESC" {
			r.hi -= int64(offset)
		} else {
			r.lo += int64(offset)
		}
		offset = 0
	}
	if !r.empty() {
		cond, args := r.where()
		items, err = queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE l.id IN (SELECT l.id FROM logs l WHERE `+cond+` ORDER BY l.id `+dir+` LIMIT ? OFFSET ?) ORDER BY l.id `+dir, append(args, limit, offset)...)
		if err != nil {
			return nil, err
		}
	}
	return map[string]any{"items": items, "total": total, "offset": offset, "limit": limit, "capped": r.capped, "scanned": logScanCap, "since": r.since, "until": r.until}, nil
}

type histogramBucket struct {
	At     int64 `json:"at"`
	Total  int64 `json:"total"`
	Errors int64 `json:"errors"`
}

// histogramStep picks the bucket width: the narrowest of a fixed ladder that gives at most 120 buckets.
func histogramStep(widthMs int64) int64 {
	for _, step := range []int64{60, 300, 900, 3600, 4 * 3600, 86400} {
		if widthMs/(step*1000) <= 120 {
			return step
		}
	}
	return 86400
}

// GET /logs/histogram: counts per bucket for the same parameters as the list. With only service and
// level filters and edges on five-minute marks it reads log_rollup; otherwise it scans (and says so).
func (s *Server) logHistogram(c *Ctx) (any, error) {
	l := &filter{}
	r, err := c.readLogRequest(l)
	if err != nil {
		return nil, err
	}
	since, until := r.since, r.until
	step := histogramStep(until - since)
	source := "scan"
	counts := map[int64]*histogramBucket{}
	add := func(rows *sql.Rows) error {
		defer rows.Close()
		for rows.Next() {
			var b histogramBucket
			if err := rows.Scan(&b.At, &b.Total, &b.Errors); err != nil {
				return err
			}
			b.At *= step * 1000
			if had := counts[b.At]; had != nil {
				b.Total, b.Errors = b.Total+had.Total, b.Errors+had.Errors
			}
			counts[b.At] = &b
		}
		return rows.Err()
	}
	edges := since%300_000 == 0 && until%300_000 == 0
	if r.rollupOK && edges && c.Param("rule") == "" && step < 300 {
		step = 300 // the rollup's own bucket is the narrowest it can draw
	}
	if r.rollupOK && edges && c.Param("rule") == "" {
		source = "rollup"
		where := "l.bucket >= ? AND l.bucket < ?"
		args := []any{since / 1000, until / 1000}
		for _, cond := range r.conds {
			where += " AND " + cond
		}
		rows, err := c.DB.Query(`SELECT l.bucket/?, SUM(l.n), SUM(CASE WHEN l.level>=4 THEN l.n ELSE 0 END) FROM log_rollup l WHERE `+where+` GROUP BY l.bucket`, append(append([]any{step}, args...), r.args...)...) // by bucket: the key's order needs no sort
		if err != nil {
			return nil, err
		}
		if err = add(rows); err != nil {
			return nil, err
		}
	} else if !r.empty() {
		if r.capped {
			if err = c.DB.QueryRow(`SELECT ts FROM logs WHERE id=?`, r.lo).Scan(&since); err != nil {
				return nil, err
			}
		}
		cond, args := r.where()
		rows, err := c.DB.Query(`SELECT l.ts/?, COUNT(*), COALESCE(SUM(l.level>=4),0) FROM logs l WHERE `+cond+` GROUP BY 1`, append([]any{step * 1000}, args...)...)
		if err != nil {
			return nil, err
		}
		if err = add(rows); err != nil {
			return nil, err
		}
	}
	buckets := []histogramBucket{}
	var total int64
	for at := since / (step * 1000) * step * 1000; at < until; at += step * 1000 {
		b := histogramBucket{At: at}
		if got, ok := counts[at]; ok {
			b = *got
		}
		total += b.Total
		buckets = append(buckets, b)
	}
	return map[string]any{"buckets": buckets, "stepSeconds": step, "total": total, "capped": r.capped, "source": source, "since": since, "until": until}, nil
}

func (c *Ctx) logID() (int64, error) {
	id, err := strconv.ParseInt(c.R.PathValue("id"), 10, 64)
	if err != nil || id < 1 {
		return 0, c.NotFound()
	}
	return id, nil
}

// GET /logs/{id}: the event, with the deploy in force on its service at that moment.
func (s *Server) getLog(c *Ctx) (any, error) {
	id, err := c.logID()
	if err != nil {
		return nil, err
	}
	lines, err := queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE l.id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(lines) == 0 {
		return nil, c.NotFound()
	}
	ln := lines[0]
	var d logDeploy
	err = c.DB.QueryRow(`SELECT d.id,d.version_tag,d.at FROM deploys d JOIN services s ON s.id=d.service_id WHERE s.key=? AND d.at<=? ORDER BY d.at DESC,d.id DESC LIMIT 1`,
		ln.Service.Key, stamp(time.UnixMilli(ln.Ts))).Scan(&d.ID, &d.VersionTag, &d.At)
	if err == nil {
		ln.Deploy = &d
	} else if err != sql.ErrNoRows {
		return nil, err
	}
	return ln, nil
}

// GET /logs/{id}/context: 20 lines before and 20 after on the same host, the line itself in the middle.
func (s *Server) logContext(c *Ctx) (any, error) {
	id, err := c.logID()
	if err != nil {
		return nil, err
	}
	var host int64
	if err = c.DB.QueryRow(`SELECT host_id FROM logs WHERE id=?`, id).Scan(&host); err == sql.ErrNoRows {
		return nil, c.NotFound()
	} else if err != nil {
		return nil, err
	}
	before, err := queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE l.host_id=? AND l.id<=? ORDER BY l.id DESC LIMIT 21`, host, id)
	if err != nil {
		return nil, err
	}
	after, err := queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE l.host_id=? AND l.id>? ORDER BY l.id ASC LIMIT 20`, host, id)
	if err != nil {
		return nil, err
	}
	items := make([]LogLine, 0, len(before)+len(after))
	for i := len(before) - 1; i >= 0; i-- {
		items = append(items, before[i])
	}
	items = append(items, after...)
	return map[string]any{"items": items, "anchor": id, "host": before[0].Host.Name}, nil
}

// GET /traces/{id}: the lines of one trace, oldest first.
func (s *Server) traceLines(c *Ctx) (any, error) {
	id, err := c.logID()
	if err != nil {
		return nil, err
	}
	items, err := queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE l.trace_id=? ORDER BY l.id ASC LIMIT 500`, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "trace": id}, nil // an unknown trace has no lines: an empty list, not a 404
}

// GET /logs/tail?after=&q=&rule=: at most 200 lines newer than `after`, oldest first. Without `after`
// it starts 50 lines before the newest. `last` is what the next call passes.
func (s *Server) tailLogs(c *Ctx) (any, error) {
	l := &filter{}
	after := c.millisParam(l, "after", -1)
	src, err := loadLogSource(c.DB)
	if err != nil {
		return nil, err
	}
	conds, args, _, _ := c.readLogFilter(l, src)
	if len(l.fields) > 0 {
		return nil, c.invalid(l.fields)
	}
	var newest sql.NullInt64
	if err = c.DB.QueryRow(`SELECT MAX(id) FROM logs`).Scan(&newest); err != nil {
		return nil, err
	}
	if after < 0 {
		after = newest.Int64 - 50
	}
	if floor := newest.Int64 - logScanCap; after < floor {
		after = floor
	}
	where := "l.id>?"
	for _, cond := range conds {
		where += " AND " + cond
	}
	items, err := queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE `+where+` ORDER BY l.id ASC LIMIT 200`, append([]any{after}, args...)...)
	if err != nil {
		return nil, err
	}
	last := after
	if len(items) == 200 {
		last = items[len(items)-1].ID
	} else if newest.Valid && newest.Int64 > last {
		last = newest.Int64
	}
	return map[string]any{"items": items, "last": last}, nil
}

// GET /logs/export.csv: the lines the list parameters match (at most maxExportRows, newest first).
func (s *Server) exportLogs(c *Ctx) (any, error) {
	l := &filter{}
	r, err := c.readLogRequest(l)
	if err != nil {
		return nil, err
	}
	var lines []LogLine
	if !r.empty() {
		cond, args := r.where()
		lines, err = queryLogLines(c.DB, `SELECT `+logColumns+` FROM `+logFrom+` WHERE `+cond+` ORDER BY l.id DESC LIMIT ?`, append(args, maxExportRows+1)...)
		if err != nil {
			return nil, err
		}
	}
	if err = c.Audit("export.csv", "log", "", "Exported log lines", map[string]any{"rows": min(len(lines), maxExportRows)}); err != nil {
		return nil, err
	}
	w := c.csvWriter("pulse-logs-"+c.Now().UTC().Format("2006-01-02")+".csv",
		[]string{c.Say("Time", "Tid"), c.Say("Level", "Nivå"), c.Say("Service", "Tjeneste"), c.Say("Host", "Vert"), c.Say("Message", "Melding"), "Status", c.Say("Duration (ms)", "Varighet (ms)"), c.Say("Trace", "Sporing")})
	for i, ln := range lines {
		if i == maxExportRows {
			_ = w.Write([]string{c.Say("Cut at "+strconv.Itoa(maxExportRows)+" rows.", "Kuttet ved "+strconv.Itoa(maxExportRows)+" rader.")})
			break
		}
		status, duration, trace := "", "", ""
		if ln.HTTP != nil {
			status, duration = strconv.Itoa(ln.HTTP.Status), strconv.Itoa(ln.HTTP.DurationMs)
		}
		if ln.Trace != nil {
			trace = strconv.FormatInt(ln.Trace.ID, 10)
		}
		_ = w.Write([]string{ln.At, ln.Level, ln.Service.Key, csvCell(ln.Host.Name), csvCell(ln.Message), status, duration, trace})
	}
	return w.file(), nil
}
