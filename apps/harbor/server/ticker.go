package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log"
	"math/rand/v2"
	"time"
)

// The simulated company (COMMON 1.17, H21): with --simulate the world outside the desk acts now and
// then as the member `system`. Every step is one ordinary command, so the rules, the ledger and the
// audit trail hold for it as for a person. It never touches a pinned record (the flagship chains)
// or one that changed in the last ten minutes.

const systemActor = "system"

// quietTime is how long a changed record is left alone.
const quietTime = 10 * time.Minute

type ticker struct {
	store *Store
	rng   *rand.Rand
	steps int
}

func newTicker(s *Store, seed uint64) (*ticker, error) {
	// No email and no password: nobody signs in as the simulation.
	_, e := s.db.Exec(`INSERT INTO memberships(org,actor,name,role) SELECT id,?,'System','system' FROM organizations WHERE true ON CONFLICT(org,actor) DO NOTHING`, systemActor)
	return &ticker{store: s, rng: rand.New(rand.NewPCG(seed, seed^0x9e3779b97f4a7c15))}, e
}

// run steps in every organisation until ctx ends.
func (t *ticker) run(ctx context.Context, every time.Duration) {
	clock := time.NewTicker(every)
	defer clock.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-clock.C:
			if _, e := t.step("harbor"); e != nil {
				log.Printf("simulation: %v", e)
			}
		}
	}
}

// step does one event and says which ("" when nothing was ready for it).
func (t *ticker) step(org string) (string, error) {
	if e := t.expireQuotations(org); e != nil {
		return "", e
	}
	kind := "request"
	switch n := t.rng.IntN(100); {
	case n < 25:
	case n < 40:
		kind = "acknowledge"
	case n < 65:
		kind = "deliver"
	case n < 85:
		kind = "pay"
	case n < 95:
		kind = "accept"
	default:
		kind = "delay"
	}
	soon := clock().UTC().AddDate(0, 0, 5+t.rng.IntN(15)).Format("2006-01-02")
	switch kind {
	case "request":
		return kind, t.request(org, soon)
	case "acknowledge":
		return kind, t.act(org, "purchases", "status='placed'", "acknowledge", func(r Record) map[string]string {
			due := str(r.Data, "due")
			if due < clock().UTC().Format("2006-01-02") {
				due = soon
			}
			return map[string]string{"due": due}
		})
	case "deliver":
		return kind, t.act(org, "shipments", "status='dispatched'", "deliver", reasonOnly("Received and signed at the site."))
	case "pay":
		return kind, t.act(org, "invoices", "status IN ('matched','partially settled') AND json_extract(data,'$.direction')='customer'", "pay", reasonOnly("Bank transfer from the customer"))
	case "accept":
		return kind, t.act(org, "quotations", "status='sent'", "accept", reasonOnly("Accepted by the customer."))
	default:
		return kind, t.act(org, "purchases", "status IN ('placed','acknowledged') AND parent!=''", "delay", func(r Record) map[string]string {
			return map[string]string{"due": max(soon, nextDay(promisedDay(r))), "reason": "The factory is short of parts."}
		})
	}
}

// nextDay is the day after one written as 2026-12-24.
func nextDay(day string) string {
	t, e := time.Parse("2006-01-02", day)
	if e != nil {
		return ""
	}
	return t.AddDate(0, 0, 1).Format("2006-01-02")
}

func reasonOnly(reason string) func(Record) map[string]string {
	return func(Record) map[string]string { return map[string]string{"reason": reason} }
}

// candidate is one record a step may touch, chosen at random; ok is false when there is none.
func (t *ticker) candidate(db DB, org, kind, where string) (Record, bool, error) {
	quiet := clock().UTC().Add(-quietTime).Format(time.RFC3339Nano)
	from := ` FROM records r WHERE r.org=? AND r.kind=? AND ` + where + ` AND r.updated<=? AND instr(r.flags,' pinned ')=0
		AND NOT EXISTS (SELECT 1 FROM records p WHERE p.id=r.parent AND instr(p.flags,' pinned ')>0)`
	var n int
	if e := db.QueryRow(`SELECT count(*)`+from, org, kind, quiet).Scan(&n); e != nil || n == 0 {
		return Record{}, false, e
	}
	var id string
	if e := db.QueryRow(`SELECT r.id`+from+` ORDER BY r.id LIMIT 1 OFFSET ?`, org, kind, quiet, t.rng.IntN(n)).Scan(&id); e != nil {
		return Record{}, false, e
	}
	r, e := getRecord(db, org, id)
	return r, e == nil, e
}

func (t *ticker) command(action string, revision int, fields map[string]string) Command {
	t.steps++
	return Command{ID: fmt.Sprintf("sim-%d-%06d", clock().UnixMilli(), t.steps), Action: action, Revision: revision, Fields: fields}
}

func (t *ticker) act(org, kind, where, action string, fields func(Record) map[string]string) error {
	return t.change(func(tx DB) error {
		r, ok, e := t.candidate(tx, org, kind, where)
		if e != nil || !ok {
			return e
		}
		c := t.command(action, r.Revision, fields(r))
		if action == "pay" {
			open, e := openAmount(tx, r)
			if e != nil || open <= 0 {
				return e
			}
			c.Fields["amount"] = fmt.Sprint(open)
		}
		if _, e = executeIn(tx, Actor{ID: systemActor, Name: "System", Role: systemActor, Org: org}, kind, r.ID, c); e != nil {
			return fmt.Errorf("%s %s: %w", action, r.ID, e)
		}
		return notifyOwner(tx, c.ID, r, simulatedTitle(action, r))
	})
}

func (t *ticker) request(org, due string) error {
	return t.change(func(tx DB) error {
		var customer, name, product, title string
		e := tx.QueryRow(`SELECT id,title FROM records WHERE org=? AND kind='customers' AND status='active' AND instr(flags,' pinned ')=0 AND id NOT IN (SELECT customer FROM records WHERE org=? AND instr(flags,' pinned ')>0) ORDER BY id LIMIT 1 OFFSET ?`, org, org, t.rng.IntN(8)).Scan(&customer, &name)
		if e == nil {
			e = tx.QueryRow(`SELECT id,title FROM records WHERE org=? AND kind='products' AND status='active' ORDER BY id LIMIT 1 OFFSET ?`, org, t.rng.IntN(20)).Scan(&product, &title)
		}
		if errors.Is(e, sql.ErrNoRows) {
			return nil
		}
		if e != nil {
			return e
		}
		c := t.command("create", 0, map[string]string{"title": name + " · " + title, "customer": customer, "product": product, "quantity": fmt.Sprint(5 * (1 + t.rng.IntN(12))), "due": due, "notes": "Sent from the customer portal."})
		out, e := executeIn(tx, Actor{ID: systemActor, Name: "System", Role: systemActor, Org: org}, "requests", "", c)
		if e != nil {
			return e
		}
		r, e := getRecord(tx, org, out.Record)
		if e != nil {
			return e
		}
		return notifyOwner(tx, c.ID, r, simulatedTitle("create", r))
	})
}

// expireQuotations closes the sent quotations whose last valid day has passed.
func (t *ticker) expireQuotations(org string) error {
	return t.change(func(tx DB) error {
		r, ok, e := t.candidate(tx, org, "quotations", "status='sent' AND date!='' AND date<'"+clock().UTC().Format("2006-01-02")+"'")
		if e != nil || !ok {
			return e
		}
		c := t.command("expire", r.Revision, map[string]string{"reason": "The last valid day has passed."})
		o := Operation{tx, Actor{ID: systemActor, Name: "System", Role: systemActor, Org: org}, c, map[pair]bool{}}
		r.Status = "expired"
		if e = o.save(&r); e != nil {
			return e
		}
		return notifyOwner(tx, c.ID, r, simulatedTitle("expire", r))
	})
}

func (t *ticker) change(work func(DB) error) error {
	tx, e := t.store.db.Begin()
	if e != nil {
		return e
	}
	defer tx.Rollback()
	if e = work(tx); e != nil {
		return e
	}
	return tx.Commit()
}

// simulatedTitle is what the owner reads: English and Norwegian, chosen when the list is read.
func simulatedTitle(action string, r Record) Text {
	number := lastPart(r.Title)
	switch action {
	case "create":
		return text("New request: "+r.Title, "Ny forespørsel: "+r.Title)
	case "acknowledge":
		return text("The supplier confirmed "+number, "Leverandøren bekreftet "+number)
	case "deliver":
		return text("Delivered: "+r.Title, "Levert: "+r.Title)
	case "pay":
		return text("Payment received for "+number, "Betaling mottatt for "+number)
	case "accept":
		return text("The customer accepted "+number, "Kunden godtok "+number)
	case "expire":
		return text(number+" expired without an answer", number+" utløp uten svar")
	}
	return text("The supplier reports a delay on "+number, "Leverandøren melder forsinkelse på "+number)
}
