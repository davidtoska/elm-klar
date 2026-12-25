package main

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Picking and the delivery board (H19, signature F): order `release`, shipment `start-pick`, the
// picks of `pack`, the delivery group, the board and the pick list.

// pickInput is one row of the `picks` field of pack.
type pickInput struct {
	Batch    string `json:"batch"`
	Quantity int64  `json:"quantity"`
}

var openShipmentStates = []string{"planned", "picking", "packed", "dispatched", "delivery failed"}

// reservedPool is what an order has reserved on available batches, per product, minus what its
// planned, picking and packed shipments already claim.
func (o Operation) reservedPool(order Record) (map[string]int64, error) {
	pool := map[string]int64{}
	rows, e := o.db.Query(`SELECT b.product,sum(x.quantity) FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND b.status='available' GROUP BY b.product`, order.Org, order.ID)
	if e != nil {
		return nil, e
	}
	for rows.Next() {
		var product string
		var q int64
		if e = rows.Scan(&product, &q); e != nil {
			rows.Close()
			return nil, e
		}
		pool[product] = q
	}
	rows.Close()
	list, e := recordsWhere(o.db, `org=? AND kind='shipments' AND parent=? AND status IN ('planned','picking','packed')`, order.Org, order.ID)
	if e != nil {
		return nil, e
	}
	for _, s := range list {
		pool[str(s.Data, "product")] -= num(s.Data, "quantity")
	}
	return pool, rows.Err()
}

// batchWarehouse is the warehouse of the first available reserved batch of a product on an order.
func (o Operation) batchWarehouse(order, product string) string {
	var w string
	_ = o.db.QueryRow(`SELECT COALESCE(b.warehouse,'') FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND b.product=? AND x.quantity>0 AND b.status='available' ORDER BY x.id LIMIT 1`, o.actor.Org, order, product).Scan(&w)
	return w
}

// releaseOrder creates a shipment for every fully reserved line that has none yet; the shipments of
// one order, site and day share a delivery number.
func (o Operation) releaseOrder(r Record) error {
	pool, e := o.reservedPool(r)
	if e != nil {
		return e
	}
	existing, e := recordsWhere(o.db, `org=? AND kind='shipments' AND parent=? AND status!='cancelled'`, r.Org, r.ID)
	if e != nil {
		return e
	}
	groups := map[string]string{}
	planned := map[string]int64{}
	for _, s := range existing {
		if str(s.Data, "delivery") != "" && contains([]string{"planned", "picking", "packed"}, s.Status) {
			groups[str(s.Data, "site")+"|"+str(s.Data, "due")] = str(s.Data, "delivery")
		}
		if s.Status != "delivered" {
			planned[str(s.Data, "line")] += num(s.Data, "quantity")
		}
	}
	made := 0
	for _, l := range objects(r.Data, "lines") {
		need := num(l, "quantity") - num(l, "delivered") - planned[str(l, "id")]
		product := str(l, "product")
		if need <= 0 || pool[product] < need {
			continue
		}
		due := lineDue(r, l)
		key := str(l, "site") + "|" + due
		if groups[key] == "" {
			if groups[key], e = nextNumber(o.db, r.Org, "deliveries"); e != nil {
				return e
			}
		}
		pool[product] -= need
		data := Object{"order": r.ID, "line": str(l, "id"), "product": product, "site": str(l, "site"), "quantity": need, "due": due, "delivery": groups[key], "released": true}
		if w := o.batchWarehouse(r.ID, product); w != "" {
			data["warehouse"] = w
		}
		if _, e = o.addNumbered("shipments", joined(o.nameOf(r.Customer), o.siteName(r, str(l, "site"))), "planned", r.ID, r.Customer, "", data); e != nil {
			return e
		}
		made++
	}
	if made == 0 {
		return fail(409, "nothingToRelease", say("No line is fully reserved and still without a delivery. Allocate stock first.", "Ingen linje er fullt reservert og uten levering. Reserver varer først."))
	}
	r.Data["releasedAt"] = now()
	return nil
}

// pickLines are the reserved batches of a shipment, oldest received first: the quantity to pick
// from each batch and where it lies. A held batch is listed with nothing to pick.
func pickLines(db DB, s Record) ([]Object, error) {
	rows, e := db.Query(`SELECT x.batch,x.quantity,b.status,COALESCE(json_extract(b.data,'$.bin'),''),COALESCE(b.warehouse,''),b.title,
		COALESCE((SELECT min(m.id) FROM movements m WHERE m.org=x.org AND m.batch=x.batch),0) AS first
		FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND b.product=? AND x.quantity>0 ORDER BY first,x.batch`, s.Org, s.Parent, str(s.Data, "product"))
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	picked := map[string]int64{}
	for _, p := range objects(s.Data, "picks") {
		picked[str(p, "batch")] += num(p, "quantity")
	}
	remaining := num(s.Data, "quantity")
	out := []Object{}
	for rows.Next() {
		var batch, status, bin, warehouse, title string
		var q, first int64
		if e = rows.Scan(&batch, &q, &status, &bin, &warehouse, &title, &first); e != nil {
			return nil, e
		}
		take := int64(0)
		if status == "available" {
			take = min(q, remaining)
			remaining -= take
		}
		out = append(out, Object{"shipment": s.ID, "batch": batch, "batchNumber": batchNumber(db, s.Org, batch), "batchTitle": title, "bin": bin, "warehouse": warehouse, "reserved": q, "toPick": take, "picked": picked[batch], "held": status != "available", "heldStatus": status})
	}
	return out, rows.Err()
}

func (o Operation) startPick(r Record) (Record, error) {
	lines, e := pickLines(o.db, r)
	if e != nil {
		return r, e
	}
	r.Status = "picking"
	r.Data["pickStartedBy"] = o.actor.ID
	r.Data["pickStartedAt"] = now()
	r.Data["pickLines"] = lines
	return r, o.save(&r)
}

// heldReserved reports whether the order holds reservations on a batch that is not available.
func (o Operation) heldReserved(r Record) bool {
	var n int
	_ = o.db.QueryRow(`SELECT count(*) FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND b.product=? AND x.quantity>0 AND b.status!='available'`, r.Org, r.Parent, str(r.Data, "product")).Scan(&n)
	return n > 0
}

// packPicks validates `picks` of pack and, below the shipment quantity, applies the short rule:
// `short = backorder` keeps the picked sum and plans the rest as a new shipment, anything else is
// refused with shortPick.
func (o Operation) packPicks(r Record, order Record) (Record, error) {
	f := o.command.Fields
	var picks []pickInput
	if e := json.Unmarshal([]byte(f["picks"]), &picks); e != nil || len(picks) == 0 {
		return r, invalid("picks", say("Send the picks as a JSON list of batch and quantity.", "Send plukket som en JSON-liste med parti og antall."))
	}
	var sum int64
	merged := []Object{}
	seen := map[string]bool{}
	for _, p := range picks {
		var q int64
		var status, product string
		if e := o.db.QueryRow(`SELECT x.quantity,b.status,b.product FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND x.batch=?`, r.Org, order.ID, p.Batch).Scan(&q, &status, &product); e != nil || product != str(r.Data, "product") {
			return r, invalid("picks", say("A picked batch is not reserved for this order.", "Et plukket parti er ikke reservert til denne ordren."))
		}
		if seen[p.Batch] || p.Quantity < 0 || p.Quantity > q {
			return r, invalid("picks", say("A pick is above what is reserved on its batch, or repeats a batch.", "Et plukk er større enn det som er reservert på partiet, eller partiet er oppgitt to ganger."))
		}
		seen[p.Batch] = true
		if p.Quantity == 0 {
			continue
		}
		if status != "available" {
			return r, fail(409, "heldBatch", say("Batch ", "Partiet ")+batchNumber(o.db, r.Org, p.Batch)+say(" is on hold and cannot be picked. Resolve the hold first.", " er sperret og kan ikke plukkes. Avklar sperren først."))
		}
		sum += p.Quantity
		merged = append(merged, Object{"batch": p.Batch, "quantity": p.Quantity})
	}
	q := num(r.Data, "quantity")
	switch {
	case sum > q:
		return r, invalid("picks", say("The picks are above the shipment quantity.", "Plukket er større enn antallet i forsendelsen."))
	case sum < q && f["short"] != "backorder":
		return r, fail(409, "shortPick", sayf("%d of %s picked. Choose to backorder the rest or wait for the goods.", "%d av %s er plukket. Velg om resten skal bli en ny levering eller vente på varene.", sum, unitsOf(q)))
	case sum < q && strings.TrimSpace(f["reason"]) == "":
		return r, invalid("reason", say("Say why fewer units were picked.", "Si hvorfor færre enheter ble plukket."))
	case sum == 0:
		return r, invalid("picks", say("Nothing was picked.", "Ingenting ble plukket."))
	}
	if sum < q {
		rest := clone(r.Data)
		for _, k := range []string{"picks", "pickLines", "pickEvidence", "pickStartedBy", "pickStartedAt", "short"} {
			delete(rest, k)
		}
		rest["quantity"], rest["backorderOf"] = q-sum, r.ID
		if _, e := o.addNumbered("shipments", aboutOf(r), "planned", r.Parent, r.Customer, "", rest); e != nil {
			return r, e
		}
		r.Data["quantity"], r.Data["short"] = sum, true
		order.Data["short"] = true
		if e := o.save(&order); e != nil {
			return r, e
		}
	}
	r.Data["picks"] = merged
	r.Status = "packed"
	r.Data["pickEvidence"] = f["reason"]
	return r, o.save(&r)
}

// shipmentPicks are the batches dispatch consumes: the confirmed picks, else first in, first out.
func (o Operation) shipmentPicks(r Record, order Record) ([]Object, int64, error) {
	if picks := objects(r.Data, "picks"); len(picks) > 0 {
		items := []Object{}
		var total int64
		for _, p := range picks {
			var id string
			if e := o.db.QueryRow(`SELECT id FROM reservations WHERE org=? AND order_id=? AND batch=?`, r.Org, order.ID, str(p, "batch")).Scan(&id); e != nil {
				return nil, 0, fail(409, "stockUnavailable", say("A picked batch is no longer reserved for this order.", "Et plukket parti er ikke lenger reservert til denne ordren."))
			}
			items = append(items, Object{"id": id, "batch": str(p, "batch"), "quantity": num(p, "quantity")})
			total += num(p, "quantity")
		}
		return items, total, nil
	}
	return o.eligibleReservations(order.ID, str(r.Data, "product"))
}

// ---- the group command

// deliveryCommand answers POST P/deliveries/{number}/commands: the same action on every shipment of
// the group inside the request's transaction, so a refusal names the shipment and changes none.
func (s *Store) deliveryCommand(c *klar.Ctx[*Member]) (any, error) {
	var cmd Command
	if e := c.Decode(&cmd); e != nil {
		return nil, e
	}
	if cmd.ID != c.R.Header.Get("Idempotency-Key") {
		return nil, invalid("command", say("The command id must be the request's Idempotency-Key.", "Kommandoens id må være lik forespørselens Idempotency-Key."))
	}
	if permission := "shipments." + cmd.Action; true {
		if _, known := permissions[permission]; known {
			if c.Require(permission) != nil {
				return nil, forbidden(permission)
			}
		}
	}
	out, e := executeGroup(c.DB, c.User.Actor, c.R.PathValue("number"), cmd)
	if e != nil {
		return nil, e
	}
	return out, c.Audit("shipments."+cmd.Action, "shipments", out.Record, c.User.Name+": delivery "+c.R.PathValue("number")+" "+cmd.Action, nil)
}

// executeGroup runs one action on every shipment of a delivery group; the revision of the command
// is not used (the group has none), each shipment is taken at its current one.
func executeGroup(tx DB, a Actor, number string, c Command) (Outcome, error) {
	list, e := groupMembers(tx, a.Org, number)
	if e != nil {
		return Outcome{}, e
	}
	if len(list) == 0 {
		return Outcome{}, fail(404, "notFound", say("No delivery has this number.", "Ingen levering har dette nummeret."))
	}
	var out Outcome
	ids := []string{}
	for i, s := range list {
		if s.Status == "cancelled" {
			continue
		}
		part := c
		part.ID, part.Revision = fmt.Sprintf("%s-%d", c.ID, i+1), s.Revision
		if len(c.ID) < 8 {
			part.ID = c.ID
		}
		o, e := executeIn(tx, a, "shipments", s.ID, part)
		if e != nil {
			if p, ok := e.(*Problem); ok {
				q := *p
				q.Message = fmt.Sprintf("%s: %s", s.Title, p.Message)
				return out, &q
			}
			return out, e
		}
		ids = append(ids, o.Record)
		out = o
	}
	if len(ids) == 0 {
		return out, fail(409, "transition", say("Every shipment of this delivery is cancelled.", "Alle forsendelsene i denne leveringen er avbestilt."))
	}
	out.Command, out.Records = c.ID, &ids
	out.Message = sayf("Delivery %s: %s saved.", "Levering %s: %s lagret.", deliveryNumber(tx, list[0]), oneOrMany(len(ids), say("1 shipment", "1 forsendelse"), sayf("%d shipments", "%d forsendelser", len(ids))))
	return out, nil
}

// ---- the board and the pick list

type shipmentEntry struct {
	Rec       Record
	Warehouse string
}

// shipmentsOn lists the shipments of a day (due) in a warehouse, scoped to the member's warehouses.
func (c *Ctx) shipmentsOn(states []string) ([]shipmentEntry, string, error) {
	q := c.r.URL.Query()
	db, day := c.s.store.db, q.Get("date")
	if day == "" {
		day = clock().UTC().Format("2006-01-02")
	}
	own := memberWarehouses(db, c.a)
	quoted := make([]string, len(states))
	for i, s := range states {
		quoted[i] = "'" + s + "'"
	}
	list, e := recordsWhere(db, `org=? AND kind='shipments' AND status IN (`+strings.Join(quoted, ",")+`) AND json_extract(data,'$.due')=? ORDER BY id`, c.a.Org, day)
	if e != nil {
		return nil, day, e
	}
	out := []shipmentEntry{}
	for _, s := range list {
		w := str(s.Data, "warehouse")
		if w == "" {
			var first string
			_ = db.QueryRow(`SELECT COALESCE(b.warehouse,'') FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND b.product=? ORDER BY x.id LIMIT 1`, s.Org, s.Parent, str(s.Data, "product")).Scan(&first)
			w = first
		}
		if (len(own) > 0 && w != "" && !contains(own, w)) || (q.Get("warehouse") != "" && w != q.Get("warehouse")) {
			continue
		}
		out = append(out, shipmentEntry{s, w})
	}
	return out, day, nil
}

var boardColumns = []string{"planned", "picking", "packed", "dispatched", "delivered"}

// deliveryBoard answers GET P/shipments/board?warehouse=&date=: one card per delivery group.
func (c *Ctx) deliveryBoard() (any, error) {
	list, day, e := c.shipmentsOn(boardColumns)
	if e != nil {
		return nil, e
	}
	db := c.s.store.db
	type group struct {
		Delivery string
		Items    []shipmentEntry
	}
	order := []string{}
	groups := map[string]*group{}
	for _, s := range list {
		key := firstNonEmpty(str(s.Rec.Data, "delivery"), s.Rec.ID)
		if groups[key] == nil {
			groups[key] = &group{Delivery: key}
			order = append(order, key)
		}
		groups[key].Items = append(groups[key].Items, s)
	}
	cards := []Object{}
	for _, key := range order {
		g := groups[key]
		first := g.Items[0].Rec
		state, qty := first.Status, int64(0)
		members := []Object{}
		held := ""
		for _, s := range g.Items {
			if indexOf(boardColumns, s.Rec.Status) < indexOf(boardColumns, state) {
				state = s.Rec.Status
			}
			qty += num(s.Rec.Data, "quantity")
			members = append(members, Object{"id": s.Rec.ID, "title": s.Rec.Title, "status": s.Rec.Status, "revision": s.Rec.Revision, "quantity": num(s.Rec.Data, "quantity"), "product": str(s.Rec.Data, "product")})
			if s.Rec.Status == "planned" || s.Rec.Status == "picking" {
				var n int
				_ = db.QueryRow(`SELECT count(*) FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND b.product=? AND x.quantity>0 AND b.status!='available'`, s.Rec.Org, s.Rec.Parent, str(s.Rec.Data, "product")).Scan(&n)
				if n > 0 {
					held = say("A batch of ", "Et parti av ") + s.Rec.Title + say(" is on hold.", " er sperret.")
				}
			}
		}
		orderTitle, customer := "", ""
		if o, e := recordByID(db, first.Org, first.Parent); e == nil {
			orderTitle = o.Title
		}
		if cu, e := recordByID(db, first.Org, first.Customer); e == nil {
			customer = cu.Title
		}
		cards = append(cards, Object{"delivery": g.Delivery, "number": deliveryNumber(db, first), "order": first.Parent, "orderTitle": orderTitle, "customerTitle": customer, "site": siteName(db, first.Org, first.Customer, str(first.Data, "site")), "due": str(first.Data, "due"), "status": state, "lines": len(g.Items), "quantity": qty, "shipments": members, "held": held, "warehouse": g.Items[0].Warehouse})
	}
	return Object{"date": day, "columns": boardColumns, "groups": cards, "wip": Object{"picking": 8}}, nil
}

func indexOf(list []string, v string) int {
	for i, x := range list {
		if x == v {
			return i
		}
	}
	return len(list)
}

// pickList answers GET P/shipments/pick?warehouse=&date=: every pick line of the planned and
// picking shipments of the day in bin order.
func (c *Ctx) pickList() (any, error) {
	list, day, e := c.shipmentsOn([]string{"planned", "picking"})
	if e != nil {
		return nil, e
	}
	db := c.s.store.db
	rows := []Object{}
	for _, s := range list {
		lines, e := pickLines(db, s.Rec)
		if e != nil {
			return nil, e
		}
		productTitle, sku, ean := "", "", ""
		if p, e := recordByID(db, s.Rec.Org, str(s.Rec.Data, "product")); e == nil {
			productTitle, sku, ean = p.Title, str(p.Data, "sku"), productEAN(p.Data)
		}
		orderTitle := ""
		if o, e := recordByID(db, s.Rec.Org, s.Rec.Parent); e == nil {
			orderTitle = o.Title
		}
		for _, l := range lines {
			l["shipmentTitle"], l["status"], l["delivery"] = s.Rec.Title, s.Rec.Status, deliveryNumber(db, s.Rec)
			l["order"], l["orderTitle"], l["site"] = s.Rec.Parent, orderTitle, siteName(db, s.Rec.Org, s.Rec.Customer, str(s.Rec.Data, "site"))
			l["product"], l["productTitle"], l["sku"], l["ean"] = str(s.Rec.Data, "product"), productTitle, sku, ean
			l["aisle"] = strings.SplitN(str(l, "bin"), "-", 2)[0]
			rows = append(rows, l)
		}
	}
	sort.SliceStable(rows, func(i, j int) bool {
		if a, b := str(rows[i], "bin"), str(rows[j], "bin"); a != b {
			return a < b
		}
		return str(rows[i], "shipment") < str(rows[j], "shipment")
	})
	return Object{"date": day, "items": rows, "total": len(rows)}, nil
}

// deliveryNote answers GET P/deliveries/{number}: the delivery note of a group, with the batch
// numbers picked or dispatched and the language of the customer.
func (c *Ctx) deliveryNote() (any, error) {
	db, number := c.s.store.db, c.r.PathValue("number")
	list, e := groupMembers(db, c.a.Org, number)
	if e != nil {
		return nil, e
	}
	if len(list) == 0 {
		return nil, fail(404, "notFound", say("No delivery has this number.", "Ingen levering har dette nummeret."))
	}
	first := list[0]
	if _, e = authorized(db, c.a, first.ID); e != nil {
		return nil, e
	}
	language, customer := "en", ""
	if cu, e := recordByID(db, first.Org, first.Customer); e == nil {
		customer = cu.Title
		if l := str(cu.Data, "language"); l == "nb" || l == "en" {
			language = l
		}
	}
	orderTitle := ""
	if o, e := recordByID(db, first.Org, first.Parent); e == nil {
		orderTitle = o.Title
	}
	lines := []Object{}
	for _, s := range list {
		if s.Status == "cancelled" {
			continue
		}
		batches := []Object{}
		source := objects(s.Data, "allocations")
		if len(source) == 0 {
			source = objects(s.Data, "picks")
		}
		if len(source) == 0 {
			pl, _ := pickLines(db, s)
			for _, l := range pl {
				if num(l, "toPick") > 0 {
					source = append(source, Object{"batch": str(l, "batch"), "quantity": num(l, "toPick")})
				}
			}
		}
		for _, b := range source {
			batches = append(batches, Object{"batch": batchNumber(db, s.Org, str(b, "batch")), "quantity": num(b, "quantity")})
		}
		productTitle, sku := "", ""
		if p, e := recordByID(db, s.Org, str(s.Data, "product")); e == nil {
			productTitle, sku = p.Title, str(p.Data, "sku")
		}
		lines = append(lines, Object{"shipment": s.ID, "number": s.numberIn(db), "product": productTitle, "sku": sku, "quantity": num(s.Data, "quantity"), "status": s.Status, "batches": batches})
	}
	return Object{"number": deliveryNumber(db, first), "order": orderTitle, "customer": customer, "language": language, "site": siteName(db, first.Org, first.Customer, str(first.Data, "site")), "due": str(first.Data, "due"), "lines": lines, "printedAt": now()}, nil
}

// deliveryNumber is what people call a delivery: the number of its group, else of its one shipment.
func deliveryNumber(db DB, s Record) string {
	return firstNonEmpty(str(s.Data, "delivery"), s.numberIn(db), s.ID)
}

// batchNumber is what stands on the label of a batch.
func batchNumber(db DB, org, id string) string {
	return firstNonEmpty(Record{ID: id, Org: org}.numberIn(db), id)
}

// groupMembers are the shipments of a delivery group; a shipment without a number is its own group,
// named by its id.
func groupMembers(db DB, org, number string) ([]Record, error) {
	list, e := recordsWhere(db, `org=? AND kind='shipments' AND json_extract(data,'$.delivery')=? ORDER BY id`, org, number)
	if e != nil || len(list) > 0 {
		return list, e
	}
	return recordsWhere(db, `org=? AND kind='shipments' AND id=?`, org, number)
}
