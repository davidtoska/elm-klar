package klar

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"net/http"
	"strings"
	"testing"
)

func TestFTSIndexValidation(t *testing.T) {
	bad := []struct {
		table string
		cols  []string
	}{
		{"", []string{"name"}},
		{"orders; DROP TABLE users;--", []string{"name"}},
		{"123bad", []string{"name"}},
		{"orders_fts", nil},
		{"orders_fts", []string{"bad col"}},
		{"orders_fts", []string{"entity_id"}},
		{"orders_fts", []string{"tenant_id"}},
		{"orders_fts", []string{"rowid"}},
		{"orders_fts", []string{"rank"}},
		{"orders_fts", []string{"orders_fts"}},
		{"orders_fts", []string{"name", "NAME"}},
	}
	for _, tc := range bad {
		if _, err := NewFTSIndex(tc.table, tc.cols...); err == nil {
			t.Errorf("NewFTSIndex(%q, %v): expected error", tc.table, tc.cols)
		}
	}

	idx, err := NewFTSIndex("orders_fts", "number", "customer")
	if err != nil {
		t.Fatalf("valid NewFTSIndex failed: %v", err)
	}
	if idx.Table() != "orders_fts" || len(idx.Columns()) != 2 {
		t.Fatalf("unexpected table/columns: %q %v", idx.Table(), idx.Columns())
	}
}

func TestSanitizeFTSQuery(t *testing.T) {
	cases := []struct {
		in   string
		want string
	}{
		{"", ""},
		{"   ***\"\"()---   ", ""},
		{"Nordlys AS", `"Nordlys"* "AS"*`},
		{`foo" OR bar:baz* NOT (1=1);--`, `"foo"* "OR"* "bar"* "baz"* "NOT"* "1"* "1"*`},
		{"Ålesund Café", `"Ålesund"* "Café"*`},
		{"NEAR/5 attack^10", `"NEAR"* "5"* "attack"* "10"*`},
	}
	for _, tc := range cases {
		if got := SanitizeFTSQuery(tc.in); got != tc.want {
			t.Errorf("SanitizeFTSQuery(%q) = %q, want %q", tc.in, got, tc.want)
		}
	}
}

func TestFTSIndexLifecycleAndListIntegration(t *testing.T) {
	h := newHarness(t)
	idx, err := NewFTSIndex("orders_fts", "number", "customer")
	if err != nil {
		t.Fatal(err)
	}
	if err := idx.Ensure(h.app.DB()); err != nil {
		t.Fatalf("Ensure: %v", err)
	}
	// Seed existing orders into FTS (plus one with accented text).
	if _, err := h.app.DB().Exec(`INSERT INTO orders(number,customer) VALUES('O-9','Café Øresund')`); err != nil {
		t.Fatal(err)
	}
	rows, err := h.app.DB().Query(`SELECT id, number, customer FROM orders`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int64
		var num, cust string
		if err := rows.Scan(&id, &num, &cust); err != nil {
			t.Fatal(err)
		}
		if err := idx.Upsert(h.app.DB(), 0, id, num, cust); err != nil {
			t.Fatalf("Upsert(%d): %v", id, err)
		}
	}
	rows.Close()

	// Wrong column count must fail.
	if err := idx.Upsert(h.app.DB(), 0, 1, "only-one"); err == nil {
		t.Fatal("expected error for wrong value count")
	}

	h.app.Route("GET /api/orders/search", "order.read", func(c *Ctx[*user]) (any, error) {
		l := List{
			Columns: "id,number,customer,status",
			From:    "orders",
			Sorts:   map[string]string{"number": "number"},
			Sort:    "number",
			Key:     "id",
		}
		idx.Apply(&l, "id", c.Tenant(), c.Param("q"))
		return c.Page(&l, scanOrder)
	})

	h.signIn("ada@example.com")

	// Prefix search matches Nordlys AS.
	res := h.call("GET", "/api/orders/search?q=nord", "")
	res.expect(t, 200, "")
	if total := int(res.json["total"].(float64)); total != 1 {
		t.Fatalf("expected 1 match for 'nord', got %d: %s", total, res.body)
	}

	// Diacritic-insensitive search: "cafe" matches "Café Øresund".
	res = h.call("GET", "/api/orders/search?q=cafe", "")
	res.expect(t, 200, "")
	if total := int(res.json["total"].(float64)); total != 1 {
		t.Fatalf("expected 1 match for 'cafe', got %d: %s", total, res.body)
	}

	// Malicious FTS5 syntax / injection string must not error (returns 200 with 0 rows).
	res = h.call("GET", `/api/orders/search?q=%22%20OR%201%3D1%3B%20DROP%20TABLE%20orders--`, "")
	res.expect(t, 200, "")
	if total := int(res.json["total"].(float64)); total != 0 {
		t.Fatalf("expected 0 matches for injection string, got %d", total)
	}

	// Empty or punctuation-only search returns all rows.
	res = h.call("GET", "/api/orders/search?q=***---", "")
	res.expect(t, 200, "")
	if total := int(res.json["total"].(float64)); total != 6 {
		t.Fatalf("expected all 6 rows for punctuation-only query, got %d", total)
	}

	// Upsert updates existing entry; old text no longer matches.
	if err := idx.Upsert(h.app.DB(), 0, 1, "O-1", "Solaris Energi"); err != nil {
		t.Fatal(err)
	}
	res = h.call("GET", "/api/orders/search?q=nord", "")
	res.expect(t, 200, "")
	if total := int(res.json["total"].(float64)); total != 0 {
		t.Fatalf("expected 0 matches after upsert update, got %d", total)
	}
	res = h.call("GET", "/api/orders/search?q=solaris", "")
	res.expect(t, 200, "")
	if total := int(res.json["total"].(float64)); total != 1 {
		t.Fatalf("expected 1 match for updated text, got %d", total)
	}

	// Delete removes entry from FTS index.
	if err := idx.Delete(h.app.DB(), 0, 1); err != nil {
		t.Fatal(err)
	}
	res = h.call("GET", "/api/orders/search?q=solaris", "")
	res.expect(t, 200, "")
	if total := int(res.json["total"].(float64)); total != 0 {
		t.Fatalf("expected 0 matches after Delete, got %d", total)
	}

	// Tenant isolation in FTSIndex.Apply.
	if err := idx.Upsert(h.app.DB(), 10, 2, "O-2", "AlphaTenantTen"); err != nil {
		t.Fatal(err)
	}
	if err := idx.Upsert(h.app.DB(), 20, 3, "O-3", "AlphaTenantTwenty"); err != nil {
		t.Fatal(err)
	}
	var ids []int64
	l10 := List{Columns: "id", From: "orders", Key: "id"}
	idx.Apply(&l10, "id", 10, "Alpha")
	rows, err = h.app.DB().Query("SELECT id FROM orders WHERE "+l10.where[0], l10.args...)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	if len(ids) != 1 || ids[0] != 2 {
		t.Fatalf("tenant 10 FTS filter returned %v, want [2]", ids)
	}

	// Invalid idColumn in Apply must panic.
	defer func() {
		if r := recover(); r == nil {
			t.Fatal("expected panic for invalid idColumn")
		}
	}()
	badList := List{}
	idx.Apply(&badList, "id; DROP TABLE orders", 0, "hello")
}

func TestCSVExportAndFormulaNeutralization(t *testing.T) {
	f := CSVExport(
		"customers.csv",
		[]string{"Name", "=HeaderFormula"},
		[][]string{
			{"Nordlys AS", "=CMD|' /C calc'!A0"},
			{"+SUM(1,2)", "-1+1"},
			{"@SUM(A1)", "\t=1+1"},
			{"\r=2+2", "Normal text, with comma"},
		},
	)
	if f.Name != "customers.csv" {
		t.Fatalf("Name = %q", f.Name)
	}
	if f.Type != "text/csv; charset=utf-8" {
		t.Fatalf("Type = %q", f.Type)
	}
	if !bytes.HasPrefix(f.Body, utf8BOM) {
		t.Fatal("expected UTF-8 BOM prefix")
	}

	recs, err := csv.NewReader(bytes.NewReader(bytes.TrimPrefix(f.Body, utf8BOM))).ReadAll()
	if err != nil {
		t.Fatalf("parse exported CSV: %v", err)
	}
	want := [][]string{
		{"Name", "'=HeaderFormula"},
		{"Nordlys AS", "'=CMD|' /C calc'!A0"},
		{"'+SUM(1,2)", "'-1+1"},
		{"'@SUM(A1)", "'\t=1+1"},
		{"'\r=2+2", "Normal text, with comma"},
	}
	if len(recs) != len(want) {
		t.Fatalf("rows = %d, want %d", len(recs), len(want))
	}
	for i := range want {
		for j := range want[i] {
			if recs[i][j] != want[i][j] {
				t.Errorf("cell[%d][%d] = %q, want %q", i, j, recs[i][j], want[i][j])
			}
		}
	}
}

func TestExportListCSVRoute(t *testing.T) {
	h := newHarness(t)
	h.app.Route("GET /api/orders/export", "order.read", func(c *Ctx[*user]) (any, error) {
		l := List{
			Columns: "number,customer,status",
			From:    "orders",
			Sorts:   map[string]string{"number": "number"},
			Sort:    "number",
			Key:     "id",
		}
		l.Search(c.Param("q"), "number", "customer")
		return ExportListCSV(c, &l, "orders.csv", []string{"Number", "Customer", "Status"}, 100, func(rows *sql.Rows) ([]string, error) {
			var num, cust, st string
			if err := rows.Scan(&num, &cust, &st); err != nil {
				return nil, err
			}
			return []string{num, cust, st}, nil
		})
	})

	h.signIn("ada@example.com")
	res := h.call("GET", "/api/orders/export?q=Nordlys", "")
	if res.status != http.StatusOK {
		t.Fatalf("status = %d, body = %s", res.status, res.body)
	}
	if ct := res.header.Get("Content-Type"); ct != "text/csv; charset=utf-8" {
		t.Fatalf("Content-Type = %q", ct)
	}
	if !strings.HasPrefix(res.body, string(utf8BOM)) {
		t.Fatal("missing BOM in HTTP response")
	}
	recs, err := csv.NewReader(strings.NewReader(strings.TrimPrefix(res.body, string(utf8BOM)))).ReadAll()
	if err != nil {
		t.Fatal(err)
	}
	if len(recs) != 2 || recs[1][1] != "Nordlys AS" {
		t.Fatalf("unexpected exported rows: %v", recs)
	}
}

func TestParseCSVImportTwoPhase(t *testing.T) {
	// Include UTF-8 BOM to ensure exported files re-import cleanly.
	csvData := string(utf8BOM) + "name,email,country\n" +
		"Nordlys AS,post@nordlys.no,NO\n" +
		",bad-email,XX\n" +
		"   ,   ,   \n" +
		"Berg Bygg,hei@berg.no,NO\n"

	type customerRow struct {
		Name    string
		Email   string
		Country string
	}

	preview, err := ParseCSVImport(strings.NewReader(csvData), 100, func(rowNum int, row map[string]string) (any, map[string]string) {
		errs := map[string]string{}
		name := strings.TrimSpace(row["name"])
		email := strings.TrimSpace(row["email"])
		country := strings.TrimSpace(row["country"])
		if name == "" {
			errs["name"] = "Name is required."
		}
		if !strings.Contains(email, "@") {
			errs["email"] = "Invalid email."
		}
		if len(errs) > 0 {
			return nil, errs
		}
		return customerRow{Name: name, Email: email, Country: country}, nil
	})
	if err != nil {
		t.Fatalf("ParseCSVImport: %v", err)
	}
	if preview.TotalRows != 3 || preview.ValidRows != 2 || preview.ErrorCount != 1 {
		t.Fatalf("counts = total:%d valid:%d err:%d", preview.TotalRows, preview.ValidRows, preview.ErrorCount)
	}
	if len(preview.Headers) != 3 || preview.Headers[0] != "name" {
		t.Fatalf("headers = %v", preview.Headers)
	}
	if preview.Rows[1].Row != 2 || preview.Rows[1].Errors["name"] == "" || preview.Rows[1].Errors["email"] == "" {
		t.Fatalf("expected row 2 errors, got %+v", preview.Rows[1])
	}
	if got, ok := preview.Rows[0].Data.(customerRow); !ok || got.Name != "Nordlys AS" {
		t.Fatalf("unexpected row 1 data: %#v", preview.Rows[0].Data)
	}

	// Exceeding maxRows returns an error.
	if _, err := ParseCSVImport(strings.NewReader(csvData), 2, nil); err == nil {
		t.Fatal("expected maxRows error")
	}

	// Duplicate headers return an error.
	if _, err := ParseCSVImport(strings.NewReader("name,name\na,b\n"), 10, nil); err == nil {
		t.Fatal("expected duplicate header error")
	}

	// Empty CSV returns an error.
	if _, err := ParseCSVImport(strings.NewReader(""), 10, nil); err == nil {
		t.Fatal("expected empty CSV error")
	}
}

func TestCSVFormulaLeadingWhitespaceAndImportSizeCap(t *testing.T) {
	f := CSVExport(
		"safe.csv",
		[]string{"\n=Header", "  =HYPERLINK(\"http://evil\",\"click\")"},
		[][]string{
			{"\n=CMD|' /C calc'!A0", "  =HYPERLINK(\"http://evil\",\"x\")"},
			{"   +SUM(1,2)", " \t -1+1"},
			{"  @SUM(A1)", "  plain indented text"},
		},
	)
	recs, err := csv.NewReader(bytes.NewReader(bytes.TrimPrefix(f.Body, utf8BOM))).ReadAll()
	if err != nil {
		t.Fatalf("parse exported CSV: %v", err)
	}
	want := [][]string{
		{"'\n=Header", "'  =HYPERLINK(\"http://evil\",\"click\")"},
		{"'\n=CMD|' /C calc'!A0", "'  =HYPERLINK(\"http://evil\",\"x\")"},
		{"'   +SUM(1,2)", "' \t -1+1"},
		{"'  @SUM(A1)", "  plain indented text"},
	}
	if len(recs) != len(want) {
		t.Fatalf("rows = %d, want %d", len(recs), len(want))
	}
	for i := range want {
		for j := range want[i] {
			if recs[i][j] != want[i][j] {
				t.Errorf("cell[%d][%d] = %q, want %q", i, j, recs[i][j], want[i][j])
			}
		}
	}

	// Oversized CSV (> maxCSVImportBytes) is rejected without reading unbounded input.
	oversized := bytes.NewReader(append([]byte("name\n"), bytes.Repeat([]byte("a"), int(maxCSVImportBytes))...))
	if _, err := ParseCSVImport(oversized, 100, nil); err == nil {
		t.Fatal("expected error for oversized CSV import")
	}
}
