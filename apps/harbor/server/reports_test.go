package main

import (
	"fmt"
	"strings"
	"testing"
)

type salesReply struct {
	From, To, Group string
	Revenue, Orders int64
	Margin          *int64
	Rows            []struct {
		Key, Label, Kind, Query string
		Orders, Revenue         int64
		Margin                  *int64
	}
	Conversion []struct {
		Month         string
		Answered, Won int64
	}
	Lost []struct {
		Reason, Query string
		Count, Value  int64
	}
}

// The rows of the sales report add up to its headline, whatever they are grouped by, and a row's
// list has the row's orders.
func TestReportSalesChartEqualsTable(t *testing.T) {
	s, base := listServer(t)
	client := clientFor(t, base, "morgan", "harbor")
	list := func(kind, query string) int64 {
		t.Helper()
		var l listAnswer
		if status := getJSON(t, client, base+"/api/v1/"+kind+"?"+query, &l); status != 200 {
			t.Fatalf("%s?%s: %d", kind, query, status)
		}
		return int64(l.Total)
	}
	from, to := seedDay(-300), seedDay(10)
	var direct int64
	if e := s.db.QueryRow(`SELECT sum(amount_nok) FROM records WHERE org='harbor' AND kind='orders' AND status NOT IN ('draft','cancelled') AND `+placedDay+` BETWEEN ? AND ?`, from, to).Scan(&direct); e != nil || direct == 0 {
		t.Fatal(direct, e)
	}
	for _, group := range []string{"week", "category", "customer"} {
		var r salesReply
		if status := getJSON(t, client, fmt.Sprintf("%s/api/v1/reports/sales?from=%s&to=%s&group=%s", base, from, to, group), &r); status != 200 {
			t.Fatalf("%s: %d", group, status)
		}
		var revenue, margin, orders int64
		for _, row := range r.Rows {
			revenue += row.Revenue
			margin += *row.Margin
			orders += row.Orders
			if row.Kind != "" && list(row.Kind, row.Query) != row.Orders {
				t.Errorf("%s %s: %d orders, its list differs", group, row.Label, row.Orders)
			}
		}
		if revenue != r.Revenue || r.Revenue != direct || r.Margin == nil || margin != *r.Margin {
			t.Errorf("%s: rows %d, headline %d, orders %d; margin %d against %v", group, revenue, r.Revenue, direct, margin, r.Margin)
		}
		if group != "category" && orders != r.Orders {
			t.Errorf("%s: %d orders in the rows, %d in the headline", group, orders, r.Orders)
		}
		if len(r.Conversion) == 0 || len(r.Lost) == 0 {
			t.Errorf("%s: no conversion or no lost value", group)
		}
		for _, l := range r.Lost {
			if got := list("quotations", l.Query); got != l.Count {
				t.Errorf("lost for %s: %d, its list %d", l.Reason, l.Count, got)
			}
		}
	}
	// A role without margin.read gets the revenue and no margin.
	var r salesReply
	if status := getJSON(t, clientFor(t, base, "sam", "harbor"), base+"/api/v1/reports/sales", &r); status != 200 || r.Margin != nil || (len(r.Rows) > 0 && r.Rows[0].Margin != nil) {
		t.Errorf("warehouse: %d, margin %v", status, r.Margin)
	}
}

func TestReportDeliveryOnTimeInFull(t *testing.T) {
	_, base := listServer(t)
	client := clientFor(t, base, "taylor", "harbor")
	type row struct {
		Label, Kind, Query string
		Due, OnTime        int64
	}
	var r struct {
		Due, OnTime int64
		Rows        []row
		Suppliers   []row
		Reasons     []struct {
			Label, Kind, Query string
			Values             []float64
		}
	}
	if status := getJSON(t, client, base+"/api/v1/reports/delivery?from="+seedDay(-200), &r); status != 200 {
		t.Fatal(status)
	}
	var due, onTime, late int64
	for _, w := range r.Rows {
		due += w.Due
		onTime += w.OnTime
	}
	for _, reason := range r.Reasons {
		late += int64(reason.Values[0])
	}
	if due != r.Due || onTime != r.OnTime || late != r.Due-r.OnTime || due == 0 || late == 0 {
		t.Errorf("due %d of %d, on time %d of %d, late %d", due, r.Due, onTime, r.OnTime, late)
	}
	if len(r.Suppliers) == 0 {
		t.Error("no supplier in the ranking")
	}
	for _, x := range append(r.Rows, r.Suppliers...) {
		var l listAnswer
		if status := getJSON(t, client, base+"/api/v1/"+x.Kind+"?"+x.Query, &l); status != 200 || int64(l.Total) != x.Due {
			t.Errorf("%s: %d due, its list %d (%d)", x.Label, x.Due, l.Total, status)
		}
	}
}

// The receivables report is the open customer invoices, the finance tile is its overdue part, and
// the credit exposure reads the same rows.
func TestReportReceivablesEqualsOpenInvoices(t *testing.T) {
	s, base := listServer(t)
	client := clientFor(t, base, "priya", "harbor")
	var r struct {
		Total, Overdue int64
		Buckets        []int64
		Rows           []struct {
			Customer, Query string
			Invoices        int64
			Total, Overdue  int64
			Buckets         []int64
		}
	}
	if status := getJSON(t, client, base+"/api/v1/reports/receivables", &r); status != 200 || r.Total == 0 {
		t.Fatal(status, r.Total)
	}
	var direct, buckets, rows int64
	if e := s.db.QueryRow(`SELECT ` + openNOKSum + ` FROM records WHERE org='harbor' AND ` + openReceivableSQL).Scan(&direct); e != nil {
		t.Fatal(e)
	}
	for _, b := range r.Buckets {
		buckets += b
	}
	for _, x := range r.Rows {
		rows += x.Total
		var l listAnswer
		if status := getJSON(t, client, base+"/api/v1/invoices?"+x.Query, &l); status != 200 || int64(l.Total) != x.Invoices {
			t.Errorf("%s: %d invoices, its list %d (%d)", x.Customer, x.Invoices, l.Total, status)
		}
		open, e := openReceivables(s.db, "harbor", x.Customer)
		if e != nil {
			t.Fatal(e)
		}
		var sum int64
		for _, i := range open {
			sum += i.Open
		}
		if sum != x.Total {
			t.Errorf("%s owes %d in the report and %d in the exposure", x.Customer, x.Total, sum)
		}
	}
	if direct != r.Total || buckets != r.Total || rows != r.Total {
		t.Errorf("invoices %d, headline %d, buckets %d, rows %d", direct, r.Total, buckets, rows)
	}
	var tile tileReply
	if status := getJSON(t, client, base+"/api/v1/dashboard/receivables-late", &tile); status != 200 || *tile.Value != r.Overdue {
		t.Errorf("the tile says %v, the report %d", tile.Value, r.Overdue)
	}
	csv := httpCall(t, client, "GET", base+"/api/v1/reports/receivables.csv", nil)
	if text := bodyText(t, csv); csv.StatusCode != 200 || strings.Count(text, "\n") != len(r.Rows)+1 {
		t.Errorf("the export: %d %s", csv.StatusCode, text)
	}
}

// Who may read which report; a bad period or group is refused.
func TestReportPermissions(t *testing.T) {
	_, base := listServer(t)
	for _, p := range personas {
		if p.ID == "kai" || p.Org == "cove" {
			continue
		}
		a := Actor{Role: p.Role}
		client := clientFor(t, base, p.ID, "harbor")
		for _, name := range []string{"sales", "delivery", "receivables", "receivables.csv"} {
			want := 200
			if !can(a, "reports.read") || (strings.HasPrefix(name, "receivables") && !can(a, "finance.read")) {
				want = 403
			}
			if got := getJSON(t, client, base+"/api/v1/reports/"+name, nil); got != want {
				t.Errorf("%s: %s answers %d, want %d", p.Role, name, got, want)
			}
		}
	}
	client := clientFor(t, base, "morgan", "harbor")
	for path, want := range map[string]int{"nothing": 404, "sales?from=soon": 422, "sales?from=2026-02-01&to=2026-01-01": 422, "sales?group=colour": 422, "delivery?from=1990-01-01": 422} {
		if got := getJSON(t, client, base+"/api/v1/reports/"+path, nil); got != want {
			t.Errorf("%s answers %d, want %d", path, got, want)
		}
	}
}
