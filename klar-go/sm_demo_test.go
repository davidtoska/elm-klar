package klar

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

func TestStateMachineValidationAndQueries(t *testing.T) {
	if _, err := NewStateMachine("", []Transition{{From: "draft", To: "sent", Action: "invoice.send"}}); err == nil {
		t.Fatal("expected error for empty name")
	}
	if _, err := NewStateMachine("invoice", nil); err == nil {
		t.Fatal("expected error for empty transitions")
	}
	if _, err := NewStateMachine("invoice", []Transition{{From: "draft", To: "sent"}}); err == nil {
		t.Fatal("expected error for missing action")
	}
	if _, err := NewStateMachine("invoice", []Transition{
		{From: "draft", To: "sent", Action: "invoice.send"},
		{From: "draft", To: "sent", Action: "invoice.sendAgain"},
	}); err == nil {
		t.Fatal("expected error for duplicate transition")
	}

	sm, err := NewStateMachine("order", []Transition{
		{From: "open", To: "approved", Action: "order.approve", Permission: "order.write"},
		{From: "open", To: "cancelled", Action: "order.cancel", Permission: "order.delete"},
		{From: "approved", To: "closed", Action: "order.close", Permission: "order.write"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if sm.Name() != "order" {
		t.Fatalf("Name = %q", sm.Name())
	}
	if tr, ok := sm.Can("open", "approved"); !ok || tr.Action != "order.approve" {
		t.Fatalf("Can(open, approved) = %+v, %v", tr, ok)
	}
	if _, ok := sm.Can("open", "closed"); ok {
		t.Fatal("open -> closed should not be allowed")
	}
	allowed := sm.AllowedFrom("open")
	if len(allowed) != 2 || allowed[0].To != "approved" || allowed[1].To != "cancelled" {
		t.Fatalf("AllowedFrom(open) = %+v", allowed)
	}
	if len(sm.AllowedFrom("closed")) != 0 {
		t.Fatal("expected empty slice for terminal state")
	}
}

func TestStateMachineCheckApplyAndAudit(t *testing.T) {
	h := newHarness(t)
	sm, err := NewStateMachine("order", []Transition{
		{From: "open", To: "approved", Action: "order.approve", Permission: "order.write"},
		{From: "open", To: "cancelled", Action: "order.cancel", Permission: "order.delete"},
	})
	if err != nil {
		t.Fatal(err)
	}

	h.app.Route("POST /api/orders/{id}/status", SignedIn, func(c *Ctx[*user]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		var in struct {
			To string `json:"to"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		var cur string
		if err := c.DB.QueryRow(`SELECT status FROM orders WHERE id=?`, id).Scan(&cur); err != nil {
			return nil, c.NotFound()
		}
		err = Apply(sm, c, "order", id, cur, in.To, "Moved order status", func() error {
			_, err := c.DB.Exec(`UPDATE orders SET status=? WHERE id=?`, in.To, id)
			return err
		})
		if err != nil {
			return nil, err
		}
		return map[string]any{"id": id, "status": in.To}, nil
	})

	// Clerk has order.write, lacks order.delete.
	h.signIn("carl@example.com")

	// Illegal transition -> 409 illegalTransition (English and Norwegian).
	resEN := h.call("POST", "/api/orders/1/status", `{"to":"closed"}`, "Idempotency-Key", "sm-1")
	resEN.expect(t, 409, "illegalTransition")
	if !strings.Contains(resEN.json["message"].(string), "Cannot move order") {
		t.Fatalf("unexpected EN message: %s", resEN.body)
	}
	resNB := h.call("POST", "/api/orders/1/status", `{"to":"closed"}`, "Idempotency-Key", "sm-2", "Accept-Language", "nb")
	resNB.expect(t, 409, "illegalTransition")
	if !strings.Contains(resNB.json["message"].(string), "Kan ikke flytte order") {
		t.Fatalf("unexpected NB message: %s", resNB.body)
	}

	// Missing permission for cancel -> 403 forbidden.
	h.call("POST", "/api/orders/1/status", `{"to":"cancelled"}`, "Idempotency-Key", "sm-3").expect(t, 403, "forbidden")

	// Legal transition with permission -> 200 + audit row with status change.
	ok := h.call("POST", "/api/orders/1/status", `{"to":"approved"}`, "Idempotency-Key", "sm-4")
	ok.expect(t, 200, "")
	if ok.json["status"] != "approved" {
		t.Fatalf("expected approved, got %s", ok.body)
	}

	hist, err := ReadHistory(h.app.DB(), 0, "order", 1, 10)
	if err != nil {
		t.Fatal(err)
	}
	if len(hist) != 1 || hist[0].Action != "order.approve" || len(hist[0].Changes) != 1 {
		t.Fatalf("unexpected audit history: %+v", hist)
	}
	ch := hist[0].Changes[0]
	if ch.Field != "status" || ch.From != "open" || ch.To != "approved" {
		t.Fatalf("unexpected status change: %+v", ch)
	}
}

func TestDemoDeterminismAndRealisticOutputs(t *testing.T) {
	d1 := NewDemo(42)
	d2 := NewDemo(42)
	start := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	end := time.Date(2026, 12, 31, 23, 59, 59, 0, time.UTC)

	for i := 0; i < 20; i++ {
		if a, b := d1.PersonName("nb"), d2.PersonName("nb"); a != b || !strings.Contains(a, " ") {
			t.Fatalf("NB PersonName mismatch/invalid: %q vs %q", a, b)
		}
		if a, b := d1.PersonName("en"), d2.PersonName("en"); a != b || !strings.Contains(a, " ") {
			t.Fatalf("EN PersonName mismatch/invalid: %q vs %q", a, b)
		}
		if a, b := d1.CompanyName("nb"), d2.CompanyName("nb"); a != b || a == "" {
			t.Fatalf("NB CompanyName mismatch: %q vs %q", a, b)
		}
		if a, b := d1.CompanyName("en"), d2.CompanyName("en"); a != b || a == "" {
			t.Fatalf("EN CompanyName mismatch: %q vs %q", a, b)
		}
		addr1, addr2 := d1.NorwegianAddress(), d2.NorwegianAddress()
		if addr1 != addr2 || addr1.Country != "NO" || len(addr1.PostalCode) != 4 {
			t.Fatalf("NorwegianAddress mismatch/invalid: %+v vs %+v", addr1, addr2)
		}
		eaddr1, eaddr2 := d1.EnglishAddress(), d2.EnglishAddress()
		if eaddr1 != eaddr2 || eaddr1.Country != "GB" || eaddr1.City == "" {
			t.Fatalf("EnglishAddress mismatch/invalid: %+v vs %+v", eaddr1, eaddr2)
		}
		p1, p2 := d1.Phone("nb"), d2.Phone("nb")
		if p1 != p2 || !strings.HasPrefix(p1, "+47 ") {
			t.Fatalf("NB Phone mismatch/invalid: %q vs %q", p1, p2)
		}
		ep1, ep2 := d1.Phone("en"), d2.Phone("en")
		if ep1 != ep2 || !strings.HasPrefix(ep1, "+44 7") {
			t.Fatalf("EN Phone mismatch/invalid: %q vs %q", ep1, ep2)
		}
		m1, m2 := d1.Money(1000, 50000, "nok"), d2.Money(1000, 50000, "nok")
		if m1 != m2 || m1.Currency != "NOK" || m1.Amount < 1000 || m1.Amount > 50000 {
			t.Fatalf("Money mismatch/out of bounds: %+v vs %+v", m1, m2)
		}
		t1, t2 := d1.TimeBetween(start, end), d2.TimeBetween(start, end)
		if !t1.Equal(t2) || t1.Before(start) || t1.After(end) {
			t.Fatalf("TimeBetween mismatch/out of bounds: %v vs %v", t1, t2)
		}
		if Pick(d1, []string{"a", "b", "c"}) != Pick(d2, []string{"a", "b", "c"}) {
			t.Fatal("Pick mismatch")
		}
		if d1.Chance(50) != d2.Chance(50) {
			t.Fatal("Chance mismatch")
		}
	}

	if got := d1.Email("Øyvind Ås-Berg", "Nordlys.NO"); got != "oyvind.as.berg@nordlys.no" {
		t.Fatalf("Email = %q, want oyvind.as.berg@nordlys.no", got)
	}
	if d1.Chance(0) || !d1.Chance(100) {
		t.Fatal("Chance boundary failed")
	}
	if got := Pick(d1, []int{}); got != 0 {
		t.Fatalf("Pick empty = %d, want 0", got)
	}
	if fmt.Sprintf("%v", d1.Money(500, 500, "EUR")) != "{500 EUR}" {
		t.Fatal("Money equal bounds failed")
	}
}
