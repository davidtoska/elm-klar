package main

import (
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

// logRange is the whole small seed: the hour before testNow, edges on five-minute marks.
func logRange() string {
	until := testNow.UnixMilli()
	return "since=" + strconv.FormatInt(until-3600_000, 10) + "&until=" + strconv.FormatInt(until, 10)
}

type logAnswer struct {
	Items []struct {
		ID      int64  `json:"id"`
		Ts      int64  `json:"ts"`
		Level   string `json:"level"`
		Message string `json:"message"`
		Service struct {
			Key string `json:"key"`
		} `json:"service"`
		Host struct {
			Name string `json:"name"`
		} `json:"host"`
		HTTP  *struct{ Status int } `json:"http"`
		Trace *struct{ ID int64 }   `json:"trace"`
	} `json:"items"`
	Total  *int64 `json:"total"`
	Offset int    `json:"offset"`
	Limit  int    `json:"limit"`
	Capped bool   `json:"capped"`
}

func (x *testServer) logs(query string) (logAnswer, *httptest.ResponseRecorder) {
	x.t.Helper()
	w := x.get("engineer", "/api/logs?"+query)
	var a logAnswer
	if w.Code == 200 {
		decodeBody(x.t, w, &a)
	}
	return a, w
}

func (x *testServer) scalar(query string, args ...any) int64 {
	x.t.Helper()
	var n int64
	if err := x.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		x.t.Fatal(err)
	}
	return n
}

func TestLogIdsFollowTime(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	check := func(when string) {
		if n := x.scalar(`SELECT COUNT(*) FROM logs a JOIN logs b ON b.id=a.id+1 WHERE b.ts<a.ts`); n != 0 {
			t.Fatalf("%s: %d lines are older than the line before them", when, n)
		}
	}
	if n := x.scalar(`SELECT COUNT(*) FROM logs`); n != 600 {
		t.Fatalf("small seed has %d lines, want 600", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM logs l JOIN hosts h ON h.id=l.host_id WHERE h.name='payments-1'`); n < 300 {
		t.Fatalf("payments-1 has %d lines, want at least 300", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM logs WHERE ts>=?`, testNow.UnixMilli()); n != 0 {
		t.Fatalf("%d lines are in the future", n)
	}
	check("seed")
	if err := catchUp(x.store, testNow.Add(20*time.Minute)); err != nil {
		t.Fatal(err)
	}
	check("after catch-up")
	if n := x.scalar(`SELECT COUNT(*) FROM logs`); n != 600+200 {
		t.Fatalf("after 20 minutes %d lines, want 800 (the rate of the small seed, 10 a minute)", n)
	}
}

func TestRollupMatchesCount(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	check := func(when string) {
		if a, b := x.scalar(`SELECT COALESCE(SUM(n),0) FROM log_rollup`), x.scalar(`SELECT COUNT(*) FROM logs`); a != b {
			t.Fatalf("%s: rollup sums to %d, lines are %d", when, a, b)
		}
		diff := x.scalar(`SELECT COUNT(*) FROM (
			SELECT ts/1000/300*300 b, service_id s, level l, COUNT(*) n FROM logs GROUP BY 1,2,3
			EXCEPT SELECT bucket, service_id, level, n FROM log_rollup)`)
		if diff != 0 {
			t.Fatalf("%s: %d rollup rows differ from the lines", when, diff)
		}
	}
	check("seed")
	if err := catchUp(x.store, testNow.Add(40*time.Minute)); err != nil {
		t.Fatal(err)
	}
	check("after catch-up")
}

func TestLogCatchUpKeepsL2(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// a gap over seven days empties the table and writes seven days anew, at the small rate
	later := testNow.Add(9 * 24 * time.Hour)
	if err := catchUp(x.store, later); err != nil {
		t.Fatal(err)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM logs`); n != 7*1440*10 {
		t.Fatalf("%d lines after a long gap, want %d", n, 7*1440*10)
	}
	if a, b := x.scalar(`SELECT SUM(n) FROM log_rollup`), x.scalar(`SELECT COUNT(*) FROM logs`); a != b {
		t.Fatalf("rollup %d, lines %d", a, b)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM logs a JOIN logs b ON b.id=a.id+1 WHERE b.ts<a.ts`); n != 0 {
		t.Fatalf("%d lines out of order", n)
	}
	// retention: a step an hour later drops the oldest hour on a bucket edge and keeps L2
	if err := catchUp(x.store, later.Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	if a, b := x.scalar(`SELECT SUM(n) FROM log_rollup`), x.scalar(`SELECT COUNT(*) FROM logs`); a != b {
		t.Fatalf("after retention: rollup %d, lines %d", a, b)
	}
	if oldest := x.scalar(`SELECT MIN(ts) FROM logs`); oldest < later.Add(time.Hour).Add(-7*24*time.Hour).UnixMilli() {
		t.Fatalf("a line older than seven days is kept")
	}
}

func TestLogQueryParser(t *testing.T) {
	cases := []struct{ in, want string }{
		{"", ""},
		{"timeout", "|timeout"},
		{"  timeout  ", "|timeout"},
		{"timeout retry", "|timeout;|retry"},
		{"level:error", "level:error"},
		{"-level:error", "-level:error"},
		{"-timeout", "-|timeout"},
		{"service:payments level:error timeout", "service:payments;level:error;|timeout"},
		{`"connection refused"`, "|connection refused"},
		{`-"connection refused"`, "-|connection refused"},
		{`host:payments-1 "out of memory"`, "host:payments-1;|out of memory"},
		{`"a:b"`, "|a:b"},
		{`message:"two words"`, "message:two words"},
		{"status:5xx", "status:5xx"},
		{"service:a,b", "service:a,b"},
		{"-", "|-"},
		{"- x", "|-;|x"},
		{`"open phrase`, "|open phrase"},
		{"trace:42 -status:200", "trace:42;-status:200"},
		{"a  b   c", "|a;|b;|c"},
	}
	for _, c := range cases {
		var parts []string
		for _, t := range splitLogQuery(c.in) {
			p := t.key + ":" + t.value
			if t.key == "" {
				p = "|" + t.value
			}
			if t.negate {
				p = "-" + p
			}
			parts = append(parts, p)
		}
		if got := strings.Join(parts, ";"); got != c.want {
			t.Errorf("%q: got %q want %q", c.in, got, c.want)
		}
	}
}

func TestLogQueryUnknownKey422(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	for _, q := range []string{"foo:bar", "service:nope", "level:loud", "host:nowhere", "status:abc", "trace:x", "-foo:1"} {
		_, w := x.logs("q=" + url.QueryEscape(q))
		if w.Code != 422 {
			t.Fatalf("q=%s: status %d, want 422", q, w.Code)
		}
		fields := asMap(t, w)["fields"].(map[string]any)
		if fields["q"] == nil || fields["q"] == "" {
			t.Fatalf("q=%s: no problem named on q: %v", q, fields)
		}
	}
	if _, w := x.logs("sort=bogus"); w.Code != 422 {
		t.Fatalf("an unknown sort key is %d, want 422", w.Code)
	}
	if _, w := x.logs("limit=500"); w.Code != 422 {
		t.Fatalf("limit 500 is %d, want 422", w.Code)
	}
	w := x.get("viewer", "/api/logs")
	expect(t, w, 403)
}

func TestLogIndexedTotalsExact(t *testing.T) {
	x := newTestServer(t)
	a, w := x.logs(logRange() + "&q=level:error")
	expect(t, w, 200)
	want := x.scalar(`SELECT COUNT(*) FROM logs WHERE level>=4`)
	if a.Total == nil || *a.Total != want || want == 0 {
		t.Fatalf("level:error total %v, want %d", a.Total, want)
	}
	for i, ln := range a.Items {
		if ln.Level != "error" && ln.Level != "fatal" {
			t.Fatalf("line %d has level %s", i, ln.Level)
		}
		if i > 0 && ln.ID >= a.Items[i-1].ID {
			t.Fatalf("not newest first at %d", i)
		}
	}
	if a.Capped {
		t.Fatal("an indexed filter is never capped")
	}
	// the cap does not touch an indexed filter
	old := logScanCap
	logScanCap = 50
	defer func() { logScanCap = old }()
	a, _ = x.logs(logRange() + "&q=level:error")
	if a.Capped || a.Total == nil || *a.Total != want {
		t.Fatalf("indexed under a cap: %v capped=%v", a.Total, a.Capped)
	}
	a, _ = x.logs(logRange() + "&q=service:payments")
	if a.Total == nil || *a.Total != x.scalar(`SELECT COUNT(*) FROM logs l JOIN services s ON s.id=l.service_id WHERE s.key='payments'`) {
		t.Fatalf("service total %v", a.Total)
	}
}

func TestLogSearchCap(t *testing.T) {
	x := newTestServer(t)
	a, _ := x.logs(logRange() + "&q=host:payments-1")
	if a.Capped || a.Total == nil || *a.Total < 300 {
		t.Fatalf("under the cap the total is exact: %v capped=%v", a.Total, a.Capped)
	}
	old := logScanCap
	logScanCap = 100
	defer func() { logScanCap = old }()
	a, _ = x.logs(logRange() + "&q=host:payments-1")
	if !a.Capped || a.Total != nil {
		t.Fatalf("over the cap: capped=%v total=%v, want capped and null", a.Capped, a.Total)
	}
	if len(a.Items) == 0 {
		t.Fatal("a capped answer still has lines")
	}
	newest := x.scalar(`SELECT MAX(id) FROM logs`)
	for _, ln := range a.Items {
		if ln.ID <= newest-100 {
			t.Fatalf("line %d is outside the newest 100 ids", ln.ID)
		}
		if ln.Host.Name != "payments-1" {
			t.Fatalf("host %s", ln.Host.Name)
		}
	}
	// a text search and a negation scan too
	a, _ = x.logs(logRange() + "&q=timeout")
	if !a.Capped {
		t.Fatal("a text search over the cap is capped")
	}
}

func TestLogQueryAndRule(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	rule := ruleJSON("all", condJSON("service", "is", "payments"))
	a, w := x.logs(logRange() + "&limit=200&q=timeout&rule=" + url.QueryEscape(rule))
	expect(t, w, 200)
	want := x.scalar(`SELECT COUNT(*) FROM logs l JOIN services s ON s.id=l.service_id WHERE s.key='payments' AND l.message LIKE '%timeout%'`)
	if want == 0 {
		t.Fatal("the seed has no payments timeout line to find")
	}
	if len(a.Items) != int(want) || a.Total == nil || *a.Total != want {
		t.Fatalf("got %d items, total %v, want %d", len(a.Items), a.Total, want)
	}
	for _, ln := range a.Items {
		if ln.Service.Key != "payments" || !strings.Contains(ln.Message, "timeout") {
			t.Fatalf("line %d is %s: %s", ln.ID, ln.Service.Key, ln.Message)
		}
	}
	// a rule on the chips alone, with a number field
	a, _ = x.logs(logRange() + "&limit=200&rule=" + url.QueryEscape(ruleJSON("all", condJSON("status", "gte", "500"))))
	for _, ln := range a.Items {
		if ln.HTTP == nil || ln.HTTP.Status < 500 {
			t.Fatalf("line %d: %+v", ln.ID, ln.HTTP)
		}
	}
	if len(a.Items) == 0 {
		t.Fatal("no 5xx lines")
	}
	_, w = x.logs("rule=" + url.QueryEscape(ruleJSON("all", condJSON("service", "is", "no-such-service"))))
	if w.Code != 422 {
		t.Fatalf("a rule naming an unknown service is %d, want 422", w.Code)
	}
}

// TestLogsOfArchivedService (pulse-g2-2): the lines of an archived service stay, so every way to ask for them does.
func TestLogsOfArchivedService(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	host := ""
	if err := x.store.db.QueryRow(`SELECT h.name FROM hosts h JOIN services s ON s.id=h.service_id JOIN logs l ON l.host_id=h.id WHERE s.key='event-bus' LIMIT 1`).Scan(&host); err != nil {
		t.Fatal(err)
	}
	want := x.scalar(`SELECT COUNT(*) FROM logs l JOIN services s ON s.id=l.service_id WHERE s.key='event-bus'`)
	expect(t, x.send("admin", "DELETE", "/api/services/event-bus", nil), 204)
	for _, ask := range []string{
		"rule=" + url.QueryEscape(ruleJSON("all", condJSON("service", "is", "event-bus"))),
		"rule=" + url.QueryEscape(ruleJSON("all", condJSON("host", "is", host))),
		"q=" + url.QueryEscape("service:event-bus"),
		"q=" + url.QueryEscape("host:"+host),
	} {
		a, w := x.logs(logRange() + "&limit=20&" + ask)
		expect(t, w, 200)
		if len(a.Items) == 0 || a.Items[0].Service.Key != "event-bus" || (strings.Contains(ask, "service") && (a.Total == nil || *a.Total != want)) {
			t.Fatalf("%s: %d lines, total %v, want %d", ask, len(a.Items), a.Total, want)
		}
		expect(t, x.get("engineer", "/api/logs/histogram?"+logRange()+"&"+ask), 200)
		expect(t, x.get("engineer", "/api/logs/tail?"+ask), 200)
	}
	// nothing new is written for it
	src, err := loadLogSource(x.store.db)
	if err != nil {
		t.Fatal(err)
	}
	for _, s := range src.services {
		if s.key == "event-bus" {
			t.Fatal("new lines are written for an archived service")
		}
	}
}

func TestLogContext(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var id int64
	x.store.db.QueryRow(`SELECT l.id FROM logs l JOIN hosts h ON h.id=l.host_id WHERE h.name='payments-1' ORDER BY l.id LIMIT 1 OFFSET 150`).Scan(&id)
	w := x.get("engineer", "/api/logs/"+strconv.FormatInt(id, 10)+"/context")
	expect(t, w, 200)
	var out logAnswer
	decodeBody(t, w, &out)
	if len(out.Items) != 41 {
		t.Fatalf("context has %d lines, want 41", len(out.Items))
	}
	if out.Items[20].ID != id {
		t.Fatalf("the line is not in the middle")
	}
	for i, ln := range out.Items {
		if ln.Host.Name != "payments-1" || (i > 0 && ln.ID <= out.Items[i-1].ID) {
			t.Fatalf("line %d: host %s id %d", i, ln.Host.Name, ln.ID)
		}
	}
	// the detail has nested service, host, http and trace
	var found string
	x.store.db.QueryRow(`SELECT id FROM logs WHERE trace_id IS NOT NULL AND status IS NOT NULL LIMIT 1`).Scan(&found)
	var detail map[string]any
	decodeBody(t, x.get("engineer", "/api/logs/"+found), &detail)
	for _, key := range []string{"service", "host", "http", "trace"} {
		if _, ok := detail[key].(map[string]any); !ok {
			t.Fatalf("%s is not an object: %v", key, detail[key])
		}
	}
	expect(t, x.get("engineer", "/api/logs/99999999"), 404)
	expect(t, x.get("engineer", "/api/logs/abc"), 404)
}

func TestTraceLines(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var trace int64
	x.store.db.QueryRow(`SELECT trace_id FROM logs WHERE trace_id IS NOT NULL GROUP BY trace_id HAVING COUNT(*)>1 LIMIT 1`).Scan(&trace)
	if trace == 0 {
		t.Fatal("no trace with two lines")
	}
	w := x.get("engineer", "/api/traces/"+strconv.FormatInt(trace, 10))
	expect(t, w, 200)
	var out logAnswer
	decodeBody(t, w, &out)
	if int64(len(out.Items)) != x.scalar(`SELECT COUNT(*) FROM logs WHERE trace_id=?`, trace) {
		t.Fatalf("%d lines in the answer", len(out.Items))
	}
	for _, ln := range out.Items {
		if ln.Trace == nil || ln.Trace.ID != trace {
			t.Fatalf("line %d is not of the trace", ln.ID)
		}
	}
	empty := x.get("engineer", "/api/traces/999999999")
	expect(t, empty, 200)
	var none logAnswer
	decodeBody(t, empty, &none)
	if len(none.Items) != 0 {
		t.Fatal("an unknown trace has no lines")
	}
}

func TestTailAfter(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var first struct {
		Items []struct {
			ID int64 `json:"id"`
		} `json:"items"`
		Last int64 `json:"last"`
	}
	decodeBody(t, x.get("engineer", "/api/logs/tail"), &first)
	if len(first.Items) != 50 {
		t.Fatalf("a first tail has %d lines, want 50", len(first.Items))
	}
	newest := x.scalar(`SELECT MAX(id) FROM logs`)
	if first.Last != newest {
		t.Fatalf("last %d, newest %d", first.Last, newest)
	}
	// nothing new: an empty answer that keeps last
	var again struct {
		Items []any `json:"items"`
		Last  int64 `json:"last"`
	}
	decodeBody(t, x.get("engineer", "/api/logs/tail?after="+strconv.FormatInt(first.Last, 10)), &again)
	if len(again.Items) != 0 || again.Last != first.Last {
		t.Fatalf("no new lines expected: %d, last %d", len(again.Items), again.Last)
	}
	// ten minutes later: 100 new lines, oldest first, none twice
	if err := catchUp(x.store, testNow.Add(10*time.Minute)); err != nil {
		t.Fatal(err)
	}
	var next struct {
		Items []struct {
			ID int64 `json:"id"`
		} `json:"items"`
		Last int64 `json:"last"`
	}
	decodeBody(t, x.get("engineer", "/api/logs/tail?after="+strconv.FormatInt(first.Last, 10)), &next)
	if len(next.Items) != 100 || next.Items[0].ID != first.Last+1 || next.Last != next.Items[99].ID {
		t.Fatalf("%d new lines, last %d", len(next.Items), next.Last)
	}
	// a filter applies
	var filtered struct {
		Items []struct {
			Level string `json:"level"`
		} `json:"items"`
	}
	decodeBody(t, x.get("engineer", "/api/logs/tail?after="+strconv.FormatInt(first.Last, 10)+"&q=level:error"), &filtered)
	for _, ln := range filtered.Items {
		if ln.Level != "error" && ln.Level != "fatal" {
			t.Fatalf("level %s in a tail of errors", ln.Level)
		}
	}
}

func TestHistogramSumsToTotal(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	check := func(query string) string {
		t.Helper()
		var h struct {
			Buckets []struct{ At, Total, Errors int64 } `json:"buckets"`
			Total   int64                               `json:"total"`
			Source  string                              `json:"source"`
			Capped  bool                                `json:"capped"`
		}
		w := x.get("engineer", "/api/logs/histogram?"+logRange()+query)
		expect(t, w, 200)
		decodeBody(t, w, &h)
		var sum int64
		for _, b := range h.Buckets {
			sum += b.Total
		}
		a, _ := x.logs(logRange() + query)
		if sum != h.Total || a.Total == nil || *a.Total != sum {
			t.Fatalf("%q: buckets sum to %d, histogram total %d, list total %v", query, sum, h.Total, a.Total)
		}
		if len(h.Buckets) == 0 {
			t.Fatalf("%q: no buckets", query)
		}
		return h.Source
	}
	if src := check(""); src != "rollup" {
		t.Fatalf("no filter should read the rollup, read %s", src)
	}
	if src := check("&q=service:payments"); src != "rollup" {
		t.Fatalf("a service filter should read the rollup, read %s", src)
	}
	if src := check("&q=level:warn"); src != "rollup" {
		t.Fatalf("a level filter should read the rollup, read %s", src)
	}
	if src := check("&q=timeout"); src != "scan" {
		t.Fatalf("a text filter should scan, read %s", src)
	}
	if src := check("&q=host:payments-1"); src != "scan" {
		t.Fatalf("a host filter should scan, read %s", src)
	}
	// an edge that is not on a five-minute mark falls back to the scan and still agrees
	until := testNow.UnixMilli() - 90_000
	w := x.get("engineer", "/api/logs/histogram?since="+strconv.FormatInt(until-1800_000, 10)+"&until="+strconv.FormatInt(until, 10))
	expect(t, w, 200)
	if asMap(t, w)["source"] != "scan" {
		t.Fatal("an unaligned range reads the lines")
	}
}

func TestLogExportGuardsFormulas(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if _, err := x.store.db.Exec(`INSERT INTO logs(ts,service_id,host_id,level,template_id,message) SELECT ?,service_id,id,2,0,'=SUM(A1:A9)' FROM hosts WHERE name='payments-1'`, testNow.UnixMilli()-1000); err != nil {
		t.Fatal(err)
	}
	w := x.get("engineer", "/api/logs/export.csv?"+logRange()+"&q="+url.QueryEscape("SUM"))
	expect(t, w, 200)
	body := w.Body.String()
	if !strings.Contains(body, "'=SUM(A1:A9)") || strings.Contains(body, ",=SUM") {
		t.Fatalf("the formula is not guarded: %s", body)
	}
	if !strings.HasPrefix(w.Header().Get("Content-Type"), "text/csv") {
		t.Fatalf("content type %s", w.Header().Get("Content-Type"))
	}
	expect(t, x.get("comms", "/api/logs/export.csv"), 403)
}

// TestFullSeedBudget (gated like the other full-seed tests, never run by a lane): the first start
// with the full seed takes 75 s or less and the file is 300 MB or less, the logs are one million, and
// the three kinds of query answer fast.
//
//	PULSE_FULL=1 go test ./server -run TestFullSeedBudget -count=1 -timeout 600s -v
func TestFullSeedBudget(t *testing.T) {
	x, _ := fullServer(t)
	if n := x.scalar(`SELECT COUNT(*) FROM logs`); n != 1_000_000 {
		t.Errorf("%d log lines, want 1000000", n)
	}
	var pages, size int64
	x.store.db.QueryRow(`PRAGMA page_count`).Scan(&pages)
	x.store.db.QueryRow(`PRAGMA page_size`).Scan(&size)
	t.Logf("database: %d MB", pages*size>>20)
	if pages*size > 300<<20 {
		t.Errorf("database %d MB, budget 300 MB", pages*size>>20)
	}
	until := testNow.UnixMilli()
	week := "since=" + strconv.FormatInt(until-7*24*3600_000, 10) + "&until=" + strconv.FormatInt(until, 10)
	for _, q := range []string{"q=level:error", "q=service:payments", "q=host:payments-1", "q=timeout", ""} {
		began := time.Now()
		a, w := x.logs(week + "&" + q)
		expect(t, w, 200)
		took := time.Since(began)
		t.Logf("%-20s %v  capped=%v total=%v", q, took, a.Capped, a.Total)
		if took > 2*time.Second {
			t.Errorf("%s over the week: %v, budget 2 s", q, took)
		}
	}
	began := time.Now()
	expect(t, x.get("engineer", "/api/logs/histogram?"+week), 200)
	t.Logf("histogram of the week: %v", time.Since(began))
}
