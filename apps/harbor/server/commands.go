package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"strings"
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
	db      *sql.Tx
	actor   Actor
	command Command
}

func (o Operation) add(kind, title, status, parent, customer, supplier string, data Object) (Record, error) {
	r := Record{Org: o.actor.Org, Kind: kind, Title: title, Status: status, Parent: parent, Customer: customer, Supplier: supplier, CreatedBy: o.actor.ID, Data: data}
	e := insertRecord(o.db, &r)
	if e == nil {
		e = appendAudit(o.db, o.actor, o.command.ID, o.command.Action, r, "Created "+title)
	}
	return r, e
}
func (o Operation) save(r *Record) error {
	if e := saveRecord(o.db, r); e != nil {
		return e
	}
	return appendAudit(o.db, o.actor, o.command.ID, o.command.Action, *r, o.command.Fields["reason"])
}
func (o Operation) get(id string) (Record, error) { return authorized(o.db, o.actor, id) }
func (o Operation) sameKind(id, kind string) (Record, error) {
	r, e := o.get(id)
	if e == nil && r.Kind != kind {
		e = invalid(kind, "Choose a record of the required type.")
	}
	return r, e
}

func (s *Store) execute(a Actor, kind, id string, c Command) (Outcome, error) {
	var out Outcome
	if len(c.ID) < 8 || len(c.ID) > 160 {
		return out, invalid("command", "A stable command ID of 8–160 characters is required.")
	}
	if c.Fields == nil {
		c.Fields = map[string]string{}
	}
	tx, e := s.db.Begin()
	if e != nil {
		return out, e
	}
	defer tx.Rollback()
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
			return out, fail(409, "key_reused", "This command ID was already used with different content.")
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
	o := Operation{tx, a, c}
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
			return out, fail(404, "not_found", "Record unavailable.")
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
	return out, tx.Commit()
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
		if e = o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='products' AND json_extract(data,'$.sku')=?`, o.actor.Org, f["sku"]).Scan(&n); e != nil {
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

func lineTotal(lines []Object) int64 {
	var total int64
	for _, l := range lines {
		total += (num(l, "quantity")*num(l, "price")*(10000-num(l, "discount")) + 5000) / 10000
	}
	return total
}
func orderedQuantity(r Record) int64 {
	var n int64
	for _, l := range objects(r.Data, "lines") {
		n += num(l, "quantity")
	}
	return n
}
func deliveredQuantity(r Record) int64 {
	var n int64
	for _, l := range objects(r.Data, "lines") {
		n += num(l, "delivered")
	}
	return n
}

func (o Operation) validateQuote(r Record) error {
	c, e := o.sameKind(r.Customer, "customers")
	if e != nil {
		return e
	}
	sites := objects(c.Data, "sites")
	lines := objects(r.Data, "lines")
	if len(lines) == 0 {
		return invalid("lines", "Add at least one line.")
	}
	problems := map[string]string{}
	for _, l := range lines {
		key := "line:" + str(l, "id")
		p, e := o.sameKind(str(l, "product"), "products")
		if e != nil || p.Status != "active" {
			problems[key] = "The product must be active."
		}
		if num(l, "quantity") < 1 || num(l, "price") < 1 {
			problems[key] = "Quantity and price must be positive."
		}
		found := false
		for _, site := range sites {
			if str(site, "id") == str(l, "site") {
				found = true
				if strings.TrimSpace(str(site, "contact")) == "" {
					problems[key] = "Add a site contact for " + str(site, "name") + " on the customer record."
				}
			}
		}
		if !found {
			problems[key] = "Unknown delivery site."
		}
	}
	if len(problems) > 0 {
		return &Problem{Status: 422, Code: "validation", Message: "Correct the quotation lines and missing site contacts before review.", Fields: problems}
	}
	return nil
}

func (o Operation) quotation(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "edit-line":
		q, e := positive(f, "quantity", 1000000)
		if e != nil {
			return r, e
		}
		price, e := positive(f, "price", 100000000)
		if e != nil {
			return r, e
		}
		discount, e := nonnegative(f, "discount", 10000)
		if e != nil {
			return r, e
		}
		lines := objects(r.Data, "lines")
		found := false
		for _, l := range lines {
			if str(l, "id") == f["line"] {
				l["quantity"] = q
				l["price"] = price
				l["discount"] = discount
				found = true
			}
		}
		if !found {
			return r, invalid("line", "Choose an existing line.")
		}
		r.Data["lines"] = lines
		r.Data["total"] = lineTotal(lines)
		r.Data["quantity"] = orderedQuantity(r)
		r.Status = "draft"
		delete(r.Data, "approvedBy")
		delete(r.Data, "approvedRevision")
	case "submit":
		if e := o.validateQuote(r); e != nil {
			return r, e
		}
		r.Status = "in review"
		r.Data["submittedBy"] = o.actor.ID
	case "approve":
		if r.CreatedBy == o.actor.ID || str(r.Data, "submittedBy") == o.actor.ID {
			return r, fail(403, "independent_review", "The preparer cannot approve their own offer.")
		}
		if e := o.validateQuote(r); e != nil {
			return r, e
		}
		r.Status = "approved"
		r.Data["approvedBy"] = o.actor.ID
		r.Data["approvedRevision"] = r.Revision
		r.Data["approvedTotal"] = num(r.Data, "total")
	case "reject":
		r.Status = "rejected"
		r.Data["reviewReason"] = f["reason"]
	case "send":
		if str(r.Data, "approvedBy") == "" || num(r.Data, "approvedTotal") != num(r.Data, "total") {
			return r, fail(409, "review_required", "The exact quotation needs independent approval.")
		}
		r.Status = "sent"
		r.Data["sentAt"] = now()
	case "accept":
		if r.Customer != o.actor.Scope {
			return r, fail(403, "scope", "Only the customer's authorized contact may accept.")
		}
		r.Status = "accepted"
		r.Data["acceptedBy"] = o.actor.ID
		r.Data["acceptedAt"] = now()
		if e := o.save(&r); e != nil {
			return r, e
		}
		data := clone(r.Data)
		data["quotation"] = r.ID
		data["quotationRevision"] = r.Revision
		data["financial"] = "not invoiced"
		data["exception"] = "none"
		order, e := o.add("orders", "Order · "+r.Title, "confirmed", r.ID, r.Customer, "", data)
		if e != nil {
			return r, e
		}
		if e = o.allocate(&order); e != nil {
			return r, e
		}
		if e = o.save(&order); e != nil {
			return r, e
		}
		return order, nil
	}
	return r, o.save(&r)
}

func (o Operation) order(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "rfq":
		return o.requestOffers(r)
	case "choose-offer":
		return o.chooseOffer(r)
	case "change":
		return o.prepareChange(r)
	case "reserve":
		if e := o.allocate(&r); e != nil {
			return r, e
		}
	case "purchase":
		short, e := o.shortage(r)
		if e != nil {
			return r, e
		}
		q, e := positive(f, "quantity", short)
		if e != nil {
			return r, e
		}
		supplier, e := o.sameKind(f["supplier"], "suppliers")
		if e != nil {
			return r, e
		}
		cost, e := positive(f, "cost", 100000000)
		if e != nil {
			return r, e
		}
		due, e := dateValue(f, "due")
		if e != nil {
			return r, e
		}
		lines := objects(r.Data, "lines")
		if len(lines) == 0 {
			return r, invalid("order", "No order lines.")
		}
		product := str(lines[0], "product")
		for _, l := range lines {
			if str(l, "product") != product {
				return r, invalid("order", "This purchase action currently supports a single product per order. Split the purchase explicitly.")
			}
		}
		return o.add("purchases", "Purchase · "+r.Title, "draft", r.ID, r.Customer, supplier.ID, Object{"product": product, "quantity": q, "received": 0, "cost": cost, "total": q * cost, "currency": str(r.Data, "currency"), "due": due, "order": r.ID, "requestedBy": o.actor.ID})
	case "shipment":
		var line Object
		for _, l := range objects(r.Data, "lines") {
			if str(l, "id") == f["line"] {
				line = l
			}
		}
		if line == nil {
			return r, invalid("line", "Choose an order line.")
		}
		var planned int64
		e := o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records WHERE org=? AND kind='shipments' AND parent=? AND json_extract(data,'$.line')=? AND status!='cancelled'`, r.Org, r.ID, f["line"]).Scan(&planned)
		if e != nil {
			return r, e
		}
		q, e := positive(f, "quantity", num(line, "quantity")-planned)
		if e != nil {
			return r, e
		}
		due := f["due"]
		if due == "" {
			due = str(r.Data, "due")
		}
		if _, e := dateValue(map[string]string{"due": due}, "due"); e != nil {
			return r, e
		}
		late := due > str(r.Data, "due")
		limit := num(line, "quantity") - num(line, "lateQuantity")
		condition := "<="
		if late {
			if due != str(line, "revisedDue") {
				return r, invalid("due", "This site has not accepted that later delivery date.")
			}
			limit = num(line, "lateQuantity")
			condition = ">"
		}
		var scheduled int64
		if e = o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records WHERE org=? AND kind='shipments' AND parent=? AND json_extract(data,'$.line')=? AND status!='cancelled' AND json_extract(data,'$.due') `+condition+` ?`, r.Org, r.ID, f["line"], str(r.Data, "due")).Scan(&scheduled); e != nil {
			return r, e
		}
		if q+scheduled > limit {
			return r, invalid("quantity", "This exceeds the accepted quantity for this site's selected delivery date.")
		}
		return o.add("shipments", "Delivery · "+str(line, "site")+" · "+r.Title, "planned", r.ID, r.Customer, "", Object{"order": r.ID, "line": f["line"], "product": str(line, "product"), "site": str(line, "site"), "quantity": q, "due": due})
	case "project":
		var n int
		if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='projects' AND parent=?`, r.Org, r.ID).Scan(&n); e != nil {
			return r, e
		}
		if n > 0 {
			return r, fail(409, "exists", "This order already has an installation project.")
		}
		project, e := o.add("projects", "Installation · "+r.Title, "planned", r.ID, r.Customer, "", Object{"due": str(r.Data, "due"), "owner": "alex"})
		if e != nil {
			return r, e
		}
		for _, l := range objects(r.Data, "lines") {
			if _, e = o.add("work-items", "Install · "+str(l, "site"), "ready", project.ID, r.Customer, "", Object{"owner": "alex", "due": str(r.Data, "due"), "site": str(l, "site"), "dependencies": []string{}}); e != nil {
				return r, e
			}
		}
		return project, nil
	case "invoice":
		var n int
		if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='invoices' AND parent=? AND json_extract(data,'$.direction')='customer'`, r.Org, r.ID).Scan(&n); e != nil {
			return r, e
		}
		if n > 0 {
			return r, fail(409, "exists", "This order has already been invoiced.")
		}
		invoice, e := o.add("invoices", "Invoice · "+r.Title, "issued", r.ID, r.Customer, "", Object{"direction": "customer", "total": num(r.Data, "total"), "currency": str(r.Data, "currency"), "paid": 0, "order": r.ID, "quotation": str(r.Data, "quotation"), "quotationRevision": num(r.Data, "quotationRevision")})
		if e != nil {
			return r, e
		}
		r.Data["financial"] = "invoiced"
		if e = o.save(&r); e != nil {
			return r, e
		}
		return invoice, nil
	case "cancel-remainder":
		var active int
		if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='shipments' AND parent=? AND status NOT IN ('delivered','cancelled')`, r.Org, r.ID).Scan(&active); e != nil {
			return r, e
		}
		if active > 0 {
			return r, fail(409, "shipments_active", "Resolve active shipments before cancelling the remainder.")
		}
		if _, e := o.db.Exec(`UPDATE reservations SET quantity=0 WHERE org=? AND order_id=?`, r.Org, r.ID); e != nil {
			return r, e
		}
		r.Status = "cancelled"
		r.Data["cancelReason"] = f["reason"]
	}
	return r, o.save(&r)
}

func (o Operation) purchase(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "cancel-remainder":
		r.Status = "cancelled remainder"
		r.Data["cancelledQuantity"] = num(r.Data, "quantity") - num(r.Data, "received")
		if _, e := o.add("outbox", "Cancel remaining · "+r.Title, "queued", r.ID, "", r.Supplier, Object{"purchase": r.ID, "quantity": num(r.Data, "cancelledQuantity"), "reason": f["reason"], "operation": o.command.ID, "configuration": 1}); e != nil {
			return r, e
		}
	case "submit":
		r.Status = "awaiting approval"
	case "approve":
		if r.CreatedBy == o.actor.ID || str(r.Data, "requestedBy") == o.actor.ID {
			return r, fail(403, "independent_review", "The purchase requester cannot approve it.")
		}
		r.Status = "approved"
		r.Data["approvedBy"] = o.actor.ID
		r.Data["approvedRevision"] = r.Revision
	case "place":
		if str(r.Data, "approvedBy") == "" {
			return r, fail(409, "review_required", "Purchase approval is required.")
		}
		r.Status = "placed"
		r.Data["placedAt"] = now()
		connector, e := getRecord(o.db, r.Org, r.Org+"-connector-supplier")
		if e != nil {
			return r, e
		}
		_, e = o.add("outbox", "Purchase placement · "+r.Title, "queued", r.ID, "", r.Supplier, Object{"purchase": r.ID, "operation": o.command.ID, "configuration": num(connector.Data, "configuration"), "quantity": num(r.Data, "quantity"), "total": num(r.Data, "total"), "currency": str(r.Data, "currency"), "attempts": 0})
		if e != nil {
			return r, e
		}
	case "acknowledge":
		due, e := dateValue(f, "due")
		if e != nil {
			return r, e
		}
		r.Status = "acknowledged"
		r.Data["acknowledgedDue"] = due
	case "delay":
		due, e := dateValue(f, "due")
		if e != nil {
			return r, e
		}
		r.Status = "delayed"
		r.Data["revisedDue"] = due
		r.Data["delayReason"] = f["reason"]
		order, e := getRecord(o.db, r.Org, r.Parent)
		if e != nil {
			return r, e
		}
		order.Data["exception"] = "supplier delay"
		if e = o.save(&order); e != nil {
			return r, e
		}
	case "receive":
		q, e := positive(f, "quantity", num(r.Data, "quantity")-num(r.Data, "received"))
		if e != nil {
			return r, e
		}
		damaged, e := nonnegative(f, "damaged", q)
		if e != nil {
			return r, e
		}
		warehouse, e := o.sameKind(f["warehouse"], "warehouses")
		if e != nil {
			return r, e
		}
		receipt, e := o.add("receipts", "Receipt · "+r.Title, "posted", r.ID, r.Customer, r.Supplier, Object{"purchase": r.ID, "quantity": q, "damaged": damaged, "warehouse": warehouse.ID, "evidence": f["reason"]})
		if e != nil {
			return r, e
		}
		for _, part := range []struct {
			q      int64
			status string
		}{{q - damaged, "available"}, {damaged, "quarantined"}} {
			if part.q == 0 {
				continue
			}
			batch, e := o.add("stock", "Batch · "+receipt.Title+" · "+part.status, part.status, receipt.ID, "", "", Object{"product": str(r.Data, "product"), "warehouse": warehouse.ID, "bin": "Receiving", "purchase": r.ID})
			if e != nil {
				return r, e
			}
			if e = o.movement(batch.ID, receipt.ID, part.q, "Purchase receipt"); e != nil {
				return r, e
			}
		}
		r.Data["received"] = num(r.Data, "received") + q
		r.Status = "partially received"
		if num(r.Data, "received") == num(r.Data, "quantity") {
			r.Status = "received"
		}
	}
	return r, o.save(&r)
}

func (o Operation) movement(batch, record string, q int64, reason string) error {
	_, e := o.db.Exec(`INSERT INTO movements VALUES(?,?,?,?,?,?,?)`, newID("movement"), o.actor.Org, batch, record, q, reason, now())
	return e
}
func stockBalance(db DB, org, batch string) (onHand, reserved int64, err error) {
	err = db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM movements WHERE org=? AND batch=?`, org, batch).Scan(&onHand)
	if err != nil {
		return
	}
	err = db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM reservations WHERE org=? AND batch=?`, org, batch).Scan(&reserved)
	return
}
func (o Operation) shortage(r Record) (int64, error) {
	var reserved, transit, pending int64
	if e := o.db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM reservations WHERE org=? AND order_id=?`, r.Org, r.ID).Scan(&reserved); e != nil {
		return 0, e
	}
	if e := o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records WHERE org=? AND kind='shipments' AND parent=? AND status IN ('dispatched','delivery failed')`, r.Org, r.ID).Scan(&transit); e != nil {
		return 0, e
	}
	if e := o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')-json_extract(data,'$.received')),0) FROM records WHERE org=? AND kind='purchases' AND parent=? AND status NOT IN ('cancelled','cancelled remainder','received')`, r.Org, r.ID).Scan(&pending); e != nil {
		return 0, e
	}
	return max(0, orderedQuantity(r)-deliveredQuantity(r)-reserved-transit-pending), nil
}
func (o Operation) allocate(r *Record) error {
	if _, e := o.db.Exec(`UPDATE reservations SET quantity=0 WHERE org=? AND order_id=? AND batch IN (SELECT id FROM records WHERE org=? AND kind='stock' AND status!='available')`, r.Org, r.ID, r.Org); e != nil {
		return e
	}
	needed := map[string]int64{}
	for _, l := range objects(r.Data, "lines") {
		needed[str(l, "product")] += num(l, "quantity") - num(l, "delivered")
	}
	shipments, e := recordsWhere(o.db, `org=? AND kind='shipments' AND parent=? AND status IN ('dispatched','delivery failed')`, r.Org, r.ID)
	if e != nil {
		return e
	}
	for _, s := range shipments {
		needed[str(s.Data, "product")] -= num(s.Data, "quantity")
	}
	rows, e := o.db.Query(`SELECT b.data,x.quantity FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=?`, r.Org, r.ID)
	if e != nil {
		return e
	}
	for rows.Next() {
		var data string
		var q int64
		if e = rows.Scan(&data, &q); e != nil {
			rows.Close()
			return e
		}
		var d Object
		if e = json.Unmarshal([]byte(data), &d); e != nil {
			rows.Close()
			return e
		}
		needed[str(d, "product")] -= q
	}
	e = rows.Err()
	rows.Close()
	if e != nil {
		return e
	}
	batches, e := recordsWhere(o.db, `org=? AND kind='stock' AND status='available' ORDER BY id`, r.Org)
	if e != nil {
		return e
	}
	for _, batch := range batches {
		product := str(batch.Data, "product")
		if needed[product] <= 0 {
			continue
		}
		balance, reserved, e := stockBalance(o.db, r.Org, batch.ID)
		if e != nil {
			return e
		}
		q := min(needed[product], balance-reserved)
		if q <= 0 {
			continue
		}
		_, e = o.db.Exec(`INSERT INTO reservations(id,org,batch,order_id,quantity) VALUES(?,?,?,?,?) ON CONFLICT(batch,order_id) DO UPDATE SET quantity=quantity+excluded.quantity`, newID("reservation"), r.Org, batch.ID, r.ID, q)
		if e != nil {
			return e
		}
		needed[product] -= q
	}
	var missing int64
	for _, n := range needed {
		missing += max(0, n)
	}
	r.Data["unallocated"] = missing
	return nil
}

func (o Operation) stock(r Record) (Record, error) {
	f := o.command.Fields
	balance, reserved, e := stockBalance(o.db, r.Org, r.ID)
	if e != nil {
		return r, e
	}
	switch o.command.Action {
	case "split-hold":
		return o.splitHold(r)
	case "hold":
		r.Status = "quarantined"
		r.Data["holdReason"] = f["reason"]
	case "release":
		r.Status = "available"
		r.Data["releaseEvidence"] = f["reason"]
	case "adjust":
		difference, e := strconv.ParseInt(f["difference"], 10, 64)
		if e != nil || difference == 0 || difference < -1000000 || difference > 1000000 {
			return r, invalid("difference", "Enter a nonzero whole adjustment up to one million units.")
		}
		if balance+difference < reserved || balance+difference < 0 {
			return r, invalid("difference", "This would remove reserved goods or make stock negative.")
		}
		if e = o.movement(r.ID, r.ID, difference, f["reason"]); e != nil {
			return r, e
		}
	case "transfer":
		q, e := positive(f, "quantity", balance-reserved)
		if e != nil {
			return r, e
		}
		warehouse, e := o.sameKind(f["warehouse"], "warehouses")
		if e != nil {
			return r, e
		}
		if warehouse.ID == str(r.Data, "warehouse") {
			return r, invalid("warehouse", "Choose another warehouse.")
		}
		transfer, e := o.add("transfers", "Transfer · "+r.Title, "in transit", r.ID, "", "", Object{"product": str(r.Data, "product"), "source": str(r.Data, "warehouse"), "warehouse": warehouse.ID, "quantity": q, "evidence": f["reason"]})
		if e != nil {
			return r, e
		}
		if e = o.movement(r.ID, transfer.ID, -q, "Transfer dispatched"); e != nil {
			return r, e
		}
		if e = o.save(&r); e != nil {
			return r, e
		}
		return transfer, nil
	}
	return r, o.save(&r)
}
func (o Operation) receiveTransfer(r Record) (Record, error) {
	batch, e := o.add("stock", "Transferred batch · "+r.Title, "available", r.ID, "", "", Object{"product": str(r.Data, "product"), "warehouse": str(r.Data, "warehouse"), "bin": "Receiving"})
	if e != nil {
		return r, e
	}
	if e = o.movement(batch.ID, r.ID, num(r.Data, "quantity"), "Transfer received"); e != nil {
		return r, e
	}
	r.Status = "received"
	r.Data["evidence"] = o.command.Fields["reason"]
	return r, o.save(&r)
}

func describeInt(n int64) string { return fmt.Sprintf("%d", n) }
