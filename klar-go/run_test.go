package klar

import (
	"errors"
	"strings"
	"testing"
)

func TestRunWritesAsTheSystem(t *testing.T) {
	h := newHarness(t)
	err := h.app.Run(Job{Actor: "System", Key: "sim-1"}, func(c *Ctx[*user]) (any, error) {
		if err := c.Require("order.delete"); err != nil {
			return nil, err
		}
		res, err := c.DB.Exec(`INSERT INTO orders(number,customer) VALUES('O-9','Ticker AS')`)
		if err != nil {
			return nil, err
		}
		id, _ := res.LastInsertId()
		c.Status = 201
		return map[string]int64{"id": id}, c.Audit("order.create", "order", id, "Order created", map[string]string{"actor": "Mia"})
	})
	if err != nil {
		t.Fatal(err)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE user_id IS NULL AND user_name='System' AND action='order.create' AND idempotency_key='sim-1' AND tenant_id IS NULL AND at='2026-12-15T09:00:00Z' AND detail='{"actor":"Mia"}'`); n != 1 {
		t.Fatalf("audit rows %d", n)
	}
	// The same key again replays the first answer and runs nothing.
	ran := false
	err = h.app.Run(Job{Actor: "System", Key: "sim-1"}, func(c *Ctx[*user]) (any, error) {
		ran = true
		return nil, nil
	})
	if err != nil || ran {
		t.Fatalf("replay ran=%v err=%v", ran, err)
	}
	if n := h.count(`SELECT count(*) FROM orders WHERE number='O-9'`); n != 1 {
		t.Fatalf("orders O-9: %d", n)
	}
	// No key: runs every time; the default actor is "system".
	for i := 0; i < 2; i++ {
		if err = h.app.Run(Job{}, func(c *Ctx[*user]) (any, error) {
			return nil, c.Audit("order.touch", "order", 1, "Touched", nil)
		}); err != nil {
			t.Fatal(err)
		}
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='order.touch' AND user_name='system' AND idempotency_key=''`); n != 2 {
		t.Fatalf("keyless runs %d", n)
	}
}

func TestRunRefusalRollsBack(t *testing.T) {
	h := newHarness(t)
	err := h.app.Run(Job{Key: "k"}, func(c *Ctx[*user]) (any, error) {
		if _, err := c.DB.Exec(`UPDATE orders SET status='closed'`); err != nil {
			return nil, err
		}
		c.OnRefusal(func() error { return c.Audit("order.refused", "order", 1, "Refused", nil) })
		_ = c.Audit("order.close", "order", 1, "Closed", nil)
		return nil, c.Invalid("status", "No.", "Nei.")
	})
	var p *Problem
	if !errors.As(err, &p) || p.Status != 422 || p.Fields["status"] != "No." {
		t.Fatalf("error %v", err)
	}
	if n := h.count(`SELECT count(*) FROM orders WHERE status='closed'`); n != 0 {
		t.Fatalf("closed %d", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='order.close'`); n != 0 {
		t.Fatalf("audit of a refused run %d", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='order.refused' AND user_name='system' AND user_id IS NULL`); n != 1 {
		t.Fatalf("OnRefusal rows %d", n)
	}
	// A refusal is not stored: the same key runs again.
	if err = h.app.Run(Job{Key: "k"}, func(c *Ctx[*user]) (any, error) { return "ok", nil }); err != nil {
		t.Fatal(err)
	}
	// A panic is an error and rolls back.
	err = h.app.Run(Job{}, func(c *Ctx[*user]) (any, error) {
		_, _ = c.DB.Exec(`DELETE FROM orders`)
		var u *user = c.User
		return u.Name, nil // c.User is nil in a Run
	})
	if err == nil || !strings.Contains(err.Error(), "panic") {
		t.Fatalf("panic answered %v", err)
	}
	if n := h.count(`SELECT count(*) FROM orders`); n != 5 {
		t.Fatalf("orders after a panic %d", n)
	}
}

func TestRunAuditsOnlyAChange(t *testing.T) {
	h := newHarness(t)
	before := h.count(`SELECT count(*) FROM klar_audit`)
	if err := h.app.Run(Job{Actor: "Ticker"}, func(c *Ctx[*user]) (any, error) {
		var n int
		return n, c.DB.QueryRow(`SELECT count(*) FROM orders`).Scan(&n)
	}); err != nil {
		t.Fatal(err)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit`); n != before {
		t.Fatalf("a run that changed nothing wrote %d audit rows", n-before)
	}
	if err := h.app.Run(Job{Actor: "Ticker", Tenant: 7}, func(c *Ctx[*user]) (any, error) {
		if c.Tenant() != 7 {
			t.Errorf("tenant %d", c.Tenant())
		}
		_, err := c.DB.Exec(`UPDATE orders SET status='closed' WHERE id=1`)
		return nil, err
	}); err != nil {
		t.Fatal(err)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='system.write' AND user_name='Ticker' AND tenant_id=7`); n != 1 {
		t.Fatalf("system.write rows %d", n)
	}
	for name, h2 := range map[string]Handler[*user]{
		"signIn":  func(c *Ctx[*user]) (any, error) { return nil, c.SignIn(1) },
		"signOut": func(c *Ctx[*user]) (any, error) { return nil, c.SignOut() },
	} {
		if err := h.app.Run(Job{}, h2); err == nil {
			t.Errorf("%s in a Run answered nil", name)
		}
	}
	if err := h.app.Run(Job{Key: strings.Repeat("k", 121)}, func(c *Ctx[*user]) (any, error) { return nil, nil }); err == nil {
		t.Error("a key of 121 characters was taken")
	}
}

func TestRunKeysBelongToTheirJob(t *testing.T) {
	h := newHarness(t)
	ran := map[string]int{}
	job := func(name string) Handler[*user] {
		return func(c *Ctx[*user]) (any, error) {
			ran[name]++
			_, err := c.DB.Exec(`UPDATE orders SET status='closed' WHERE id=1`)
			return nil, err // no audit row: system.write, with the key
		}
	}
	for _, j := range []struct {
		name string
		job  Job
	}{
		{"a", Job{Actor: "A", Key: "k"}},
		{"b", Job{Actor: "B", Key: "k"}}, // another actor, the same key
		{"t1", Job{Actor: "N", Tenant: 1, Key: "nightly"}},
		{"t2", Job{Actor: "N", Tenant: 2, Key: "nightly"}}, // another tenant, the same key
		{"t2", Job{Actor: "N", Tenant: 2, Key: "nightly"}}, // already done: runs nothing
	} {
		if err := h.app.Run(j.job, job(j.name)); err != nil {
			t.Fatalf("%s: %v", j.name, err)
		}
	}
	if ran["a"] != 1 || ran["b"] != 1 || ran["t1"] != 1 || ran["t2"] != 1 {
		t.Fatalf("runs %v", ran)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='system.write' AND idempotency_key='nightly' AND user_id IS NULL`); n != 2 {
		t.Fatalf("system.write rows with the key: %d", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_idempotency WHERE user_id=-1`); n != 4 {
		t.Fatalf("stored job keys %d", n)
	}
}
