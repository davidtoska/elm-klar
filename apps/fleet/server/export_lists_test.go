package main

import (
	"strings"
	"testing"
)

// csvLines counts the lines of a CSV answer (the byte order mark is not a line).
func csvLines(raw []byte) []string {
	text := strings.TrimPrefix(string(raw), "\xEF\xBB\xBF")
	return strings.Split(strings.TrimRight(text, "\r\n"), "\n")
}

func TestOrderExportMatchesTotal(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	for _, query := range []string{"status=failed", "status=failed&window=all", "window=all&q=NF-1000", "sort=number&dir=asc"} {
		list := c.get("/api/orders?pageSize=5&" + query)
		expect(t, list, 200)
		file := c.get("/api/orders/export.csv?" + query)
		expect(t, file, 200)
		if got := file.header.Get("Content-Type"); !strings.HasPrefix(got, "text/csv") {
			t.Errorf("%s: content type %q", query, got)
		}
		if !strings.HasPrefix(string(file.raw), "\xEF\xBB\xBF") {
			t.Errorf("%s: no byte order mark", query)
		}
		if lines, total := len(csvLines(file.raw)), int(num(list.body["total"])); lines != total+1 {
			t.Errorf("%s: %d lines, want total %d + header", query, lines, total)
		}
	}
	// More rows than one export page: every page is written once.
	all := c.get("/api/orders?pageSize=5&window=all")
	file := c.get("/api/orders/export.csv?window=all")
	if want := int(num(all.body["total"])) + 1; len(csvLines(file.raw)) != want || want <= exportPageSize {
		t.Errorf("window=all: %d lines, want %d (more than one page of %d)", len(csvLines(file.raw)), want, exportPageSize)
	}
	// The default window cuts the export exactly as it cuts the list.
	cut := c.get("/api/orders?pageSize=5")
	if got, want := len(csvLines(c.get("/api/orders/export.csv").raw)), int(num(cut.body["total"]))+1; got != want {
		t.Errorf("default window: %d lines, want %d", got, want)
	}
	expect(t, c.get("/api/orders/export.csv?sort=nope"), 422)
	expect(t, app.withRole("mechanic").get("/api/orders/export.csv"), 403)
}

func TestVehicleExportMatchesTotal(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	list := c.get("/api/vehicles?pageSize=5&status=in_service")
	expect(t, list, 200)
	file := c.get("/api/vehicles/export.csv?status=in_service")
	expect(t, file, 200)
	if lines, total := len(csvLines(file.raw)), int(num(list.body["total"])); lines != total+1 {
		t.Errorf("%d lines, want %d", lines, total+1)
	}
}

func TestExportGuardsFormula(t *testing.T) {
	for in, want := range map[string]string{"=SUM(A1)": "'=SUM(A1)", "+1": "'+1", "-1": "'-1", "@x": "'@x", "\tx": "'\tx", "plain": "plain", "": ""} {
		if got := guardCell(in); got != want {
			t.Errorf("guardCell(%q) = %q, want %q", in, got, want)
		}
	}
}
