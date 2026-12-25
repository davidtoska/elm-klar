package main

import (
	"fmt"
	"strconv"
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

func TestRouteExportMatchesTotal(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	for _, query := range []string{"", "violations=yes", "status=published&window=all"} {
		list := c.get("/api/routes?pageSize=5&" + query)
		expect(t, list, 200)
		file := c.get("/api/routes/export.csv?" + query)
		expect(t, file, 200)
		if lines, total := len(csvLines(file.raw)), int(num(list.body["total"])); lines != total+1 {
			t.Errorf("%q: %d lines, want %d", query, lines, total+1)
		}
	}
	expect(t, c.get("/api/routes/export.csv?sort=nope"), 422)
	expect(t, app.withRole("mechanic").get("/api/routes/export.csv"), 403)
}

// The run sheet prints the recipient and the phone of every stop: the detail carries them.
func TestRouteDetailStopsCarryRecipient(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	d := c.get("/api/routes/" + strconv.FormatInt(app.routeID("OSL-"+todayTag+"-11"), 10))
	expect(t, d, 200)
	stops, _ := d.body["stops"].([]any)
	if len(stops) == 0 {
		t.Fatal("no stops")
	}
	for _, s := range stops {
		stop := s.(map[string]any)
		for _, key := range []string{"recipientName", "recipientPhone", "parcels"} {
			if _, ok := stop[key]; !ok {
				t.Fatalf("stop without %s: %v", key, stop)
			}
		}
	}
}

func TestExportGuardsFormula(t *testing.T) {
	for in, want := range map[string]string{"=SUM(A1)": "'=SUM(A1)", "+1": "'+1", "-1": "'-1", "@x": "'@x", "\tx": "'\tx", "plain": "plain", "": ""} {
		if got := guardCell(in); got != want {
			t.Errorf("guardCell(%q) = %q, want %q", in, got, want)
		}
	}
}

// The routes list joins the names it shows only for the rows of the page: every sort answers, with
// the names, and the pages together are the whole list once.
func TestRouteListPagesUnderEverySort(t *testing.T) {
	t.Parallel()
	c := newServer(t).dispatcher()
	for sort := range routeSorts {
		seen, total := map[float64]bool{}, 0
		for page := 1; page == 1 || len(seen) < total; page++ {
			r := c.get(fmt.Sprintf("/api/routes?window=all&pageSize=50&sort=%s&page=%d", sort, page))
			expect(t, r, 200)
			items := r.body["items"].([]any)
			total = int(num(r.body["total"]))
			for _, item := range items {
				row := item.(map[string]any)
				if row["depotName"] == "" || (row["vehicleId"] != nil && row["plate"] == nil) {
					t.Fatalf("%s: a route without its names: %v", sort, row)
				}
				seen[row["id"].(float64)] = true
			}
			if len(items) == 0 {
				break
			}
		}
		if total == 0 || len(seen) != total {
			t.Errorf("%s: %d different routes of %d", sort, len(seen), total)
		}
	}
}
