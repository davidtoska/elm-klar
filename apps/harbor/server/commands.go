package main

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
	// Records lists every record a command created (create-purchases makes several).
	Records *[]string `json:"records,omitempty"`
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
	if parent != "" && !truthy(r.Data, "pinned") {
		// What grows out of a flagship record is part of its chain.
		if p, e := getRecord(o.db, r.Org, parent); e == nil && truthy(p.Data, "pinned") {
			r.Data["pinned"] = true
		}
	}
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
		e = invalid(kind, say("Choose a record of the required type.", "Velg en post av riktig type."))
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
		return out, invalid("command", say("A stable command ID of 8–160 characters is required.", "Kommandoen må ha en fast id på 8–160 tegn."))
	}
	if c.Fields == nil {
		c.Fields = map[string]string{}
	}
	var e error
	// Recheck membership inside the write transaction, including a mid-flight revocation.
	var role, scope string
	e = tx.QueryRow(`SELECT role,scope FROM memberships WHERE org=? AND actor=? AND active=1`, a.Org, a.ID).Scan(&role, &scope)
	if e != nil {
		return out, fail(403, "revoked", say("Your workspace access has been revoked.", "Tilgangen din til arbeidsområdet er trukket tilbake."))
	}
	a.Role = role
	a.Scope = scope
	// A repeated command id is klar-go's: over HTTP the id is the Idempotency-Key, and a
	// repeat gets the stored answer (klar_idempotency) without running again.
	o := Operation{tx, a, c, map[pair]bool{}}
	if kind == "replenishment" {
		if c.Action != "create-purchases" {
			return out, fail(422, "action", say("Unknown replenishment action.", "Ukjent handling for etterfylling."))
		}
		if out, e = o.createPurchases(); e != nil {
			return out, e
		}
		return out, o.flushLevels()
	}
	var r Record
	if c.Action == "create" {
		definition, ok := createAction(kind)
		if !ok {
			return out, fail(422, "action", say("This record type cannot be created here.", "Denne typen post kan ikke opprettes her."))
		}
		if e = requireRole(a, definition.Roles...); e != nil {
			return out, e
		}
		if e = checkFields(definition.Fields, c.Fields); e != nil {
			return out, e
		}
		r, e = o.create(kind)
	} else {
		r, e = o.get(id)
		if e != nil {
			return out, e
		}
		if r.Kind != kind {
			return out, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
		}
		if r.Revision != c.Revision {
			current := projected(a, r)
			return out, &Problem{Status: 409, Code: "conflict", Message: say("This record changed since you opened the action. Your input is preserved; compare it with the current record and explicitly reopen the action.", "Posten er endret siden du åpnet handlingen. Det du skrev, er tatt vare på; sammenlign med slik den er nå, og åpne handlingen på nytt."), Fields: map[string]string{}, Current: &current}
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
			return out, fail(422, "action", say("Unknown action for this record.", "Ukjent handling for denne posten."))
		}
		if e = requireRole(a, definition.Roles...); e != nil {
			return out, e
		}
		if e = checkWarehouseScope(tx, a, r, c); e != nil {
			return out, e
		}
		if !contains(definition.States, r.Status) {
			return out, fail(409, "transition", say("This action is no longer available in the current state.", "Handlingen er ikke lenger mulig med den statusen posten har nå."))
		}
		if e = checkFields(definition.Fields, c.Fields); e != nil {
			return out, e
		}
		r, e = o.change(r)
	}
	if e != nil {
		return out, e
	}
	if e = o.flushLevels(); e != nil {
		return out, e
	}
	out = Outcome{Record: r.ID, Kind: r.Kind, Revision: r.Revision, Message: say("Saved. The business effect and audit evidence are committed.", "Lagret. Endringen og revisjonssporet er bokført."), Command: c.ID}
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
	case "memberships":
		return o.invite()
	case "policies":
		return o.createPolicy()
	case "customers":
		return o.createCustomer()
	case "quotations":
		return o.createQuotation()
	case "orders":
		return o.createOrder()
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
			return Record{}, invalid("product", say("This product is discontinued.", "Produktet er utgått."))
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
		return o.createProduct()
	case "suppliers":
		return o.createSupplier()
	case "rfqs":
		return o.createRfq()
	case "incidents":
		return o.createIncident()
	case "returns":
		return o.createReturn()
	case "credits":
		return o.createCredit()
	case "counts":
		return o.createCount()
	case "price-changes":
		return o.createPriceChange()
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
		return Record{}, fail(422, "kind", say("Unsupported record type.", "Typen støttes ikke."))
	}
	return o.add(kind, title, status, parent, customer, supplier, data)
}

func (o Operation) owner(id string) error {
	var role string
	e := o.db.QueryRow(`SELECT role FROM memberships WHERE org=? AND actor=? AND active=1`, o.actor.Org, id).Scan(&role)
	if e != nil || contains([]string{"customer", "supplier", "auditor"}, role) {
		return invalid("owner", say("Choose an active internal operator.", "Velg en aktiv intern person."))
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
		return o.changeCustomer(r)
	case "products":
		return o.changeProduct(r)
	case "policies":
		return o.changePolicy(r)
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
				return r, invalid("customer", say("Add at least one delivery site.", "Legg til minst ett leveringssted."))
			}
			q := num(r.Data, "quantity")
			if q%int64(len(sites)) != 0 {
				return r, invalid("quantity", say("The request quantity must divide evenly across its delivery sites before quotation. Adjust the request explicitly.", "Antallet i forespørselen må kunne deles likt på leveringsstedene før det lages et tilbud. Rett forespørselen først."))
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
		return o.changeRfq(r)
	case "suppliers":
		return o.changeSupplier(r)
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
	case "credits":
		return o.changeCredit(r)
	case "price-lists":
		return o.newPriceChange(r)
	case "counts":
		return o.changeCount(r)
	case "price-changes":
		return o.changePrices(r)
	case "incidents":
		return o.changeIncident(r)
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
			return r, fail(403, "forbidden", say("Only the recipient may mark this notification as read.", "Bare mottakeren kan merke varselet som lest."))
		}
		r.Status = "read"
	case "connectors":
		r.Data["configuration"] = num(r.Data, "configuration") + 1
	case "outbox":
		r.Status = "acknowledged"
		r.Data["acknowledgedAt"] = now()
		r.Data["attempts"] = num(r.Data, "attempts") + 1
	default:
		return r, fail(422, "action", say("Unsupported action.", "Handlingen støttes ikke."))
	}
	return r, o.save(&r)
}
