package main

import (
	"database/sql"
	"strings"
)

// memberWarehouses is the warehouse list of a warehouse member (empty: all of them, and for every
// other role).
func memberWarehouses(db DB, a Actor) []string {
	if a.Role != "warehouse" {
		return nil
	}
	var list string
	if e := db.QueryRow(`SELECT warehouses FROM memberships WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&list); e != nil {
		return nil
	}
	var out []string
	for _, w := range strings.Split(list, ",") {
		if w = strings.TrimSpace(w); w != "" {
			out = append(out, w)
		}
	}
	return out
}

// commandWarehouse is the warehouse a stock, receipt, pick, transfer or count command works in
// (H2 rule 3), or "" when the command is not one of those.
func commandWarehouse(db DB, r Record, f map[string]string) string {
	switch r.Kind {
	case "products":
		return f["from"] // only a transfer has one
	case "stock", "transfers", "counts", "shipments", "purchases", "returns":
		if f["warehouse"] != "" && (r.Kind == "purchases" || r.Kind == "returns") {
			return f["warehouse"]
		}
		// The warehouse is a column of the record (the projection of its data).
		var w sql.NullString
		_ = db.QueryRow(`SELECT warehouse FROM records WHERE org=? AND id=?`, r.Org, r.ID).Scan(&w)
		return w.String
	}
	return ""
}

// checkWarehouseScope refuses (403 forbidden, naming the warehouse) a command in a warehouse the
// member does not work in.
func checkWarehouseScope(db DB, a Actor, r Record, c Command) error {
	own := memberWarehouses(db, a)
	if len(own) == 0 {
		return nil
	}
	w := commandWarehouse(db, r, c.Fields)
	if w == "" || contains(own, w) {
		return nil
	}
	name := w
	var title string
	if db.QueryRow(`SELECT title FROM records WHERE org=? AND id=?`, a.Org, w).Scan(&title) == nil && title != "" {
		name = title
	}
	return fail(403, "forbidden", say("Your warehouse list does not include ", "Lagrene dine omfatter ikke ")+name+".")
}

type ledgerLine struct {
	ID       int64  `json:"id"`
	At       string `json:"at"`
	Kind     string `json:"kind"`
	Quantity int64  `json:"quantity"`
	Balance  int64  `json:"balance"`
	Record   string `json:"record"`
	Reason   string `json:"reason"`
	Actor    string `json:"actor"`
	// ActorName is the person's name, for the reader.
	ActorName string `json:"actorName"`
}

type batchReservation struct {
	Order    string `json:"order"`
	Number   string `json:"number"`
	Title    string `json:"title"`
	Quantity int64  `json:"quantity"`
}

type batchShipment struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Status string `json:"status"`
	Order  string `json:"order"`
}

// batchView is the typed block of the batch page (screen 11): the ledger with its running
// balance, and what a hold would affect: the open reservations and the shipments of those
// orders that have not left yet.
func batchView(db DB, a Actor, r Record) (Object, error) {
	org := a.Org
	rows, e := db.Query(`SELECT m.id,m.at,m.kind,m.quantity,m.record,m.reason,m.actor,coalesce(a.name,m.actor) FROM movements m LEFT JOIN memberships a ON a.org=m.org AND a.actor=m.actor WHERE m.org=? AND m.batch=? ORDER BY m.at,m.id`, org, r.ID)
	if e != nil {
		return nil, e
	}
	ledger := []ledgerLine{}
	var balance int64
	for rows.Next() {
		var l ledgerLine
		if e = rows.Scan(&l.ID, &l.At, &l.Kind, &l.Quantity, &l.Record, &l.Reason, &l.Actor, &l.ActorName); e != nil {
			rows.Close()
			return nil, e
		}
		l.ActorName = movedBy(l.ActorName)
		balance += l.Quantity
		l.Balance = balance
		ledger = append(ledger, l)
	}
	rows.Close()
	res, e := db.Query(`SELECT x.order_id,coalesce(json_extract(o.data,'$.number'),''),coalesce(o.title,''),x.quantity FROM reservations x LEFT JOIN records o ON o.id=x.order_id WHERE x.org=? AND x.batch=? AND x.quantity>0 ORDER BY x.order_id`, org, r.ID)
	if e != nil {
		return nil, e
	}
	reservations := []batchReservation{}
	var reserved int64
	for res.Next() {
		var x batchReservation
		if e = res.Scan(&x.Order, &x.Number, &x.Title, &x.Quantity); e != nil {
			res.Close()
			return nil, e
		}
		reserved += x.Quantity
		reservations = append(reservations, x)
	}
	res.Close()
	ship, e := db.Query(`SELECT s.id,s.title,s.status,s.parent FROM records s WHERE s.org=? AND s.kind='shipments' AND s.status IN ('planned','picking','packed') AND s.parent IN (SELECT order_id FROM reservations WHERE org=? AND batch=? AND quantity>0) ORDER BY s.id`, org, org, r.ID)
	if e != nil {
		return nil, e
	}
	shipments := []batchShipment{}
	for ship.Next() {
		var x batchShipment
		if e = ship.Scan(&x.ID, &x.Title, &x.Status, &x.Order); e != nil {
			ship.Close()
			return nil, e
		}
		shipments = append(shipments, x)
	}
	ship.Close()
	var warehouse, warehouseTitle sql.NullString
	_ = db.QueryRow(`SELECT b.warehouse,coalesce(w.title,b.warehouse) FROM records b LEFT JOIN records w ON w.id=b.warehouse WHERE b.org=? AND b.id=?`, org, r.ID).Scan(&warehouse, &warehouseTitle)
	own := memberWarehouses(db, a)
	var product string
	_ = db.QueryRow(`SELECT coalesce(title,'') FROM records WHERE org=? AND id=?`, org, str(r.Data, "product")).Scan(&product)
	return Object{"ledger": ledger, "onHand": balance, "reserved": reserved, "reservations": reservations, "shipments": shipments,
		"inScope": len(own) == 0 || contains(own, warehouse.String), "warehouse": warehouse.String, "warehouseTitle": warehouseTitle.String, "affected": Object{"orders": len(reservations), "units": reserved, "shipments": len(shipments)}, "productTitle": product}, nil
}
