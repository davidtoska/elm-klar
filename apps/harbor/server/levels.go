package main

import (
	"database/sql"
	"errors"
)

// stock_levels is a table that can always be rebuilt from the ledger (`movements`), the batches,
// the reservations and the open purchases and transfers. Every command collects the (product,
// warehouse) pairs it touched in `o.touched` and rebuilds exactly those rows before it commits.

type pair [2]string // product, warehouse

func (o Operation) touch(product, warehouse string) {
	if o.touched != nil && product != "" {
		o.touched[pair{product, warehouse}] = true
	}
}

// touchBatch marks the pair of a batch (its columns are projected).
func (o Operation) touchBatch(batch string) {
	var product, warehouse string
	if e := o.db.QueryRow(`SELECT product,warehouse FROM records WHERE org=? AND id=?`, o.actor.Org, batch).Scan(&product, &warehouse); e == nil {
		o.touch(product, warehouse)
	}
}

// touchOrder marks every pair an order has reservations in and refreshes the order's lines.
func (o Operation) touchOrder(order string) error {
	rows, e := o.db.Query(`SELECT DISTINCT b.product,b.warehouse FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=?`, o.actor.Org, order)
	if e != nil {
		return e
	}
	for rows.Next() {
		var p, w string
		if e = rows.Scan(&p, &w); e != nil {
			rows.Close()
			return e
		}
		o.touch(p, w)
	}
	rows.Close()
	return refreshOrderReserved(o.db, o.actor.Org, order)
}

// touchRecord marks the pairs a saved record changes: batches, transfers (both ends), purchases.
func (o Operation) touchRecord(r Record) {
	switch r.Kind {
	case "stock":
		o.touch(str(r.Data, "product"), str(r.Data, "warehouse"))
	case "transfers":
		o.touch(str(r.Data, "product"), str(r.Data, "warehouse"))
		o.touch(str(r.Data, "product"), str(r.Data, "source"))
	case "purchases":
		for _, l := range purchaseLinesOf(r) {
			o.touch(str(l, "product"), str(r.Data, "warehouse"))
		}
	}
}

func purchaseLinesOf(r Record) []Object {
	lines := objects(r.Data, "lines")
	if len(lines) == 0 {
		lines = []Object{{"product": str(r.Data, "product")}}
	}
	return lines
}

func (o Operation) flushLevels() error {
	if len(o.touched) == 0 {
		return nil
	}
	pairs := make([]pair, 0, len(o.touched))
	for p := range o.touched {
		pairs = append(pairs, p)
	}
	return recomputeLevels(o.db, o.actor.Org, pairs)
}

const openPurchaseStates = `'placed','acknowledged','delayed','partially received'`

// recomputeLevels rebuilds the rows of the pairs, with each statement prepared once (an order of 250
// lines touches as many pairs). on_hand is every ledger unit of the pair, held the part of it in
// batches that are not available, reserved what reservations hold (their batches come from the
// ledger lines: a batch that holds a reservation has some), incoming what open purchases still
// owe plus transfers in transit toward the warehouse, value the ledger quantity at each
// movement's unit cost. A pair with nothing in it has no row.
func recomputeLevels(db DB, org string, pairs []pair) error {
	// KLAR-GO GAP: a change keeps the statement of an Exec, not of a QueryRow, and klar.DB has no
	// Prepare; the values behind it do. The four reads of a pair are prepared here.
	ready, ok := db.(interface {
		Prepare(string) (*sql.Stmt, error)
	})
	if !ok {
		return errors.New("recomputeLevels: this database value cannot prepare a statement")
	}
	read := make([]*sql.Stmt, len(levelQueries))
	for i, q := range levelQueries {
		statement, e := ready.Prepare(q)
		if e != nil {
			return e
		}
		defer statement.Close()
		read[i] = statement
	}
	const write = `INSERT INTO stock_levels(org,product,warehouse,on_hand,held,reserved,incoming,value) VALUES(?,?,?,?,?,?,?,?)
ON CONFLICT(org,product,warehouse) DO UPDATE SET on_hand=excluded.on_hand,held=excluded.held,reserved=excluded.reserved,incoming=excluded.incoming,value=excluded.value`
	for _, p := range pairs {
		var e error
		var onHand, value, held, reserved, transit, owed int64
		for i, into := range [][]any{{&onHand, &value, &held}, {&reserved}, {&transit}, {&owed}} {
			if e := read[i].QueryRow(org, p[0], p[1]).Scan(into...); e != nil {
				return e
			}
		}
		if onHand == 0 && held == 0 && reserved == 0 && transit+owed == 0 && value == 0 {
			_, e = db.Exec(`DELETE FROM stock_levels WHERE org=? AND product=? AND warehouse=?`, org, p[0], p[1])
		} else {
			_, e = db.Exec(write, org, p[0], p[1], onHand, held, reserved, transit+owed, value)
		}
		if e != nil {
			return e
		}
	}
	return nil
}

// levelQueries take the organisation, the product and the warehouse: the ledger with what is held, what
// reservations hold, transfers in transit (`$.quantity` of a transfer has no column) and open purchases.
var levelQueries = []string{
	`SELECT COALESCE(sum(m.quantity),0), COALESCE(sum(m.quantity*m.unit_cost),0), COALESCE(sum(CASE WHEN b.status!='available' THEN m.quantity ELSE 0 END),0) FROM movements m LEFT JOIN records b ON b.id=m.batch WHERE m.org=? AND m.product=? AND m.warehouse=?`,
	`SELECT COALESCE(sum(x.quantity),0) FROM reservations x JOIN records b ON b.id=x.batch WHERE x.batch IN (SELECT batch FROM movements WHERE org=? AND product=? AND warehouse=?) AND b.status='available'`,
	`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records INDEXED BY records_transfers WHERE org=? AND kind='transfers' AND status='in transit' AND product=? AND warehouse=?`,
	`SELECT COALESCE(sum(max(l.quantity-l.received,0)),0) FROM purchase_lines l JOIN records p ON p.id=l.purchase_id WHERE l.org=? AND l.product=? AND p.warehouse=? AND p.status IN (` + openPurchaseStates + `)`,
}

// recomputeAllLevels rebuilds every row of an organisation (the seed, the backfill, tests).
func recomputeAllLevels(db DB, org string) error {
	if _, e := db.Exec(`DELETE FROM stock_levels WHERE org=?`, org); e != nil {
		return e
	}
	// The same sums as recomputeLevels, for every pair at once (TestLevelsRebuildAllMatchesPairs).
	_, e := db.Exec(`WITH pairs AS (
  SELECT product,warehouse FROM movements WHERE org=?1 AND product!=''
  UNION SELECT product,warehouse FROM records WHERE org=?1 AND kind='transfers' AND product!=''
  UNION SELECT l.product,p.warehouse FROM purchase_lines l JOIN records p ON p.id=l.purchase_id WHERE l.org=?1 AND l.product!=''),
ledger AS (SELECT m.product, m.warehouse, sum(m.quantity) AS q, sum(m.quantity*m.unit_cost) AS v,
  sum(CASE WHEN b.status IS NOT NULL AND b.status!='available' THEN m.quantity ELSE 0 END) AS h
  FROM movements m LEFT JOIN records b ON b.id=m.batch WHERE m.org=?1 GROUP BY m.product, m.warehouse),
claims AS (SELECT b.product, b.warehouse, sum(x.quantity) AS q FROM reservations x JOIN records b ON b.id=x.batch
  WHERE x.org=?1 AND b.status='available' GROUP BY b.product, b.warehouse),
transit AS (SELECT product, warehouse, sum(json_extract(data,'$.quantity')) AS q FROM records
  WHERE org=?1 AND kind='transfers' AND status='in transit' GROUP BY product, warehouse),
owed AS (SELECT l.product, p.warehouse, sum(max(l.quantity-l.received,0)) AS q FROM purchase_lines l JOIN records p ON p.id=l.purchase_id
  WHERE l.org=?1 AND p.status IN (`+openPurchaseStates+`) GROUP BY l.product, p.warehouse),
levels AS (SELECT pairs.product, pairs.warehouse, COALESCE(ledger.q,0) AS on_hand, COALESCE(ledger.h,0) AS held,
  COALESCE(claims.q,0) AS reserved, COALESCE(transit.q,0)+COALESCE(owed.q,0) AS incoming, COALESCE(ledger.v,0) AS value
  FROM pairs
  LEFT JOIN ledger ON ledger.product=pairs.product AND ledger.warehouse=pairs.warehouse
  LEFT JOIN claims ON claims.product=pairs.product AND claims.warehouse=pairs.warehouse
  LEFT JOIN transit ON transit.product=pairs.product AND transit.warehouse=pairs.warehouse
  LEFT JOIN owed ON owed.product=pairs.product AND owed.warehouse=pairs.warehouse)
INSERT INTO stock_levels(org,product,warehouse,on_hand,held,reserved,incoming,value)
SELECT ?1, product, warehouse, on_hand, held, reserved, incoming, value FROM levels
WHERE on_hand!=0 OR held!=0 OR reserved!=0 OR incoming!=0 OR value!=0`, org)
	return e
}
