package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
)

type Command struct {
	ID       string            `json:"id"`
	Action   string            `json:"action"`
	Revision int               `json:"revision"`
	Fields   map[string]string `json:"fields"`
}

type Outcome struct {
	Record   string `json:"record"`
	Kind     string `json:"kind"`
	Revision int    `json:"revision"`
	Message  string `json:"message"`
	Command  string `json:"command"`
}

type Operation struct {
	db      DB // the change's transaction
	actor   Actor
	command Command
	// touched collects the (product, warehouse) pairs whose stock_levels row must be rebuilt
	// before the command commits (levels.go). A step of a workflow shares its parent's set.
	touched map[pair]bool
}

func (o Operation) add(kind, title, status, parent, customer, supplier string, data Object) (Record, error) {
	r := Record{Org: o.actor.Org, Kind: kind, Title: title, Status: status, Parent: parent, Customer: customer, Supplier: supplier, CreatedBy: o.actor.ID, Data: data}
	e := insertRecord(o.db, &r)
	if e == nil {
		o.touchRecord(r)
		e = appendAuditDetail(o.db, o.actor, o.command.ID, o.command.Action, r, "Created "+title, changesOf(nil, data))
	}
	return r, e
}

func (o Operation) save(r *Record) error {
	// The audit detail is the diff of the document before and after (SPEC section 3).
	before := Object{}
	if stored, e := getRecord(o.db, r.Org, r.ID); e == nil {
		before = stored.Data
		before["title"], before["status"] = stored.Title, stored.Status
	}
	if e := saveRecord(o.db, r); e != nil {
		return e
	}
	after := clone(r.Data)
	after["title"], after["status"] = r.Title, r.Status
	o.touchRecord(*r)
	return appendAuditDetail(o.db, o.actor, o.command.ID, o.command.Action, *r, o.command.Fields["reason"], changesOf(before, after))
}

func (o Operation) get(id string) (Record, error) { return authorized(o.db, o.actor, id) }

func (o Operation) sameKind(id, kind string) (Record, error) {
	r, e := o.get(id)
	if e == nil && r.Kind != kind {
		e = invalid(kind, "Choose a record of the required type.")
	}
	return r, e
}

// execute runs a command in a transaction of its own: for tests and work outside a request.
// Over HTTP the command runs in klar-go's change transaction (Store.command).
func (s *Store) execute(a Actor, kind, id string, c Command) (Outcome, error) {
	tx, e := s.db.Begin()
	if e != nil {
		return Outcome{}, e
	}
	defer tx.Rollback()
	out, e := executeIn(tx, a, kind, id, c)
	if e != nil {
		return out, e
	}
	return out, tx.Commit()
}

// executeIn runs a command inside the caller's transaction, which it never commits.
func executeIn(tx DB, a Actor, kind, id string, c Command) (Outcome, error) {
	var out Outcome
	if len(c.ID) < 8 || len(c.ID) > 160 {
		return out, invalid("command", "A stable command ID of 8–160 characters is required.")
	}
	if c.Fields == nil {
		c.Fields = map[string]string{}
	}
	var e error
	// Recheck membership inside the write transaction, including a mid-flight revocation.
	var role, scope string
	e = tx.QueryRow(`SELECT role,scope FROM memberships WHERE org=? AND actor=? AND active=1`, a.Org, a.ID).Scan(&role, &scope)
	if e != nil {
		return out, fail(403, "revoked", "Your workspace access has been revoked.")
	}
	a.Role = role
	a.Scope = scope
	hash := sha256.Sum256([]byte(encoded([]any{kind, id, c})))
	fingerprint := hex.EncodeToString(hash[:])
	var previousHash, result string
	e = tx.QueryRow(`SELECT hash,outcome FROM commands WHERE org=? AND actor=? AND id=?`, a.Org, a.ID, c.ID).Scan(&previousHash, &result)
	if e == nil {
		if fingerprint != previousHash {
			return out, fail(422, "idempotencyKeyReused", "This command ID was already used with different content.")
		}
		e = json.Unmarshal([]byte(result), &out)
		if e == nil {
			_, e = authorized(tx, a, out.Record)
		}
		return out, e
	}
	if !errors.Is(e, sql.ErrNoRows) {
		return out, e
	}
	o := Operation{tx, a, c, map[pair]bool{}}
	var r Record
	if c.Action == "create" {
		definition, ok := createAction(kind)
		if !ok {
			return out, fail(422, "action", "This record type cannot be created here.")
		}
		if e = requireRole(a, definition.Roles...); e != nil {
			return out, e
		}
		r, e = o.create(kind)
	} else {
		r, e = o.get(id)
		if e != nil {
			return out, e
		}
		if r.Kind != kind {
			return out, fail(404, "notFound", "Record unavailable.")
		}
		if r.Revision != c.Revision {
			current := projected(a, r)
			return out, &Problem{Status: 409, Code: "conflict", Message: "This record changed since you opened the action. Your input is preserved; compare it with the current record and explicitly reopen the action.", Fields: map[string]string{}, Current: &current}
		}
		var definition *Action
		for _, d := range actionCatalog(kind) {
			if d.ID == c.Action {
				x := d
				definition = &x
				break
			}
		}
		if definition == nil {
			return out, fail(422, "action", "Unknown action for this record.")
		}
		if e = requireRole(a, definition.Roles...); e != nil {
			return out, e
		}
		if !contains(definition.States, r.Status) {
			return out, fail(409, "transition", "This action is no longer available in the current state.")
		}
		for _, f := range definition.Fields {
			if f.Required {
				if _, e = required(c.Fields, f.Key); e != nil {
					return out, e
				}
			}
		}
		r, e = o.change(r)
	}
	if e != nil {
		return out, e
	}
	if e = o.flushLevels(); e != nil {
		return out, e
	}
	out = Outcome{Record: r.ID, Kind: r.Kind, Revision: r.Revision, Message: "Saved. The business effect and audit evidence are committed.", Command: c.ID}
	if _, e = tx.Exec(`INSERT INTO commands VALUES(?,?,?,?,?,?)`, a.Org, a.ID, c.ID, fingerprint, encoded(out), now()); e != nil {
		return out, e
	}
	identity := id
	if c.Action == "create" {
		identity = "new:" + kind
	}
	if _, e = tx.Exec(`DELETE FROM drafts WHERE org=? AND actor=? AND record=? AND action=? AND revision=? AND fields=?`, a.Org, a.ID, identity, c.Action, c.Revision, encoded(c.Fields)); e != nil {
		return out, e
	}
	return out, nil
}

func (o Operation) create(kind string) (Record, error) {
	f := o.command.Fields
	title := f["title"]
	data := Object{}
	customer, supplier, parent, status := "", "", "", "active"
	def, _ := createAction(kind)
	for _, field := range def.Fields {
		if field.Required {
			if _, e := required(f, field.Key); e != nil {
				return Record{}, e
			}
		}
	}
	switch kind {
	case "bulk-jobs":
		return o.prepareBulk()
	case "customers":
		data = Object{"email": f["email"], "sites": []Object{{"id": "site-01", "name": "Main location", "contact": "", "access": "Weekdays 09:00–16:00", "quantity": 1}}}
	case "requests":
		c, e := o.sameKind(f["customer"], "customers")
		if e != nil {
			return Record{}, e
		}
		p, e := o.sameKind(f["product"], "products")
		if e != nil {
			return Record{}, e
		}
		if p.Status != "active" {
			return Record{}, invalid("product", "This product is discontinued.")
		}
		q, e := positive(f, "quantity", 1000000)
		if e != nil {
			return Record{}, e
		}
		due, e := dateValue(f, "due")
		if e != nil {
			return Record{}, e
		}
		customer = c.ID
		status = "received"
		data = Object{"customer": c.ID, "product": p.ID, "price": num(p.Data, "price"), "quantity": q, "currency": str(p.Data, "currency"), "due": due, "notes": f["notes"]}
	case "products":
		price, e := positive(f, "price", 100000000)
		if e != nil {
			return Record{}, e
		}
		if !contains([]string{"NOK", "EUR"}, f["currency"]) {
			return Record{}, invalid("currency", "Choose NOK or EUR.")
		}
		var n int
		if e = o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='products' AND number=?`, o.actor.Org, f["sku"]).Scan(&n); e != nil {
			return Record{}, e
		}
		if n > 0 {
			return Record{}, invalid("sku", "This SKU already exists.")
		}
		data = Object{"sku": f["sku"], "price": price, "currency": f["currency"], "unit": "kit"}
	case "incidents":
		status = "open"
		if f["target"] != "" {
			r, e := o.get(f["target"])
			if e != nil {
				return Record{}, e
			}
			parent = r.ID
			customer = r.Customer
		}
		if o.actor.Role == "customer" {
			customer = o.actor.Scope
		}
		data = Object{"notes": f["notes"], "owner": "jamie", "severity": "medium"}
	case "work-items":
		if e := o.owner(f["owner"]); e != nil {
			return Record{}, e
		}
		due, e := dateValue(f, "due")
		if e != nil {
			return Record{}, e
		}
		status = "ready"
		data = Object{"owner": f["owner"], "due": due, "notes": f["notes"], "dependencies": []string{}}
	case "documents":
		status = "current"
		data = Object{"body": f["body"], "visibility": "internal", "owner": o.actor.ID}
	case "ai-runs":
		return o.createAIRun()
	case "imports":
		return o.prepareImport()
	case "invoices":
		return o.supplierInvoice()
	default:
		return Record{}, fail(422, "kind", "Unsupported record type.")
	}
	r, e := o.add(kind, title, status, parent, customer, supplier, data)
	if e == nil && kind == "customers" {
		r.Customer = r.ID
		e = o.save(&r)
	}
	return r, e
}

func (o Operation) owner(id string) error {
	var role string
	e := o.db.QueryRow(`SELECT role FROM memberships WHERE org=? AND actor=? AND active=1`, o.actor.Org, id).Scan(&role)
	if e != nil || contains([]string{"customer", "supplier", "auditor"}, role) {
		return invalid("owner", "Choose an active internal operator.")
	}
	return nil
}

func (o Operation) change(r Record) (Record, error) {
	f := o.command.Fields
	a := o.command.Action
	switch r.Kind {
	case "attachments":
		return o.attachment(r)
	case "memberships":
		return o.membership(r)
	case "bulk-jobs":
		return o.bulk(r)
	case "customers":
		sites := objects(r.Data, "sites")
		found := false
		for _, site := range sites {
			if str(site, "id") == f["site"] {
				site["contact"] = f["contact"]
				site["access"] = f["access"]
				found = true
			}
		}
		if !found {
			return r, invalid("site", "Choose an existing site.")
		}
		r.Data["sites"] = sites
	case "requests":
		switch a {
		case "edit":
			q, e := positive(f, "quantity", 1000000)
			if e != nil {
				return r, e
			}
			due, e := dateValue(f, "due")
			if e != nil {
				return r, e
			}
			r.Title = f["title"]
			r.Data["quantity"] = q
			r.Data["due"] = due
			r.Data["notes"] = f["notes"]
		case "qualify":
			r.Status = "qualified"
		case "quote":
			customer, e := o.sameKind(r.Customer, "customers")
			if e != nil {
				return r, e
			}
			sites := objects(customer.Data, "sites")
			if len(sites) == 0 {
				return r, invalid("customer", "Add at least one delivery site.")
			}
			q := num(r.Data, "quantity")
			if q%int64(len(sites)) != 0 {
				return r, invalid("quantity", "The request quantity must divide evenly across its delivery sites before quotation. Adjust the request explicitly.")
			}
			discount, e := nonnegative(f, "discount", 10000)
			if e != nil {
				return r, e
			}
			lines := []Object{}
			for _, site := range sites {
				lines = append(lines, Object{"id": newID("line"), "product": str(r.Data, "product"), "site": str(site, "id"), "quantity": q / int64(len(sites)), "price": num(r.Data, "price"), "discount": discount, "delivered": 0})
			}
			data := clone(r.Data)
			data["lines"] = lines
			data["requestRevision"] = r.Revision
			data["total"] = lineTotal(lines)
			data["customerRevision"] = customer.Revision
			quote, e := o.add("quotations", "Offer · "+r.Title, "draft", r.ID, r.Customer, "", data)
			if e != nil {
				return r, e
			}
			r.Status = "quoted"
			r.Data["quotation"] = quote.ID
			if e = o.save(&r); e != nil {
				return r, e
			}
			return quote, nil
		}
	case "quotations":
		return o.quotation(r)
	case "orders":
		return o.order(r)
	case "purchases":
		return o.purchase(r)
	case "rfqs":
		return o.supplierOffer(r)
	case "order-changes":
		return o.orderChange(r)
	case "stock":
		return o.stock(r)
	case "transfers":
		return o.receiveTransfer(r)
	case "shipments":
		return o.shipment(r)
	case "returns":
		return o.returnGoods(r)
	case "invoices":
		return o.invoice(r)
	case "work-items":
		return o.work(r)
	case "incidents":
		r.Status = "resolved"
		r.Data["resolution"] = f["reason"]
	case "documents":
		r.Title = f["title"]
		r.Data["body"] = f["body"]
	case "ai-runs":
		return o.ai(r)
	case "proposals":
		return o.proposal(r)
	case "workflow-definitions":
		return o.definition(r)
	case "workflow-runs":
		return o.run(r)
	case "imports":
		return o.importChange(r)
	case "notifications":
		if str(r.Data, "owner") != o.actor.ID {
			return r, fail(403, "forbidden", "Only the recipient may mark this notification as read.")
		}
		r.Status = "read"
	case "connectors":
		r.Data["configuration"] = num(r.Data, "configuration") + 1
	case "outbox":
		r.Status = "acknowledged"
		r.Data["acknowledgedAt"] = now()
		r.Data["attempts"] = num(r.Data, "attempts") + 1
	default:
		return r, fail(422, "action", "Unsupported action.")
	}
	return r, o.save(&r)
}
