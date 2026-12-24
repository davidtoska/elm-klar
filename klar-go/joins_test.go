package klar

import (
	"database/sql"
	"fmt"
	"net/url"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// A list with its display joins in Joins answers the very rows and total of the same list
// with them in From.
func TestListJoins(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	if _, err := app.DB().Exec(`CREATE TABLE owners(id INTEGER PRIMARY KEY, name TEXT NOT NULL);
INSERT INTO owners VALUES(1,'Ada'),(2,'Bo');
CREATE TABLE jobs(id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL, owner_id INTEGER, status TEXT NOT NULL, points INTEGER NOT NULL);
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<120)
INSERT INTO jobs SELECT i, 1+i%2, CASE WHEN i%3=0 THEN NULL ELSE i%3 END, CASE WHEN i%4=0 THEN 'closed' ELSE 'open' END, i%5 FROM n;`); err != nil {
		t.Fatal(err)
	}
	list := func(c *Ctx[*person], split bool) *List {
		l := &List{
			Columns: "j.id, t.name, COALESCE(o.name,'-'), j.points",
			From:    "(SELECT * FROM jobs WHERE points<>? AND id>?) j", FromArgs: []any{4, 2},
			Joins:  "JOIN tenants t ON t.id=j.tenant_id LEFT JOIN owners o ON o.id=j.owner_id",
			Tenant: "j.tenant_id", Sorts: map[string]string{"points": "j.points", "status": "j.status, j.points"}, Sort: "points", Desc: true, Key: "j.id",
		}
		l.Where("j.status=? OR j.id<?", "open", 9)
		if !split {
			l.From, l.Joins = l.From+" "+l.Joins, ""
		}
		return l
	}
	scan := func(rows *sql.Rows) (string, error) {
		var id, points int
		var tenant, owner string
		err := rows.Scan(&id, &tenant, &owner, &points)
		return fmt.Sprint(id, tenant, owner, points), err
	}
	app.Route("GET /api/jobs", "thing.read", func(c *Ctx[*person]) (any, error) {
		l := list(c, c.Param("split") == "true")
		if c.Param("all") != "" {
			var out []string
			total, err := c.All(l, 11, func(rows *sql.Rows) error {
				s, err := scan(rows)
				out = append(out, s)
				return err
			})
			return map[string]any{"total": total, "items": out}, err
		}
		return c.Page(l, func(rows *sql.Rows) (any, error) { return scan(rows) })
	})
	h.signIn("kari@example.com")
	rows := 0
	for _, q := range []string{"", "page=2&pageSize=7", "page=5&pageSize=7", "page=6&pageSize=7", "page=99", "dir=asc&pageSize=13", "sort=status&page=2&pageSize=9", "all=1", "all=1&sort=status&dir=asc"} {
		a, b := h.call("GET", "/api/jobs?"+q, ""), h.call("GET", "/api/jobs?split=true&"+q, "")
		if a.status != 200 || a.body != b.body {
			t.Fatalf("%q:\nin From  %s\nin Joins %s", q, a.body, b.body)
		}
		rows += len(items(t, b))
		if strings.Contains(b.body, "Vestkyst") {
			t.Fatalf("another tenant's row: %s", b.body)
		}
	}
	if rows < 60 {
		t.Fatalf("only %d rows compared", rows)
	}

	// Mistakes of the program are a 500, not wrong rows.
	bad := map[string]func(*List){
		"no key":  func(l *List) { l.Key = "" },
		"dropped": func(l *List) { l.Joins = strings.Replace(l.Joins, "LEFT JOIN", "JOIN", 1) },
		"doubled": func(l *List) { l.Joins += " JOIN owners x" },
	}
	app.Route("GET /api/bad", "thing.read", func(c *Ctx[*person]) (any, error) {
		l := list(c, true)
		bad[c.Param("how")](l)
		_, err := c.Page(l, func(rows *sql.Rows) (any, error) { return scan(rows) })
		return err.Error(), nil
	})
	for how, want := range map[string]string{"no key": "needs List.Key", "dropped": "List.Joins turned", "doubled": "List.Joins turned"} {
		if a := h.call("GET", "/api/bad?how="+url.QueryEscape(how), ""); !strings.Contains(a.body, want) {
			t.Errorf("%s: %d %s", how, a.status, a.body)
		}
	}
}

// With Joins the page is chosen from From alone. A sort that names a column of Joins or an
// alias of Columns is an error, never rows picked by another rule.
func TestListJoinsSortsByFrom(t *testing.T) {
	h := newHarness(t)
	if _, err := h.app.DB().Exec(`CREATE TABLE cust(id INTEGER PRIMARY KEY, name TEXT);
CREATE TABLE ord(id INTEGER PRIMARY KEY, cust INTEGER, n INTEGER);
WITH RECURSIVE i(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM i WHERE i<60) INSERT INTO cust SELECT i, 'c'||(100-i) FROM i;
INSERT INTO ord SELECT id, 1+id%50, id%7 FROM cust;`); err != nil {
		t.Fatal(err)
	}
	h.app.Route("GET /api/ord", SignedIn, func(c *Ctx[*user]) (any, error) {
		// n is an alias of Columns and a column of ord: the column decides.
		l := List{Columns: "o.id, 100-o.n AS n, c.name AS label, o.id%10 AS total", From: "ord o", Joins: "JOIN cust c ON c.id=o.cust", Key: "o.id",
			Sorts: map[string]string{"joined": "c.name", "bare": "name", "alias": "total", "inside": "abs(total)", "n": "n", "column": "o.n"}}
		p, err := c.Page(&l, func(rows *sql.Rows) (any, error) {
			var id, n, total int
			var label string
			return &id, rows.Scan(&id, &n, &label, &total)
		})
		if err != nil {
			return err.Error(), nil
		}
		return p, nil
	})
	h.signIn("carl@example.com")
	for sort, column := range map[string]string{"joined": "c.name", "bare": "name", "alias": "total", "inside": "total"} {
		if a := h.call("GET", "/api/ord?sort="+sort, ""); !strings.Contains(a.body, "no such column: "+column) {
			t.Errorf("%s: %s", sort, a.body)
		}
	}
	a, b := h.call("GET", "/api/ord?sort=n&page=2&pageSize=20", ""), h.call("GET", "/api/ord?sort=column&page=2&pageSize=20", "")
	if len(items(t, a)) != 20 || a.body != b.body {
		t.Errorf("sort by n: %s\nby o.n:    %s", a.body, b.body)
	}
}

func TestListSortIsAKey(t *testing.T) {
	h := newHarness(t)
	sorts := map[string]string{"at": "number", "customer": "customer"}
	h.app.Route("GET /api/sorted", SignedIn, func(c *Ctx[*user]) (any, error) {
		l := List{Columns: "id,number,customer,status", From: "orders", Sorts: sorts, Sort: c.R.Header.Get("X-Sort"), Key: "id"}
		_, err := c.Page(&l, scanOrder)
		return fmt.Sprint(err), nil
	})
	h.signIn("carl@example.com")
	for sort, want := range map[string]string{
		"":         "<nil>",
		"customer": "<nil>",
		"-at":      `klar: List.Sort is "-at", which is no key of List.Sorts (at, customer); a descending default is List.Desc`,
	} {
		for _, q := range []string{"", "?sort=customer"} { // whatever the request asks
			var got string
			a := h.call("GET", "/api/sorted"+q, "", "X-Sort", sort)
			got = strings.NewReplacer(`\u003c`, "<", `\u003e`, ">", `\"`, `"`).Replace(strings.Trim(strings.TrimSpace(a.body), `"`))
			if got != want {
				t.Errorf("%q%s: %s", sort, q, got)
			}
		}
	}
}

// BenchmarkListLatePage is the last page of 100 000 rows, its two display joins in From and
// in Joins.
func BenchmarkListLatePage(b *testing.B) {
	app, err := Open(Config[*user]{
		Name: "b", Database: filepath.Join(b.TempDir(), "b.sqlite"), Migrations: testMigrations, Now: time.Now,
		LoadUser:    func(DB, int64) (*user, error) { return nil, sql.ErrNoRows },
		Credentials: func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
		Session:     func(*Ctx[*user]) (any, error) { return nil, nil },
	})
	if err != nil {
		b.Fatal(err)
	}
	defer app.Close()
	if _, err = app.DB().Exec(`CREATE TABLE people(id INTEGER PRIMARY KEY, name TEXT); CREATE TABLE sites(id INTEGER PRIMARY KEY, name TEXT);
CREATE TABLE log(id INTEGER PRIMARY KEY, at INTEGER, person INTEGER, site INTEGER, text TEXT); CREATE INDEX log_at ON log(at);
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<5000) INSERT INTO people SELECT i,'Person '||i FROM n;
INSERT INTO sites SELECT id,'Site '||id FROM people WHERE id<200;
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<100000) INSERT INTO log SELECT i,i/3,1+i%5000,1+i%199,hex(randomblob(80)) FROM n;`); err != nil {
		b.Fatal(err)
	}
	const joins = "JOIN people p ON p.id=l.person LEFT JOIN sites s ON s.id=l.site"
	for name, l := range map[string]List{
		"From":  {From: "log l " + joins},
		"Joins": {From: "log l", Joins: joins},
	} {
		l.Columns, l.Sorts, l.Sort, l.Key = "l.id,l.text,p.name,s.name", map[string]string{"at": "l.at"}, "at", "l.id"
		b.Run(name, func(b *testing.B) {
			for b.Loop() {
				if err := app.Run(Job{}, func(c *Ctx[*user]) (any, error) {
					c = c.WithQuery(url.Values{"page": {"4000"}})
					p, err := c.Page(&l, func(rows *sql.Rows) (any, error) {
						var id int
						var a, b, s string
						return id, rows.Scan(&id, &a, &b, &s)
					})
					if err == nil && len(p.Items.([]any)) != 25 {
						return nil, fmt.Errorf("%d rows", len(p.Items.([]any)))
					}
					return nil, err
				}); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}
