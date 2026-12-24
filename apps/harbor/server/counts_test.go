package main

import (
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
)

// Cycle counts (H38).

const countWarehouse = "harbor-warehouse-0"

func newCount(t *testing.T, s *Store, who, aisle string) Record {
	t.Helper()
	out, e := s.execute(actor(who), "counts", "", Command{ID: newID("test-count"), Action: "create", Fields: fields("warehouse", countWarehouse, "aisle", aisle)})
	if e != nil {
		t.Fatal(e)
	}
	return record(t, s, out.Record)
}

// firstBin gives a bin with a few batches, so that the tests stay small.
func firstBin(t *testing.T, s *Store) string {
	t.Helper()
	var bin string
	if e := s.db.QueryRow(`SELECT substr(json_extract(data,'$.bin'),1,4) b FROM records WHERE org='harbor' AND kind='stock' AND warehouse=? AND coalesce(json_extract(data,'$.bin'),'')!='' AND (SELECT coalesce(sum(quantity),0) FROM movements m WHERE m.batch=records.id)>12 GROUP BY b ORDER BY count(*) DESC,b LIMIT 1`, countWarehouse).Scan(&bin); e != nil {
		t.Fatal(e)
	}
	return bin
}

// cheap makes the value limit irrelevant, so that only units decide.
func cheap(t *testing.T, s *Store, count string) {
	t.Helper()
	if _, e := s.db.Exec(`UPDATE count_lines SET unit=1 WHERE count=?`, count); e != nil {
		t.Fatal(e)
	}
}

func scalar(t *testing.T, s *Store, query string, args ...any) (n int64) {
	t.Helper()
	if e := s.db.QueryRow(query, args...).Scan(&n); e != nil {
		t.Fatal(e)
	}
	return n
}

func readLines(t *testing.T, s *Store, r Record) []countLine {
	t.Helper()
	lines, e := countLines(s.db, r)
	if e != nil || len(lines) == 0 {
		t.Fatal(len(lines), e)
	}
	return lines
}

// counted answers every line with the ledger's figure plus the difference given for its place.
func counted(lines []countLine, differences ...int64) string {
	rows := []Object{}
	for i, l := range lines {
		n := *l.Expected
		if i < len(differences) {
			n += differences[i]
		}
		rows = append(rows, Object{"batch": l.Batch, "counted": n})
	}
	raw, _ := json.Marshal(rows)
	return string(raw)
}

func TestBlindCountHidesExpected(t *testing.T) {
	s, _ := testStore(t)
	app := httptest.NewServer(newServer(s, "../public", true))
	defer app.Close()
	r := newCount(t, s, "sam", firstBin(t, s))
	r = command(t, s, "sam", r, "enter", fields("lines", counted(readLines(t, s, r), 1)))
	body := func(who string) string {
		c := clientFor(t, app.URL, who, "harbor")
		answer := httpCall(t, c, "GET", app.URL+"/api/v1/scope/harbor/"+who+"/counts/"+r.ID, nil)
		defer answer.Body.Close()
		var out json.RawMessage
		if answer.StatusCode != 200 || json.NewDecoder(answer.Body).Decode(&out) != nil {
			t.Fatalf("%s: %d", who, answer.StatusCode)
		}
		return string(out)
	}
	for _, status := range []string{"open", "counted"} {
		if r.Status != status {
			r = command(t, s, "sam", r, "submit", nil)
		}
		sam, jamie := body("sam"), body("jamie")
		if strings.Contains(sam, `"expected"`) || strings.Contains(sam, `"variance"`) || strings.Contains(sam, `"value":`) && strings.Contains(sam, `"unit"`) || !strings.Contains(sam, `"blind":true`) {
			t.Fatalf("%s: the warehouse sees what the ledger says", status)
		}
		if !strings.Contains(jamie, `"expected":`) || !strings.Contains(jamie, `"blind":false`) {
			t.Fatalf("%s: quality sees it", status)
		}
	}
	for who, listed := range map[string]bool{"sam": true, "ingrid": false, "jamie": true} { // Ingrid works in another warehouse
		answer := httpCall(t, clientFor(t, app.URL, who, "harbor"), "GET", app.URL+"/api/v1/scope/harbor/"+who+"/counts?status=counted", nil)
		if text := bodyText(t, answer); answer.StatusCode != 200 || strings.Contains(text, r.ID) != listed {
			t.Fatalf("%s: %d %s", who, answer.StatusCode, text)
		}
	}
	command(t, s, "taylor", r, "approve", nil)
	if after := body("sam"); !strings.Contains(after, `"expected":`) || strings.Contains(after, `"value":0`) {
		t.Fatal("a posted count is open to all who read stock, without costs for the warehouse")
	}
}

func TestCountEnterTwice(t *testing.T) {
	s, _ := testStore(t)
	r := newCount(t, s, "sam", firstBin(t, s))
	lines := readLines(t, s, r)
	mustError(t, tryCommand(s, "sam", r, "submit", nil), "notCounted")
	c := Command{ID: newID("test-count"), Action: "enter", Revision: r.Revision, Fields: fields("lines", counted(lines[:1], 2))}
	app := httptest.NewServer(newServer(s, "../public", true))
	defer app.Close()
	sam := clientFor(t, app.URL, "sam", "harbor")
	for range 2 { // an unanswered save is sent again with the same id
		if answer := httpCall(t, sam, "POST", app.URL+"/api/v1/scope/harbor/sam/counts/"+r.ID+"/commands", c); answer.StatusCode != 200 {
			t.Fatal(answer.StatusCode, bodyText(t, answer))
		}
	}
	r = record(t, s, r.ID)
	if num(r.Data, "counted") != 1 || r.Revision != c.Revision+1 {
		t.Fatalf("a repeated save is one save: %v, revision %d", r.Data["counted"], r.Revision)
	}
	r = command(t, s, "sam", r, "enter", fields("lines", counted(lines[:1], 3))) // the line is changed
	if got := readLines(t, s, r)[0]; *got.Counted != *lines[0].Expected+3 || got.By != "sam" {
		t.Fatalf("%+v", got)
	}
	r = command(t, s, "sam", r, "enter", fields("lines", `[{"batch":"`+lines[0].Batch+`","counted":null}]`)) // and emptied
	if num(r.Data, "counted") != 0 {
		t.Fatal(r.Data["counted"])
	}
	p, ok := tryCommand(s, "sam", r, "enter", fields("lines", `[{"batch":"`+lines[0].Batch+`","counted":4},{"batch":"harbor-supplier-north","counted":1},{"batch":"`+lines[0].Batch+`","counted":4}]`)).(*Problem)
	if !ok || p.Fields["lines.2.batch"] == "" || p.Fields["lines.3.batch"] == "" || len(p.Fields) != 2 {
		t.Fatalf("%#v", p)
	}
	mustError(t, tryCommand(s, "sam", r, "enter", fields("lines", `[{"batch":"`+lines[0].Batch+`","counted":-1}]`)), "validation")
	if num(record(t, s, r.ID).Data, "counted") != 0 {
		t.Fatal("a refused save writes nothing")
	}
	// The same goods are never in two open counts.
	_, e := s.execute(actor("sam"), "counts", "", Command{ID: newID("test-count"), Action: "create", Fields: fields("warehouse", countWarehouse, "aisle", str(r.Data, "aisle"))})
	mustError(t, e, "validation")
}

func TestCountVarianceUsesMovementsSinceSnapshot(t *testing.T) {
	s, _ := testStore(t)
	r := newCount(t, s, "sam", firstBin(t, s))
	cheap(t, s, r.ID)
	lines := readLines(t, s, r)
	batch := record(t, s, lines[0].Batch)
	move := func(difference string) {
		t.Helper()
		batch = command(t, s, "jamie", batch, "adjust", fields("difference", difference, "reason", "Found behind the shelf"))
	}
	move("7") // after the snapshot, before the count: the shelf holds 7 more
	r = command(t, s, "sam", r, "enter", fields("lines", counted(lines, 6)))
	move("2") // after the line was counted: no difference of the count
	r = command(t, s, "sam", r, "submit", nil)
	for i, l := range readLines(t, s, r) {
		if want := map[bool]int64{true: -1}[i == 0]; *l.Variance != want || l.Over {
			t.Fatalf("line %d: %d, over %v", i, *l.Variance, l.Over)
		}
	}
}

func TestCountApprovalPostsOneMovementPerLine(t *testing.T) {
	s, _ := testStore(t)
	r := newCount(t, s, "sam", "")
	cheap(t, s, r.ID)
	lines := readLines(t, s, r)
	if len(lines) < 3 {
		t.Fatal(len(lines))
	}
	before := scalar(t, s, `SELECT count(*) FROM movements`)
	r = command(t, s, "sam", r, "enter", fields("lines", counted(lines, 2, 0, 1)))
	r = command(t, s, "sam", r, "submit", nil)
	if num(r.Data, "differences") != 2 || num(r.Data, "over") != 0 {
		t.Fatal(r.Data)
	}
	command(t, s, "sam", r, "approve", nil) // nothing over the limit: the warehouse posts it
	if got := scalar(t, s, `SELECT count(*) FROM movements`) - before; got != 2 {
		t.Fatalf("%d movements", got)
	}
	if got := scalar(t, s, `SELECT sum(quantity) FROM movements WHERE kind='count' AND record=?`, r.ID); got != 3 {
		t.Fatal(got)
	}
	mustError(t, tryCommand(s, "taylor", record(t, s, r.ID), "approve", nil), "transition")

	// Fewer than the reserved units are left: nothing at all is posted.
	r = newCount(t, s, "sam", "")
	cheap(t, s, r.ID)
	lines = readLines(t, s, r)
	held := -1
	for i, l := range lines {
		if scalar(t, s, `SELECT coalesce(sum(quantity),0) FROM reservations WHERE batch=?`, l.Batch) > 0 {
			held = i
		}
	}
	if held < 0 {
		t.Skip("no reserved batch in the seed")
	}
	differences := make([]int64, held+1)
	differences[held] = -*lines[held].Expected
	if held > 0 {
		differences[0] = 1
	}
	r = command(t, s, "sam", r, "enter", fields("lines", counted(lines, differences...)))
	r = command(t, s, "sam", r, "submit", nil)
	before = scalar(t, s, `SELECT count(*) FROM movements`)
	mustError(t, tryCommand(s, "taylor", r, "approve", nil), "reservedGoods")
	if scalar(t, s, `SELECT count(*) FROM movements`) != before || record(t, s, r.ID).Status != "counted" {
		t.Fatal("a refused approval posts nothing")
	}
}

func TestCounterCannotApproveOwnCount(t *testing.T) {
	s, _ := testStore(t)
	r := newCount(t, s, "taylor", firstBin(t, s))
	cheap(t, s, r.ID)
	lines := readLines(t, s, r)
	r = command(t, s, "taylor", r, "enter", fields("lines", counted(lines, 5)))
	r = command(t, s, "taylor", r, "submit", nil)
	if num(r.Data, "over") != 1 {
		t.Fatal(r.Data)
	}
	mustError(t, tryCommand(s, "taylor", r, "approve", nil), "ownCount")
	mustError(t, tryCommand(s, "sam", r, "approve", nil), "forbidden")
	mustError(t, tryCommand(s, "sam", r, "recount", fields("reason", "x")), "forbidden")
	// Count it again: the line over the limit is open, the others stay.
	r = command(t, s, "jamie", r, "recount", fields("reason", "Count the top shelf too"))
	if r.Status != "open" || num(r.Data, "counted") != int64(len(lines)-1) {
		t.Fatal(r.Status, r.Data)
	}
	r = command(t, s, "sam", r, "enter", fields("lines", counted(lines[:1], 5)))
	r = command(t, s, "sam", r, "submit", nil)
	command(t, s, "taylor", r, "approve", nil) // Sam counted it now
	if got := scalar(t, s, `SELECT sum(quantity) FROM movements WHERE kind='count' AND record=?`, r.ID); got != 5 {
		t.Fatal(got)
	}

	// Another warehouse, and the roles that do not count.
	r = newCount(t, s, "sam", "")
	mustError(t, tryCommand(s, "ingrid", r, "cancel", fields("reason", "x")), "forbidden")
	for _, who := range []string{"morgan", "noor", "lin", "alex", "priya", "ellis", "drew", "riley"} {
		_, e := s.execute(actor(who), "counts", "", Command{ID: newID("test-count"), Action: "create", Fields: fields("warehouse", countWarehouse)})
		mustError(t, e, "forbidden")
	}
	r = command(t, s, "sam", r, "cancel", fields("reason", "The truck came first"))
	if r.Status != "cancelled" {
		t.Fatal(r.Status)
	}
}
