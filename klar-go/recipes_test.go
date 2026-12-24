package klar

import (
	"context"
	"database/sql"
	"fmt"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// What doc.go tells an application to do with the parts, run as it is written there.

func TestAuditIn(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	app.Route("POST /api/tenants", "tenant.list", func(c *Ctx[*person]) (any, error) {
		res, err := c.DB.Exec(`INSERT INTO tenants(name) VALUES('Ny')`)
		if err != nil {
			return nil, err
		}
		id, _ := res.LastInsertId()
		if c.Param("bad") != "" {
			id = 0
		}
		c.Status = http.StatusCreated
		if err = c.AuditIn(id, "tenant.create", "tenant", id, "Ny created", []Change{{Field: "name", To: "Ny"}}); err != nil {
			return nil, err
		}
		return map[string]int64{"id": id, "tenant": c.Tenant()}, nil
	})
	h.signIn("ingrid@example.com")
	a := h.call("POST", "/api/tenants", "", "Idempotency-Key", "t1")
	a.expect(t, 201, "")
	if a.json["id"] != 4.0 || a.json["tenant"] != 0.0 {
		t.Fatalf("answer %s", a.body)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='tenant.create' AND tenant_id=4 AND user_id=1 AND user_name='Ingrid' AND entity='tenant' AND entity_id=4 AND idempotency_key='t1' AND detail='{"changes":[{"field":"name","from":null,"to":"Ny"}]}'`); n != 1 {
		t.Fatalf("rows in the new tenant's log: %d", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='request.write'`); n != 0 {
		t.Fatal("AuditIn did not count as the handler's row")
	}
	// No tenant is a mistake of the program, and the change leaves nothing.
	h.call("POST", "/api/tenants?bad=1", "", "Idempotency-Key", "t2").expect(t, 500, "internal")
	if n := h.count(`SELECT count(*) FROM tenants WHERE name='Ny'`); n != 1 {
		t.Fatalf("%d tenants", n)
	}
	// In a Run, outside every tenant and in another one.
	for _, own := range []int64{0, 1} {
		if err := app.Run(Job{Actor: "Billing", Tenant: own}, func(c *Ctx[*person]) (any, error) {
			if err := c.AuditIn(-1, "x", "", 0, "", nil); err == nil {
				t.Error("a negative tenant passed")
			}
			if err := c.AuditIn(2, "tenant.suspend", "tenant", 2, "Suspended", nil); err != nil {
				return nil, err
			}
			return nil, c.Audit("tenant.count", "", 0, "", nil)
		}); err != nil {
			t.Fatal(err)
		}
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='tenant.suspend' AND tenant_id=2 AND user_id IS NULL AND user_name='Billing'`); n != 2 {
		t.Fatalf("rows of the runs: %d", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='tenant.count' AND COALESCE(tenant_id,0) IN (0,1)`); n != 2 {
		t.Fatal("AuditIn moved the run to another tenant")
	}
	// An "auth." row about the user who signs in takes the place of auth.login, as Audit's does.
	app.Route("POST /api/enter", SignedIn, func(c *Ctx[*person]) (any, error) {
		if err := c.SignIn(2); err != nil {
			return nil, err
		}
		return nil, c.AuditIn(2, "auth.switch", "user", 2, "Switched", nil)
	})
	logins := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.login'`)
	h.call("POST", "/api/enter", "", "Idempotency-Key", "e1").expect(t, 200, "")
	if h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.login'`) != logins || h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.switch' AND tenant_id=2 AND user_id=2`) != 1 {
		t.Fatal("the sign-in has not exactly the handler's own row")
	}
}

type agent struct {
	ID         int64
	Name, Role string
	Actor      *agent
}

func (u *agent) Can(p string) bool { return p == "order.read" && u.Role != "none" }
func (u *agent) AuditName() string {
	if u.Actor != nil {
		return u.Actor.Name
	}
	return u.Name
}

func TestActingForSomeoneElse(t *testing.T) {
	h := &harness{t: t, now: time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)}
	PasswordRounds = 10
	load := func(db DB, id int64) (*agent, error) {
		u := &agent{}
		return u, db.QueryRow(`SELECT id,name,role FROM users WHERE id=?`, id).Scan(&u.ID, &u.Name, &u.Role)
	}
	mayChange := map[string]bool{"POST /api/session": true, "POST /api/leave": true}
	app, err := Open(Config[*agent]{
		Name: "orders", Database: filepath.Join(t.TempDir(), "a.sqlite"),
		Migrations: []Migration{testMigrations[0], {Version: 2, Name: "acting", SQL: `CREATE TABLE acting(user_id INTEGER PRIMARY KEY, as_id INTEGER NOT NULL, ends_at TEXT NOT NULL, locked INTEGER NOT NULL DEFAULT 0)`}},
		Now:        func() time.Time { return h.now },
		LoadUser:   load,
		Credentials: func(db DB, email string) (id int64, hash string, err error) {
			return id, hash, db.QueryRow(`SELECT id,password_hash FROM users WHERE email=?`, email).Scan(&id, &hash)
		},
		Session: func(c *Ctx[*agent]) (any, error) { return map[string]any{"name": c.User.Name}, nil },
		Tenant: func(c *Ctx[*agent], tenant int64) (int64, *agent, error) {
			var id, locked int64
			err := c.DB.QueryRow(`SELECT as_id,locked FROM acting WHERE user_id=? AND ends_at>?`, c.User.ID, c.Now().UTC().Format(time.RFC3339)).Scan(&id, &locked)
			if err == sql.ErrNoRows {
				return 0, c.User, nil
			}
			if err != nil {
				return 0, nil, err
			}
			if locked == 2 || locked == 1 && c.R.Method != "GET" && !mayChange[c.R.Pattern] {
				return 0, nil, c.Fail(403, "readOnly", "x", "x")
			}
			as, err := load(c.DB, id)
			if err != nil {
				return 0, nil, err
			}
			as.Actor = c.User
			return 0, as, nil
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { app.Close() })
	h.other = app
	for _, u := range [][]string{{"ada@example.com", "Ada", "none"}, {"kari@example.com", "Kari", "customer"}} {
		if _, err = app.DB().Exec(`INSERT INTO users(email,name,role,password_hash) VALUES(?,?,?,?)`, u[0], u[1], u[2], HashPassword("secret")); err != nil {
			t.Fatal(err)
		}
	}
	app.Route("POST /api/touch", "order.read", func(c *Ctx[*agent]) (any, error) {
		detail := map[string]any{"address": c.Session().Address}
		if c.User.Actor != nil {
			detail["onBehalfOf"] = c.User.ID
		}
		return nil, c.Audit("order.touch", "order", 1, "Touched", detail)
	})
	app.Route("POST /api/none", "nobody.may", func(c *Ctx[*agent]) (any, error) { return nil, nil })
	app.Route("POST /api/who", Anyone, func(c *Ctx[*agent]) (any, error) { return map[string]bool{"known": c.User != nil}, nil })
	app.Route("POST /api/leave", SignedIn, func(c *Ctx[*agent]) (any, error) {
		real := c.User
		if c.User.Actor != nil {
			real = c.User.Actor
		}
		if _, err := c.DB.Exec(`DELETE FROM acting WHERE user_id=?`, real.ID); err != nil {
			return nil, err
		}
		if err := c.Audit("support.end", "user", c.User.ID, "Ended", nil); err != nil {
			return nil, err
		}
		return nil, c.SignOut()
	})
	set := func(q string) {
		t.Helper()
		if _, err := app.DB().Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	h.signIn("ada@example.com")
	h.call("POST", "/api/touch", "", "Idempotency-Key", "1").expect(t, 403, "forbidden")
	set(`INSERT INTO acting(user_id,as_id,ends_at) VALUES(1,2,'2026-12-15T10:00:00Z')`)
	h.call("POST", "/api/touch", "", "Idempotency-Key", "2").expect(t, 200, "") // the customer's permission
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='order.touch' AND user_id=1 AND user_name='Ada' AND detail='{"address":"192.0.2.1","onBehalfOf":2}'`); n != 1 {
		t.Fatalf("the row of the real user: %d", n)
	}
	// The rule comes before the permission; what it lets through goes on as the customer.
	set(`UPDATE acting SET locked=1`)
	h.call("POST", "/api/none", "", "Idempotency-Key", "3").expect(t, 403, "readOnly")
	if a := h.call("GET", "/api/session", ""); a.json["name"] != "Kari" {
		t.Fatalf("GET /api/session: %s", a.body)
	}
	// Signing out and in again works under the rule, and so does the route that ends the acting.
	h.call("DELETE", "/api/session", "", "Idempotency-Key", "4").expect(t, 204, "")
	h.signIn("ada@example.com")
	h.call("POST", "/api/leave", "", "Idempotency-Key", "5").expect(t, 200, "")
	if h.cookie != nil || h.count(`SELECT count(*) FROM klar_sessions`) != 0 || h.count(`SELECT count(*) FROM acting`) != 0 {
		t.Fatal("the application's sign-out did not end the session and the acting")
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action IN ('support.end','auth.logout') AND user_id=1 AND user_name='Ada'`); n != 3 {
		t.Fatalf("rows of the sign-outs: %d", n)
	}
	// An acting past its end is nobody, whatever became of its row: the user is themselves,
	// under no rule, and can sign out, sign in and clear it.
	h.signIn("ada@example.com")
	set(`INSERT INTO acting(user_id,as_id,ends_at,locked) VALUES(1,2,'2026-12-15T10:00:00Z',1)`)
	h.now = h.now.Add(time.Hour)
	h.call("POST", "/api/touch", "", "Idempotency-Key", "6").expect(t, 403, "forbidden")
	h.call("DELETE", "/api/session", "", "Idempotency-Key", "7").expect(t, 204, "")
	h.signIn("ada@example.com")
	if a := h.call("GET", "/api/session", ""); a.json["name"] != "Ada" {
		t.Fatalf("after the end: %s", a.body)
	}
	h.call("POST", "/api/leave", "", "Idempotency-Key", "8").expect(t, 200, "")
	// A rule with no exceptions refuses the sign-in too, and makes an Anyone route anonymous;
	// only GET and DELETE /api/session go on, as the real user.
	h.signIn("ada@example.com")
	set(`INSERT INTO acting(user_id,as_id,ends_at,locked) VALUES(1,2,'2026-12-15T12:00:00Z',2)`)
	h.call("POST", "/api/leave", "", "Idempotency-Key", "11").expect(t, 403, "readOnly")
	if a := h.call("GET", "/api/session", ""); a.json["name"] != "Ada" {
		t.Fatalf("GET /api/session under the rule: %s", a.body)
	}
	h.call("POST", "/api/who", "", "Idempotency-Key", "9").expect(t, 200, "")
	if h.count(`SELECT count(*) FROM klar_audit WHERE summary='POST /api/who' AND user_id IS NULL`) != 1 {
		t.Fatal("an Anyone route the rule refuses is not anonymous")
	}
	h.call("DELETE", "/api/session", "", "Idempotency-Key", "10").expect(t, 204, "")
	h.call("POST", "/api/session", `{"email":"ada@example.com","password":"secret"}`).expect(t, 403, "readOnly")
}

// The list of doc.go's "Tables": what the package writes by itself.
func TestOwnAuditActions(t *testing.T) {
	h := newHarness(t)
	row := func(action, where string) {
		t.Helper()
		if n := h.count(`SELECT count(*) FROM klar_audit WHERE action=? AND `+where, action); n != 1 {
			t.Errorf("%s with %s: %d rows", action, where, n)
		}
	}
	h.signIn("ada@example.com")
	row("auth.login", `entity='user' AND entity_id=1 AND user_id=1`)
	h.call("POST", "/api/orders", `{"number":"O-9","customer":"x"}`, "Idempotency-Key", "1").expect(t, 201, "")
	row("request.write", `entity='request' AND entity_id=0 AND user_id=1 AND summary='POST /api/orders'`)
	h.call("DELETE", "/api/session", "", "Idempotency-Key", "2").expect(t, 204, "")
	row("auth.logout", `entity='user' AND entity_id=1 AND user_id=1`)
	h.call("POST", "/api/session", `{"email":"ada@example.com","password":"no"}`).expect(t, 401, "")
	row("auth.failed", `entity='user' AND entity_id=0 AND user_id IS NULL AND user_name='' AND summary LIKE '%ada@example.com'`)
	if err := h.app.Run(Job{Actor: "Ticker"}, func(c *Ctx[*user]) (any, error) {
		return c.DB.Exec(`UPDATE orders SET status='closed' WHERE id=1`)
	}); err != nil {
		t.Fatal(err)
	}
	row("system.write", `entity='system' AND entity_id=0 AND user_id IS NULL AND user_name='Ticker'`)
	h.app.Route("POST /api/open", Anyone, func(c *Ctx[*user]) (any, error) { return nil, nil })
	h.call("POST", "/api/open", "").expect(t, 200, "")
	row("request.write", `user_id IS NULL AND summary='POST /api/open'`)
}

func TestListThatScrolls(t *testing.T) {
	h := newHarness(t)
	if _, err := h.app.DB().Exec(`CREATE TABLE events(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, amount INTEGER NOT NULL);
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<1000) INSERT INTO events SELECT i, iif(i%4=0,'b','a'), i FROM n`); err != nil {
		t.Fatal(err)
	}
	scan := func(rows *sql.Rows) (any, error) {
		var id, amount int64
		var kind string
		err := rows.Scan(&id, &kind, &amount)
		return id, err
	}
	list := func(c *Ctx[*user]) (List, error) {
		l := List{Columns: "e.id,e.kind,e.amount", From: "events e", Sorts: map[string]string{"id": "e.id"}, Sort: "id", Desc: true, Key: "e.id"}
		kinds, err := c.Values("kind", "a", "b")
		In(&l, "e.kind", kinds)
		return l, err
	}
	var between func() // a change that lands between the page and the sum
	h.app.Route("GET /api/events", SignedIn, func(c *Ctx[*user]) (any, error) {
		l, err := list(c)
		if err != nil {
			return nil, err
		}
		if c.Param("one") != "" {
			tx, err := h.app.DB().BeginTx(c.R.Context(), &sql.TxOptions{ReadOnly: true})
			if err != nil {
				return nil, err
			}
			defer tx.Rollback()
			c.DB = tx
		}
		page, err := c.Page(&l, scan)
		if err != nil {
			return nil, err
		}
		if between != nil {
			between()
		}
		cond, args, err := c.Filter(&l)
		if err != nil {
			return nil, err
		}
		var sum int64
		err = c.DB.QueryRow("SELECT COALESCE(sum(e.amount),0) FROM "+l.From+cond, args...).Scan(&sum)
		return struct {
			*Page
			Sum int64 `json:"sum"`
		}{page, sum}, err
	})
	h.app.Route("GET /api/tail", SignedIn, func(c *Ctx[*user]) (any, error) {
		l, err := list(c)
		if err != nil {
			return nil, err
		}
		offset, _ := strconv.Atoi(c.Param("offset"))
		limit, _ := strconv.Atoi(c.Param("limit"))
		items, skip := []any{}, offset
		total, err := c.All(&l, offset+limit, func(rows *sql.Rows) error {
			if skip > 0 {
				skip--
				return nil
			}
			item, err := scan(rows)
			items = append(items, item)
			return err
		})
		return map[string]any{"items": items, "total": total}, err
	})
	h.signIn("ada@example.com")
	a := h.call("GET", "/api/events?page=3&pageSize=100&kind=a", "")
	if got := items(t, a); len(got) != 100 || got[0] != 733.0 || a.json["total"] != 750.0 || a.json["page"] != 3.0 || a.json["pageSize"] != 100.0 || a.json["sum"] != 375000.0 {
		t.Fatalf("a block as a page: %d rows from %v, %s", len(got), got[0], a.body[len(a.body)-80:])
	}
	// Three rows added at the top: offset 203 is the block the user expects (what offset 200
	// was before), and page 3 repeats three rows of page 2.
	before := items(t, h.call("GET", "/api/tail?offset=200&limit=100", ""))
	if _, err := h.app.DB().Exec(`INSERT INTO events(kind,amount) VALUES('a',1),('a',1),('a',1)`); err != nil {
		t.Fatal(err)
	}
	after := h.call("GET", "/api/tail?offset=203&limit=100", "")
	if got := items(t, after); fmt.Sprint(got) != fmt.Sprint(before) || after.json["total"] != 1003.0 {
		t.Fatalf("the tail moved: %v", got[:3])
	}
	if got := items(t, h.call("GET", "/api/events?page=3&pageSize=100", "")); fmt.Sprint(got) == fmt.Sprint(before) {
		t.Fatal("a page took the added rows off by itself; correct doc.go")
	}
	// The page and the sum are one read only in one transaction.
	between = func() {
		if _, err := h.app.DB().Exec(`INSERT INTO events(kind,amount) VALUES('a',1000000)`); err != nil {
			t.Error(err)
		}
	}
	sum := func(path string) float64 { return h.call("GET", path, "").json["sum"].(float64) }
	start := float64(h.count(`SELECT sum(amount) FROM events`))
	if got := sum("/api/events"); got != start+1e6 {
		t.Fatalf("two reads: %v from %v", got, start)
	}
	if got := sum("/api/events?one=1"); got != start+1e6 {
		t.Fatalf("one read saw the change after it began: %v from %v", got, start+1e6)
	}
}

func TestSeedWithoutForeignKeys(t *testing.T) {
	h := newHarness(t)
	db := h.app.DB()
	if _, err := db.Exec(`CREATE TABLE lines(id INTEGER PRIMARY KEY, order_id INTEGER NOT NULL REFERENCES orders(id))`); err != nil {
		t.Fatal(err)
	}
	seed := func(ctx context.Context, order int, stop func()) error {
		conn, err := db.Conn(ctx)
		if err != nil {
			return err
		}
		defer conn.Close()
		if _, err = conn.ExecContext(ctx, "PRAGMA foreign_keys=OFF"); err != nil {
			return err
		}
		defer conn.ExecContext(context.Background(), "PRAGMA foreign_keys=ON")
		if _, err = conn.ExecContext(ctx, "BEGIN IMMEDIATE"); err != nil {
			return err
		}
		defer conn.ExecContext(context.Background(), "ROLLBACK")
		if _, err = conn.ExecContext(ctx, `INSERT INTO lines(order_id) VALUES(?)`, order); err != nil {
			return err
		}
		stop()
		if _, err = conn.ExecContext(ctx, `INSERT INTO orders(id,number,customer) VALUES(100,'O-100','x')`); err != nil {
			return err
		}
		var broken int
		if err = conn.QueryRowContext(ctx, "SELECT count(*) FROM pragma_foreign_key_check").Scan(&broken); err != nil {
			return err
		}
		if broken > 0 {
			return fmt.Errorf("seed: %d foreign keys point at no row", broken)
		}
		_, err = conn.ExecContext(ctx, "COMMIT")
		return err
	}
	clean := func(lines int) {
		t.Helper()
		var conns []*sql.Conn // all four, so the seed's own is among them
		for i := 0; i < 4; i++ {
			c, err := db.Conn(context.Background())
			if err != nil {
				t.Fatal(err)
			}
			conns = append(conns, c)
			var on, n int
			if err = c.QueryRowContext(context.Background(), "PRAGMA foreign_keys").Scan(&on); err != nil || on != 1 {
				t.Errorf("foreign_keys is %d (%v)", on, err)
			}
			if err = c.QueryRowContext(context.Background(), "SELECT count(*) FROM lines").Scan(&n); err != nil || n != lines {
				t.Errorf("%d lines, want %d (%v)", n, lines, err)
			}
		}
		for _, c := range conns {
			c.Close()
		}
	}
	if err := seed(context.Background(), 999, func() {}); err == nil || !strings.Contains(err.Error(), "1 foreign keys") {
		t.Fatalf("a line of no order: %v", err)
	}
	clean(0)
	ctx, cancel := context.WithCancel(context.Background())
	if err := seed(ctx, 100, cancel); err == nil {
		t.Fatal("a stopped seed was saved")
	}
	clean(0)
	if err := seed(context.Background(), 100, func() {}); err != nil { // the line before its order
		t.Fatal(err)
	}
	clean(1)
}
