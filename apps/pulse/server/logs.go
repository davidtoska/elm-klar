package main

import (
	"database/sql"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// The log explorer. log_lines holds a million rows; ids grow with the time, so "newest first" is
// id order and every page is read through an index. Pages are read in two steps: the ids of the
// page from an index (cheap, even at a deep offset), then the rows of those ids.

type LogRow struct {
	ID         int64  `json:"id"`
	Time       string `json:"time"`
	Service    string `json:"service"`
	Level      string `json:"level"`
	Host       string `json:"host"`
	Message    string `json:"message"`
	TraceID    string `json:"traceId"`
	Status     int    `json:"status"`
	DurationMs int    `json:"durationMs"`
}

type serviceKeys struct {
	idByKey map[string]int64
	keyByID map[int64]string
}

func (s *Server) serviceKeys(db DB) (serviceKeys, error) {
	k := serviceKeys{map[string]int64{}, map[int64]string{}}
	rows, err := db.Query(`SELECT id,key FROM services`)
	if err != nil {
		return k, err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var key string
		if err = rows.Scan(&id, &key); err != nil {
			return k, err
		}
		k.idByKey[key], k.keyByID[id] = id, key
	}
	return k, rows.Err()
}

func logFields(k serviceKeys) map[string]ruleField {
	keys := make([]string, 0, len(k.idByKey))
	for key := range k.idByKey {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return map[string]ruleField{
		"service": {kind: kindChoice, column: "service", choices: keys, convert: func(v string) (any, bool) {
			id, ok := k.idByKey[strings.TrimSpace(v)]
			return id, ok
		}},
		"level":    {kind: kindChoice, column: "level", choices: logLevels},
		"host":     {kind: kindText, column: "host"},
		"message":  {kind: kindText, column: "message"},
		"trace_id": {kind: kindText, column: "trace_id"},
		"status":   {kind: kindNumber, column: "status"},
		"duration": {kind: kindNumber, column: "duration_ms"},
		"time":     {kind: kindDate, column: "ts"},
	}
}

func parseTimeParam(v string) (int64, bool) {
	if v == "" {
		return 0, false
	}
	if n, err := strconv.ParseInt(v, 10, 64); err == nil {
		return n, true
	}
	if t, err := time.Parse(time.RFC3339, v); err == nil {
		return t.Unix(), true
	}
	return 0, false
}

// logFilter turns the query string (q, service, level, from, to, rule) into a WHERE clause.
func (c *Ctx) logFilter(k serviceKeys) (*where, error) {
	w := &where{}
	if q := c.q("q"); q != "" {
		if len(q) == 16 && strings.Trim(q, "0123456789abcdef") == "" {
			w.add("trace_id=?", q)
		} else {
			w.add(`message LIKE ? ESCAPE '\'`, likePattern(q))
		}
	}
	if keys := c.csv("service"); len(keys) > 0 {
		ids := make([]string, 0, len(keys))
		args := []any{}
		for _, key := range keys {
			id, ok := k.idByKey[key]
			if !ok {
				return nil, fieldError("service", "Unknown service \""+key+"\".")
			}
			ids = append(ids, "?")
			args = append(args, id)
		}
		w.add("service IN ("+strings.Join(ids, ",")+")", args...)
	}
	if levels := c.csv("level"); len(levels) > 0 {
		for _, l := range levels {
			if !contains(logLevels, l) {
				return nil, fieldError("level", "Unknown level \""+l+"\".")
			}
		}
		w.in("level", levels)
	}
	if v := c.q("from"); v != "" {
		t, ok := parseTimeParam(v)
		if !ok {
			return nil, fieldError("from", "Use RFC 3339 or unix seconds.")
		}
		w.add("ts>=?", t)
	}
	if v := c.q("to"); v != "" {
		t, ok := parseTimeParam(v)
		if !ok {
			return nil, fieldError("to", "Use RFC 3339 or unix seconds.")
		}
		w.add("ts<?", t)
	}
	if raw := c.q("rule"); raw != "" {
		node, err := parseRule(raw)
		if err != nil {
			return nil, fieldError("rule", err.Error())
		}
		fields := logFields(k)
		if msg := node.validate(fields, true); msg != "" {
			return nil, fieldError("rule", msg)
		}
		cond, args := node.toSQL(fields, time.Now())
		if cond != "1" {
			w.add(cond, args...)
		}
	}
	return w, nil
}

// logSorts are the columns the list may be sorted by: only those with an index (ts, and the
// (service,ts) and (level,ts) indexes). Sorting a million rows by host, status or duration has no
// index to read and took about 5 s, so those sorts are refused with a field error.
var logSorts = map[string]string{"time": "ts", "ts": "ts", "level": "level", "service": "service"}

// orderBy builds the ORDER BY of the list. Time and the two indexed columns use the same
// direction for the tie-break, so the index can serve them.
func logOrder(sortKey, dir, prefix string) (string, bool) {
	col, ok := logSorts[sortKey]
	if !ok {
		col = "ts"
	}
	d := "DESC"
	if sortKey == "" || sortKey == "time" || sortKey == "ts" {
		if strings.EqualFold(dir, "asc") {
			d = "ASC"
		}
	} else if !strings.EqualFold(dir, "desc") {
		d = "ASC"
	}
	if col == "ts" {
		return prefix + "ts " + d + "," + prefix + "id " + d, true
	}
	return prefix + col + " " + d + "," + prefix + "ts " + d + "," + prefix + "id " + d, false
}

// A small cache of counts: the log is append-only history, and counting a million rows for every
// page of a scroll is wasteful.
var countCache = struct {
	sync.Mutex
	m map[string]countEntry
}{m: map[string]countEntry{}}

type countEntry struct {
	n  int
	at time.Time
}

func cachedCount(db DB, w *where) (int, error) {
	key := fmt.Sprintf("%p", db) + w.sql() + "|" + strings.Repeat("?", len(w.args))
	for _, a := range w.args {
		key += "|" + strings.TrimSpace(strings.ReplaceAll(strings.TrimSpace(fmt.Sprint(a)), "|", "/"))
	}
	countCache.Lock()
	e, ok := countCache.m[key]
	countCache.Unlock()
	if ok && time.Since(e.at) < 30*time.Second {
		return e.n, nil
	}
	var n int
	if err := db.QueryRow(`SELECT count(*) FROM log_lines`+w.sql(), w.args...).Scan(&n); err != nil {
		return 0, err
	}
	countCache.Lock()
	if len(countCache.m) > 200 {
		countCache.m = map[string]countEntry{}
	}
	countCache.m[key] = countEntry{n, time.Now()}
	countCache.Unlock()
	return n, nil
}

type logList struct {
	Rows       []LogRow `json:"rows"`
	Total      int      `json:"total"`
	Offset     int      `json:"offset"`
	Limit      int      `json:"limit"`
	NextCursor string   `json:"nextCursor,omitempty"`
}

func (s *Server) listLogs(c *Ctx) (any, error) {
	k, err := s.serviceKeys(c.db)
	if err != nil {
		return nil, err
	}
	w, err := c.logFilter(k)
	if err != nil {
		return nil, err
	}
	limit, offset := 100, 0
	if n, e := strconv.Atoi(c.q("limit")); e == nil && n > 0 {
		limit = min(n, 200)
	}
	if n, e := strconv.Atoi(c.q("offset")); e == nil && n > 0 {
		offset = n
	}
	if p := c.q("page"); p != "" && c.q("offset") == "" {
		if n, e := strconv.Atoi(p); e == nil && n > 1 {
			offset = (n - 1) * limit
		}
	}
	sortKey, dir := c.q("sort"), c.q("dir")
	if _, ok := logSorts[sortKey]; sortKey != "" && !ok {
		return nil, fieldError("sort", "Sort by time, service or level.")
	}
	order, byTime := logOrder(sortKey, dir, "")
	total, err := countFor(c, w)
	if err != nil {
		return nil, err
	}
	// keyset paging: valid for the time order only
	if cur := c.q("cursor"); cur != "" {
		id, e := strconv.ParseInt(cur, 10, 64)
		if e != nil || id < 0 || !byTime {
			return nil, fieldError("cursor", "A cursor is a log id and works with the time order only.")
		}
		if strings.HasSuffix(order, "DESC") {
			w.add("id<?", id)
		} else {
			w.add("id>?", id)
		}
		offset = 0
	}
	pageArgs := append(append([]any{}, w.args...), limit, offset)
	idRows, err := c.db.Query(`SELECT id FROM log_lines`+w.sql()+` ORDER BY `+order+` LIMIT ? OFFSET ?`, pageArgs...)
	if err != nil {
		return nil, err
	}
	var ids []any
	for idRows.Next() {
		var id int64
		if err = idRows.Scan(&id); err != nil {
			idRows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	idRows.Close()
	out := logList{Rows: []LogRow{}, Total: total, Offset: offset, Limit: limit}
	if len(ids) == 0 {
		return out, nil
	}
	lOrder, _ := logOrder(sortKey, dir, "l.")
	rows, err := c.db.Query(`SELECT l.id,l.ts,l.service,l.level,l.host,l.message,l.trace_id,l.status,l.duration_ms FROM log_lines l WHERE l.id IN (`+placeholders(len(ids))+`) ORDER BY `+lOrder, ids...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		r, e := scanLog(rows, k)
		if e != nil {
			return nil, e
		}
		out.Rows = append(out.Rows, r)
	}
	if byTime && len(out.Rows) == limit {
		out.NextCursor = strconv.FormatInt(out.Rows[len(out.Rows)-1].ID, 10)
	}
	return out, rows.Err()
}

// countFor counts the rows; for the unfiltered list it reads the table size from the id range.
func countFor(c *Ctx, w *where) (int, error) {
	return cachedCount(c.db, w)
}

func scanLog(rows *sql.Rows, k serviceKeys) (LogRow, error) {
	var r LogRow
	var ts, svc int64
	if err := rows.Scan(&r.ID, &ts, &svc, &r.Level, &r.Host, &r.Message, &r.TraceID, &r.Status, &r.DurationMs); err != nil {
		return r, err
	}
	r.Time = time.Unix(ts, 0).UTC().Format(time.RFC3339)
	r.Service = k.keyByID[svc]
	return r, nil
}

type logDetail struct {
	Line    LogRow   `json:"line"`
	Before  []LogRow `json:"before"`
	After   []LogRow `json:"after"`
	Related int      `json:"sameTrace"`
}

func (s *Server) getLog(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	k, err := s.serviceKeys(c.db)
	if err != nil {
		return nil, err
	}
	fetch := func(q string, args ...any) ([]LogRow, error) {
		rows, err := c.db.Query(`SELECT id,ts,service,level,host,message,trace_id,status,duration_ms FROM log_lines `+q, args...)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		out := []LogRow{}
		for rows.Next() {
			r, e := scanLog(rows, k)
			if e != nil {
				return nil, e
			}
			out = append(out, r)
		}
		return out, rows.Err()
	}
	lines, err := fetch(`WHERE id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(lines) == 0 {
		return nil, errNotFound
	}
	d := logDetail{Line: lines[0]}
	svc := k.idByKey[d.Line.Service]
	ts, _ := time.Parse(time.RFC3339, d.Line.Time)
	if d.Before, err = fetch(`WHERE service=? AND ts<=? AND id<? ORDER BY ts DESC,id DESC LIMIT 5`, svc, ts.Unix(), id); err != nil {
		return nil, err
	}
	for i, j := 0, len(d.Before)-1; i < j; i, j = i+1, j-1 {
		d.Before[i], d.Before[j] = d.Before[j], d.Before[i]
	}
	if d.After, err = fetch(`WHERE service=? AND ts>=? AND id>? ORDER BY ts,id LIMIT 5`, svc, ts.Unix(), id); err != nil {
		return nil, err
	}
	if d.Line.TraceID != "" {
		_ = c.db.QueryRow(`SELECT count(*) FROM log_lines WHERE trace_id=?`, d.Line.TraceID).Scan(&d.Related)
	}
	return d, nil
}

type histogramBucket struct {
	Time   string         `json:"time"`
	Total  int            `json:"total"`
	Levels map[string]int `json:"levels"`
}

func (s *Server) logHistogram(c *Ctx) (any, error) {
	k, err := s.serviceKeys(c.db)
	if err != nil {
		return nil, err
	}
	w, err := c.logFilter(k)
	if err != nil {
		return nil, err
	}
	var minTS, maxTS int64
	if err = c.db.QueryRow(`SELECT COALESCE(MIN(ts),0),COALESCE(MAX(ts),0) FROM log_lines`).Scan(&minTS, &maxTS); err != nil {
		return nil, err
	}
	from, to := maxTS-24*3600, maxTS+1
	if v, ok := parseTimeParam(c.q("from")); ok {
		from = v
	}
	if v, ok := parseTimeParam(c.q("to")); ok {
		to = v
	}
	if to <= from {
		return nil, fieldError("to", "to must be after from.")
	}
	buckets := 48
	if n, e := strconv.Atoi(c.q("buckets")); e == nil && n > 0 {
		buckets = min(n, 240)
	}
	step := (to - from + int64(buckets) - 1) / int64(buckets)
	// the window replaces any from/to condition of the filter
	w2 := &where{parts: append([]string{"ts>=?", "ts<?"}, w.parts...), args: append([]any{from, to}, w.args...)}
	rows, err := c.db.Query(`SELECT (ts-?)/? AS b, level, count(*) FROM log_lines`+w2.sql()+` GROUP BY b, level`, append([]any{from, step}, w2.args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]histogramBucket, buckets)
	for i := range out {
		out[i] = histogramBucket{Time: time.Unix(from+int64(i)*step, 0).UTC().Format(time.RFC3339), Levels: map[string]int{}}
	}
	for rows.Next() {
		var b int64
		var level string
		var n int
		if err = rows.Scan(&b, &level, &n); err != nil {
			return nil, err
		}
		if b >= 0 && int(b) < buckets {
			out[b].Levels[level] += n
			out[b].Total += n
		}
	}
	return map[string]any{"from": from, "to": to, "step": step, "buckets": out}, rows.Err()
}

func (s *Server) logFacets(c *Ctx) (any, error) {
	k, err := s.serviceKeys(c.db)
	if err != nil {
		return nil, err
	}
	w, err := c.logFilter(k)
	if err != nil {
		return nil, err
	}
	if c.q("from") == "" {
		var maxTS int64
		if err = c.db.QueryRow(`SELECT COALESCE(MAX(ts),0) FROM log_lines`).Scan(&maxTS); err != nil {
			return nil, err
		}
		w.add("ts>=?", maxTS-24*3600)
	}
	count := func(column string) ([]map[string]any, error) {
		rows, err := c.db.Query(`SELECT `+column+`, count(*) FROM log_lines`+w.sql()+` GROUP BY 1 ORDER BY 2 DESC`, w.args...)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		out := []map[string]any{}
		for rows.Next() {
			var v any
			var n int
			if err = rows.Scan(&v, &n); err != nil {
				return nil, err
			}
			if id, ok := v.(int64); ok && column == "service" {
				v = k.keyByID[id]
			}
			out = append(out, map[string]any{"value": v, "count": n})
		}
		return out, rows.Err()
	}
	levels, err := count("level")
	if err != nil {
		return nil, err
	}
	services, err := count("service")
	if err != nil {
		return nil, err
	}
	return map[string]any{"levels": levels, "services": services}, nil
}
