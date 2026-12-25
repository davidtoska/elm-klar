package main

import (
	"encoding/csv"
	"encoding/json"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

type listAnswer struct {
	Items    []map[string]any  `json:"items"`
	Total    int               `json:"total"`
	Page     int               `json:"page"`
	PageSize int               `json:"pageSize"`
	Offset   *int              `json:"offset"`
	Limit    *int              `json:"limit"`
	Sum      *int64            `json:"sum"`
	Fields   map[string]string `json:"fields"`
	Code     string            `json:"code"`
}

func listServer(t *testing.T) (*Store, string) {
	t.Helper()
	s, _ := testStore(t)
	server := serve(newServer(s, "../public", true))
	t.Cleanup(server.Close)
	return s, server.URL
}

func getList(t *testing.T, base, who, path string) (int, listAnswer) {
	t.Helper()
	client := clientFor(t, base, who, "harbor")
	response := httpCall(t, client, "GET", base+"/api/v1/"+path, nil)
	defer response.Body.Close()
	var out listAnswer
	_ = json.NewDecoder(response.Body).Decode(&out)
	return response.StatusCode, out
}

func ids(items []map[string]any, key string) []string {
	out := []string{}
	for _, i := range items {
		out = append(out, i[key].(string))
	}
	return out
}

func TestListContractOrders(t *testing.T) {
	s, base := listServer(t)
	var want int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders'`).Scan(&want)
	status, first := getList(t, base, "morgan", "orders?pageSize=10&sort=amount&dir=desc")
	if status != 200 || first.Total != want || first.Page != 1 || first.PageSize != 10 || len(first.Items) != min(10, want) {
		t.Fatalf("page 1: %d total %d (want %d) page %d size %d items %d", status, first.Total, want, first.Page, first.PageSize, len(first.Items))
	}
	for _, key := range []string{"id", "number", "title", "status", "date", "amount", "currency", "owner", "customer", "flags", "revision", "updated"} {
		if _, ok := first.Items[0][key]; !ok {
			t.Fatalf("a row has no %s: %v", key, first.Items[0])
		}
	}
	_, second := getList(t, base, "morgan", "orders?pageSize=10&sort=amount&dir=desc&page=2")
	seen := map[string]bool{}
	for _, id := range ids(first.Items, "id") {
		seen[id] = true
	}
	for _, id := range ids(second.Items, "id") {
		if seen[id] {
			t.Fatalf("%s is on both pages", id)
		}
	}
	// A filter and the state flag narrow the total to what SQL counts.
	var late int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND instr(flags,' exc:shortage ')>0`).Scan(&late)
	_, flagged := getList(t, base, "morgan", "orders?flag=exc:shortage&pageSize=100")
	if flagged.Total != late || len(flagged.Items) != late {
		t.Fatalf("shortage flag: %d rows, %d total, SQL %d", len(flagged.Items), flagged.Total, late)
	}
	_, byDate := getList(t, base, "morgan", "orders?from=2026-10-01&to=2026-10-31&pageSize=100")
	for _, i := range byDate.Items {
		if d := i["date"].(string); d < "2026-10-01" || d > "2026-10-31" {
			t.Fatalf("date %s outside the range", d)
		}
	}
	// Every typed list answers page 1 with the contract (50 rows when the request names no pageSize).
	taylor := actor("taylor")
	paths := []string{"stock-levels", "batches", "audit"}
	for _, kind := range resourceKinds {
		if p := readPermission(kind); p == "" || can(taylor, p) {
			paths = append(paths, kind)
		}
	}
	for _, path := range paths {
		status, page := getList(t, base, "taylor", path)
		if status != 200 || page.Items == nil || page.Page != 1 || page.PageSize != 50 || len(page.Items) > 50 || page.Total < len(page.Items) {
			t.Errorf("%s: %d items %d total %d page %d/%d", path, status, len(page.Items), page.Total, page.Page, page.PageSize)
		}
	}
	// The scrolling list answers blocks, not pages.
	status, block := getList(t, base, "taylor", "movements?limit=5")
	if status != 200 || block.Offset == nil || *block.Offset != 0 || block.Limit == nil || *block.Limit != 5 || len(block.Items) != 5 || block.Sum == nil || block.Page != 0 {
		t.Fatalf("movements block: %d %+v", status, block)
	}
}

func TestListRejectsUnknownSortAndFilter(t *testing.T) {
	_, base := listServer(t)
	for _, c := range []struct{ path, field string }{
		{"orders?sort=nope", "sort"},
		{"orders?dir=up", "dir"},
		{"orders?colour=red", "colour"},
		{"orders?from=2026-13-40", "from"},
		{"orders?pageSize=500", "pageSize"},
		{"orders?page=0", "page"},
		{"orders?late=maybe", "late"},
		{"orders?overdue=true", "overdue"},
		{"orders?offset=5", "offset"},
		{"movements?page=2", "page"},
		{"movements?limit=500", "limit"},
		{"audit?sort=password", "sort"},
	} {
		status, out := getList(t, base, "taylor", c.path)
		if status != 422 || out.Code != "validation" || out.Fields[c.field] == "" {
			t.Errorf("%s: %d %s %v", c.path, status, out.Code, out.Fields)
		}
	}
}

func TestListInjection(t *testing.T) {
	s, base := listServer(t)
	var before int
	_ = s.db.QueryRow(`SELECT count(*) FROM records`).Scan(&before)
	for _, path := range []string{
		"orders?sort=" + url.QueryEscape("id;DROP TABLE users"),
		"orders?dir=" + url.QueryEscape("asc;DROP TABLE records"),
		"orders?status=" + url.QueryEscape("a' OR '1'='1"),
		"orders?owner=" + url.QueryEscape("x') OR 1=1 --"),
	} {
		status, out := getList(t, base, "taylor", path)
		if !(status == 422 || (status == 200 && out.Total == 0)) {
			t.Errorf("%s: %d, %d rows", path, status, out.Total)
		}
	}
	status, out := getList(t, base, "taylor", "orders?q="+url.QueryEscape("%' OR 1=1 --"))
	if status != 200 || out.Total != 0 {
		t.Errorf("search injection: %d, %d rows", status, out.Total)
	}
	var after int
	if e := s.db.QueryRow(`SELECT count(*) FROM records`).Scan(&after); e != nil || after != before {
		t.Fatalf("records changed: %d to %d %v", before, after, e)
	}
	if e := s.db.QueryRow(`SELECT count(*) FROM memberships`).Scan(&after); e != nil {
		t.Fatal(e)
	}
}

func TestListScopeCustomerSeesOwnOnly(t *testing.T) {
	s, base := listServer(t)
	status, out := getList(t, base, "riley", "requests?pageSize=100")
	if status != 200 || out.Total != 1 {
		t.Fatalf("requests: %d total %d", status, out.Total)
	}
	for _, i := range out.Items {
		if i["customer"] != "harbor-customer-beacon" {
			t.Fatalf("another customer's request: %v", i)
		}
	}
	if status, _ = getList(t, base, "riley", "purchases"); status != 403 {
		t.Fatalf("purchases: %d", status)
	}
	if status, _ = getList(t, base, "riley", "stock-levels"); status != 403 {
		t.Fatalf("stock-levels: %d", status)
	}
	if status, _ = getList(t, base, "riley", "audit"); status != 403 {
		t.Fatalf("audit: %d", status)
	}
	var all int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='requests'`).Scan(&all)
	if out.Total >= all {
		t.Fatalf("customer sees %d of %d requests", out.Total, all)
	}
}

func TestSearchColumn(t *testing.T) {
	s, base := listServer(t)
	var number, title string
	if e := s.db.QueryRow(`SELECT number,title FROM records WHERE org='harbor' AND kind='orders' AND number!='' LIMIT 1`).Scan(&number, &title); e != nil {
		t.Fatal(e)
	}
	_, out := getList(t, base, "taylor", "orders?q="+url.QueryEscape(number))
	found := false
	for _, i := range out.Items {
		found = found || i["number"] == number
	}
	if !found {
		t.Fatalf("%s not found by its number", number)
	}
	// % and _ are text, not wildcards.
	for _, q := range []string{"%", "_", `\`} {
		_, out = getList(t, base, "taylor", "orders?q="+url.QueryEscape(q))
		var n int
		_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND (instr(lower(title),?)>0 OR instr(lower(number),?)>0 OR instr(lower(id),?)>0 OR instr(search,?)>0)`, q, q, q, q).Scan(&n)
		if out.Total != n {
			t.Errorf("q=%q: %d rows, literal match %d", q, out.Total, n)
		}
	}
}

func TestLookupOptionsAndIds(t *testing.T) {
	_, base := listServer(t)
	client := clientFor(t, base, "morgan", "harbor")
	read := func(path string) (int, []map[string]any) {
		response := httpCall(t, client, "GET", base+"/api/v1/"+path, nil)
		defer response.Body.Close()
		var out struct{ Items []map[string]any }
		_ = json.NewDecoder(response.Body).Decode(&out)
		return response.StatusCode, out.Items
	}
	status, all := read("lookup/customers")
	if status != 200 || len(all) == 0 || len(all) > 25 {
		t.Fatalf("options: %d %d", status, len(all))
	}
	for _, key := range []string{"id", "label", "description"} {
		if all[0][key] == nil {
			t.Fatalf("an option has no %s: %v", key, all[0])
		}
	}
	_, beacon := read("lookup/customers?q=beacon")
	if len(beacon) == 0 {
		t.Fatal("beacon not found")
	}
	_, labelled := read("lookup/customers?ids=" + url.QueryEscape("harbor-customer-beacon,nothing-here"))
	if len(labelled) != 1 || labelled[0]["id"] != "harbor-customer-beacon" || labelled[0]["label"] == "" {
		t.Fatalf("ids: %v", labelled)
	}
	if status, _ = read("lookup/nothing"); status != 404 {
		t.Fatalf("unknown kind: %d", status)
	}
	if status, _ = read("lookup/customers?colour=red"); status != 422 {
		t.Fatalf("unknown parameter: %d", status)
	}
	// A customer reads only the options their own area holds.
	riley := clientFor(t, base, "riley", "harbor")
	response := httpCall(t, riley, "GET", base+"/api/v1/lookup/purchases", nil)
	response.Body.Close()
	if response.StatusCode != 200 {
		// purchases need supply.read, which a customer lacks
		if response.StatusCode != 403 {
			t.Fatalf("customer lookup of purchases: %d", response.StatusCode)
		}
	} else {
		t.Fatal("a customer reads purchase options")
	}
}

func TestExportMatchesTotalAndGuardsFormulas(t *testing.T) {
	s, base := listServer(t)
	hot := Record{Org: "harbor", Kind: "customers", Title: "=SUM(A1) customer", Status: "active", CreatedBy: "test", Data: Object{}}
	if e := insertRecord(s.db, &hot); e != nil {
		t.Fatal(e)
	}
	client := clientFor(t, base, "morgan", "harbor")
	fetch := func(path string) (string, [][]string) {
		response := httpCall(t, client, "GET", base+"/api/v1/"+path, nil)
		body := bodyText(t, response)
		if response.StatusCode != 200 {
			t.Fatalf("%s: %d %s", path, response.StatusCode, body)
		}
		if ct := response.Header.Get("Content-Type"); ct != "text/csv; charset=utf-8" || !strings.Contains(response.Header.Get("Content-Disposition"), "harbor-") {
			t.Fatalf("headers %q %q", ct, response.Header.Get("Content-Disposition"))
		}
		if !strings.HasPrefix(body, "\xef\xbb\xbf") {
			t.Fatal("no byte order mark")
		}
		rows, e := csv.NewReader(strings.NewReader(strings.TrimPrefix(body, "\xef\xbb\xbf"))).ReadAll()
		if e != nil {
			t.Fatal(e)
		}
		return body, rows
	}
	query := "status=" + url.QueryEscape("closed,confirmed")
	_, list := getList(t, base, "morgan", "orders?pageSize=100&"+query)
	_, rows := fetch("orders/export.csv?" + query)
	if len(rows)-1 != list.Total || list.Total == 0 {
		t.Fatalf("export has %d rows, list total %d", len(rows)-1, list.Total)
	}
	_, rows = fetch("customers/export.csv?q=" + url.QueryEscape("SUM(A1)"))
	if len(rows) != 2 || rows[1][1] != "'=SUM(A1) customer" {
		t.Fatalf("formula guard: %v", rows)
	}
	var audited int
	_ = s.db.QueryRow(`SELECT count(*) FROM klar_audit WHERE action='export.csv' AND json_extract(detail,'$.actor')='morgan'`).Scan(&audited)
	if audited != 2 {
		t.Fatalf("%d export audit rows", audited)
	}
	// The ledger and the norwegian header.
	taylor := clientFor(t, base, "taylor", "harbor")
	request := httpCall(t, taylor, "GET", base+"/api/v1/movements/export.csv?kind=receipt", nil)
	body := bodyText(t, request)
	_, block := getList(t, base, "taylor", "movements?kind=receipt&limit=1")
	if got := strings.Count(body, "\n") - 1; got != block.Total {
		t.Fatalf("movements export %d rows, total %d", got, block.Total)
	}
	if status, _ := getList(t, base, "morgan", "audit/export.csv"); status != 403 {
		t.Fatalf("audit export for sales: %d", status)
	}
	if status, _ := getList(t, base, "morgan", "orders/export.csv?sort=nope"); status != 422 {
		t.Fatalf("export with a bad sort: %d", status)
	}
	if got := safeCSV("\tx"); got != "'\tx" {
		t.Fatalf("tab not guarded: %q", got)
	}
}

func TestLedgerBlocksAreStable(t *testing.T) {
	s, base := listServer(t)
	read := func(offset int) listAnswer {
		_, out := getList(t, base, "taylor", "movements?"+scrollParams.Offset+"="+strconv.Itoa(offset)+"&"+scrollParams.Limit+"=20")
		return out
	}
	a := read(0)
	// The ticker writes between the two reads: the order is by time, newest first, so a new row
	// goes in front and the next block must not repeat a row of the first.
	_, e := s.db.Exec(`INSERT INTO movements(org,batch,product,warehouse,record,kind,quantity,unit_cost,reason,actor,at) VALUES('harbor','b','p','w','r','adjustment',1,0,'tick','x',?)`, time.Now().UTC().Add(time.Hour).Format(time.RFC3339))
	if e != nil {
		t.Fatal(e)
	}
	b := read(len(a.Items) + 1)
	seen := map[float64]bool{}
	for _, i := range a.Items {
		seen[i["id"].(float64)] = true
	}
	for _, i := range b.Items {
		if seen[i["id"].(float64)] {
			t.Fatalf("row %v is in both blocks", i["id"])
		}
	}
}

func httpGetBody(t *testing.T, base, who, path string) (int, string) {
	t.Helper()
	client := clientFor(t, base, who, "harbor")
	response := httpCall(t, client, "GET", base+"/api/v1/"+path, nil)
	defer response.Body.Close()
	var sb strings.Builder
	buf := make([]byte, 4096)
	for {
		n, e := response.Body.Read(buf)
		sb.Write(buf[:n])
		if e != nil {
			break
		}
	}
	return response.StatusCode, sb.String()
}

// TestStockListsScopedToWarehouses: sam (Oslo, Drammen) and ingrid (Bergen) never see another
// warehouse's rows in stock levels, batches, movements or their exports; a manager sees all.
func TestStockListsScopedToWarehouses(t *testing.T) {
	s, base := listServer(t)
	own := map[string][]string{"sam": {"harbor-warehouse-0", "harbor-warehouse-3"}, "ingrid": {"harbor-warehouse-1"}}
	for _, list := range []string{"stock-levels", "batches", "movements"} {
		size := "?pageSize=100"
		if list == "movements" {
			size = "?limit=100"
		}
		_, all := getList(t, base, "taylor", list+size)
		if all.Total == 0 {
			t.Fatalf("%s: the seed has no rows", list)
		}
		for who, warehouses := range own {
			status, out := getList(t, base, who, list+size)
			if status != 200 || out.Total == 0 || out.Total >= all.Total {
				t.Fatalf("%s %s: status %d total %d of %d", list, who, status, out.Total, all.Total)
			}
			for _, i := range out.Items {
				if !contains(warehouses, i["warehouse"].(string)) {
					t.Fatalf("%s %s sees another warehouse: %v", list, who, i)
				}
			}
		}
	}
	for _, list := range []string{"stock-levels", "movements"} {
		for who, warehouses := range own {
			status, body := httpGetBody(t, base, who, list+"/export.csv")
			if status != 200 {
				t.Fatalf("%s export %s: %d", list, who, status)
			}
			rows, e := csv.NewReader(strings.NewReader(strings.TrimPrefix(body, "\xef\xbb\xbf"))).ReadAll()
			if e != nil || len(rows) < 2 {
				t.Fatalf("%s export %s: %v rows %d", list, who, e, len(rows))
			}
			names := []string{}
			for _, id := range warehouses {
				names = append(names, text(record(t, s, id).Title, "").En)
			}
			for _, row := range rows[1:] {
				column := 3
				if list == "movements" {
					column = 5
				}
				if !contains(names, row[column]) {
					t.Fatalf("%s export %s has another warehouse: %v", list, who, row)
				}
			}
		}
	}
}
