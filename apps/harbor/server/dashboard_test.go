package main

import (
	"encoding/json"
	"net/http"
	"testing"
	"time"
)

// getJSON reads one address as a signed-in client.
func getJSON(t *testing.T, client *http.Client, url string, out any) int {
	t.Helper()
	response := httpCall(t, client, "GET", url, nil)
	defer response.Body.Close()
	if response.StatusCode == 200 && out != nil {
		if e := json.NewDecoder(response.Body).Decode(out); e != nil {
			t.Fatalf("%s: %v", url, e)
		}
	}
	return response.StatusCode
}

// atSeedDay sets the clock to the morning of the first working day of the seeded company.
func atSeedDay(t *testing.T) {
	t.Helper()
	saved, moment := clock, workday(seedToday, 0).Add(9*time.Hour)
	clock = func() time.Time { return moment }
	t.Cleanup(func() { clock = saved })
}

type tileReply struct {
	ID, Kind, Query, Unit string
	Total                 int64
	Value, Previous       *int64
}

type chartReply struct {
	ID, Unit string
	Series   []string
	Total    int64
	Points   []struct {
		Label, Kind, Query string
		Values             []*float64
	}
}

var internalRoles = map[string]string{"sales": "morgan", "commercial": "noor", "warehouse": "sam", "procurement": "lin", "finance": "priya", "planner": "alex", "quality": "jamie", "manager": "taylor", "auditor": "ellis", "admin": "drew"}

// Every tile of every role opens a list whose total is the tile's; every bar that opens a list of
// orders counts exactly the orders of that list.
func TestDashboardTilesMatchLists(t *testing.T) {
	atSeedDay(t)
	_, base := listServer(t)
	api := base + "/api/v1/"
	nonzero := 0
	for role, who := range internalRoles {
		client := clientFor(t, base, who, "harbor")
		var row struct{ Tiles, Charts []string }
		if status := getJSON(t, client, api+"dashboard", &row); status != 200 {
			t.Fatalf("%s: dashboard %d", role, status)
		}
		for _, id := range row.Tiles {
			var tile tileReply
			if status := getJSON(t, client, api+"dashboard/"+id, &tile); status != 200 {
				t.Fatalf("%s: tile %s %d", role, id, status)
			}
			var list listAnswer
			if status := getJSON(t, client, api+tile.Kind+"?"+tile.Query, &list); status != 200 {
				t.Fatalf("%s: tile %s opens %s?%s: %d", role, id, tile.Kind, tile.Query, status)
			}
			if int64(list.Total) != tile.Total {
				t.Errorf("%s: tile %s says %d, its list %d", role, id, tile.Total, list.Total)
			}
			if tile.Total > 0 {
				nonzero++
				if tile.Value == nil {
					t.Errorf("%s: tile %s has rows and no value", role, id)
				}
			}
			if tile.Unit == "count" && (tile.Value == nil || *tile.Value != tile.Total) {
				t.Errorf("%s: tile %s counts %v of %d", role, id, tile.Value, tile.Total)
			}
			t.Logf("%s/%s: %d", role, id, tile.Total)
		}
		for _, id := range row.Charts {
			var c chartReply
			if status := getJSON(t, client, api+"dashboard-charts/"+id, &c); status != 200 {
				t.Fatalf("%s: chart %s %d", role, id, status)
			}
			if len(c.Series) == 0 {
				t.Errorf("chart %s has no series", id)
			}
			sum := 0.0
			for _, p := range c.Points {
				if len(p.Values) != len(c.Series) {
					t.Fatalf("chart %s: %d values for %d series", id, len(p.Values), len(c.Series))
				}
				for _, v := range p.Values {
					if v != nil {
						sum += *v
					}
				}
				if p.Kind != "" {
					var list listAnswer
					if status := getJSON(t, client, api+p.Kind+"?"+p.Query, &list); status != 200 {
						t.Fatalf("chart %s: a bar opens %s?%s: %d", id, p.Kind, p.Query, status)
					}
					if c.Unit == "count" && float64(list.Total) != *p.Values[0] {
						t.Errorf("chart %s: the bar %s says %v, its list %d", id, p.Label, *p.Values[0], list.Total)
					}
				}
			}
			t.Logf("%s/%s: %d points, sum %.0f", role, id, len(c.Points), sum)
		}
	}
	if nonzero < 20 {
		t.Errorf("only %d tiles have something to show in the seed", nonzero)
	}
}

// Each role has at least four tiles and two charts, reads only its own, and an external role none.
func TestDashboardTilesByRole(t *testing.T) {
	_, base := listServer(t)
	for role := range internalRoles {
		b := boards[role]
		if len(b.Tiles) < 4 || len(b.Charts) < 2 {
			t.Errorf("%s: %d tiles and %d charts", role, len(b.Tiles), len(b.Charts))
		}
		for _, id := range b.Tiles {
			if permission := readPermission(tiles[id].kind); permission != "" && !can(Actor{Role: role}, permission) {
				t.Errorf("%s: the tile %s opens a list the role may not read (%s)", role, id, permission)
			}
		}
	}
	for _, role := range []string{"sales", "finance", "admin"} {
		client := clientFor(t, base, internalRoles[role], "harbor")
		for id := range tiles {
			want := 403
			if contains(boards[role].Tiles, id) {
				want = 200
			}
			if got := getJSON(t, client, base+"/api/v1/dashboard/"+id, nil); got != want {
				t.Errorf("%s: tile %s answers %d, want %d", role, id, got, want)
			}
		}
		for id := range charts {
			want := 403
			if contains(boards[role].Charts, id) {
				want = 200
			}
			if got := getJSON(t, client, base+"/api/v1/dashboard-charts/"+id, nil); got != want {
				t.Errorf("%s: chart %s answers %d, want %d", role, id, got, want)
			}
		}
		if got := getJSON(t, client, base+"/api/v1/dashboard/none", nil); got != 404 {
			t.Errorf("an unknown tile answers %d", got)
		}
	}
	for _, who := range []string{"riley", "casey"} {
		client := clientFor(t, base, who, "harbor")
		for _, path := range []string{"dashboard", "dashboard/open-orders", "dashboard-charts/late-reasons"} {
			if got := getJSON(t, client, base+"/api/v1/"+path, nil); got != 403 {
				t.Errorf("%s: %s answers %d", who, path, got)
			}
		}
	}
}

// An order is at risk when it is open and has an exception, is late, or has an uncovered line due
// within fourteen days; nothing else makes it one.
func TestAtRiskDefinition(t *testing.T) {
	s, _ := testStore(t)
	count := func(id string) int {
		l := recordList(actor("morgan"), "orders")
		if e := quickFilter(actor("morgan"), "orders")(l, []string{"at-risk"}); e != nil {
			t.Fatal(e)
		}
		l.Where("id=?", id)
		var n int
		if e := s.db.QueryRow(`SELECT count(*) FROM records`+l.whereSQL(), l.args...).Scan(&n); e != nil {
			t.Fatal(e)
		}
		return n
	}
	order := func(local, status, exception, due string, quantity, delivered int64) string {
		r := &Record{ID: "harbor-" + local, Org: "harbor", Kind: "orders", Title: local, Status: status, Customer: "harbor-customer-beacon", CreatedBy: "morgan",
			Data: Object{"currency": "NOK", "total": 100, "due": due, "exception": exception, "lines": []Object{{"id": "line-1", "product": "harbor-product-002", "quantity": quantity, "delivered": delivered, "price": 100, "due": due}}}}
		if e := insertRecord(s.db, r); e != nil {
			t.Fatal(e)
		}
		return r.ID
	}
	far, near := dayFrom(60), dayFrom(riskHorizon)
	for _, c := range []struct {
		local, status, exception, due string
		quantity, delivered           int64
		want                          int
		why                           string
	}{
		{"risk-far", "confirmed", "none", far, 5, 0, 0, "an uncovered line due in sixty days"},
		{"risk-near", "confirmed", "none", near, 5, 0, 1, "an uncovered line due on the last day of the horizon"},
		{"risk-covered", "fulfilling", "none", near, 5, 5, 0, "every unit delivered"},
		{"risk-exception", "confirmed", "supplier delay", far, 5, 0, 1, "an exception"},
		{"risk-hold", "on hold", "credit", far, 5, 5, 1, "a credit hold"},
		{"risk-late", "confirmed", "none", dayFrom(-1), 5, 5, 1, "the promised day has passed"},
		{"risk-draft", "draft", "none", dayFrom(-1), 5, 0, 0, "a draft"},
		{"risk-closed", "closed", "shortage", dayFrom(-9), 5, 5, 0, "a closed order"},
	} {
		if got := count(order(c.local, c.status, c.exception, c.due, c.quantity, c.delivered)); got != c.want {
			t.Errorf("%s: at risk %d, want %d", c.why, got, c.want)
		}
	}
}

// An order whose last goods arrive after the promised day keeps the reason.
func TestLateReasonIsKept(t *testing.T) {
	s, _ := testStore(t)
	saved := clock
	t.Cleanup(func() { clock = saved })
	order := Record{Org: "harbor", ID: "harbor-none", Kind: "orders", Data: Object{"due": dayFrom(3), "exception": "supplier delay", "lines": []Object{{"due": dayFrom(5)}}}}
	o := Operation{db: s.db, actor: actor("sam")}
	check := func(want string) {
		t.Helper()
		if got, e := o.lateReasonOf(order); got != want || e != nil {
			t.Fatalf("reason %q (%v), want %q", got, e, want)
		}
	}
	check("")
	at := clock().AddDate(0, 0, 5)
	clock = func() time.Time { return at }
	check("")
	at = at.AddDate(0, 0, 1)
	check("delay")
	order.Data["exception"] = "none"
	check("transport")
	order.Status, order.Data["lateReason"] = "closed", "transport"
	if flags := flagsFor(order); flags != " late:transport " {
		t.Fatalf("flags %q", flags)
	}
}

// Who signed in today is counted as soon as the sign-in is recorded.
func TestSignedInTodayTile(t *testing.T) {
	s, base := listServer(t)
	client := clientFor(t, base, "drew", "harbor")
	var tile tileReply
	if status := getJSON(t, client, base+"/api/v1/dashboard/members-today", &tile); status != 200 || tile.Total != 1 {
		var at string
		var user, member int64
		_ = s.db.QueryRow(`SELECT at,coalesce(user_id,0),(SELECT rowid FROM memberships WHERE org='harbor' AND actor='drew') FROM klar_audit WHERE action='auth.login' ORDER BY id DESC LIMIT 1`).Scan(&at, &user, &member)
		t.Fatalf("status %d, signed in today %d, want 1 (last sign-in %q by %d, drew is %d)", status, tile.Total, at, user, member)
	}
}
