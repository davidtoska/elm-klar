package main

import (
	"database/sql"
	"fmt"
	"time"
)

// What is left of an order after a partial delivery (plan section 5.4). The order keeps its own
// parcels and cash; what a stop has to do is that less what the order's earlier attempts did. The
// expressions need the aliases s (stops) and o (orders).
const (
	restParcels = "MAX(o.parcels-COALESCE((SELECT SUM(p.parcels_done) FROM stops p WHERE p.order_id=s.order_id AND p.attempt<s.attempt),0),1)"
	restCash    = "MAX(o.cod_minor-COALESCE((SELECT SUM(p.cod_collected_minor) FROM stops p WHERE p.order_id=s.order_id AND p.attempt<s.attempt),0),0)"
	restWeight  = "(o.weight_g*" + restParcels + "/MAX(o.parcels,1))"

	// attemptsMade counts the attempts that were recorded, for an order with the alias o.
	attemptsMade = "(SELECT COUNT(*) FROM stops m WHERE m.order_id=o.id AND m.status IN ('delivered','partial','failed'))"
)

// deliveryKinds are the exceptions about parcels that did not reach the recipient.
const deliveryKinds = "'failedDelivery','addressProblem','damaged','refused'"

// partlyDelivered says whether parcels of the order are still to be handled: it stays out after a
// partial delivery until a person decides about the rest.
func partlyDelivered(db querier, o order) (bool, error) {
	if o.Status != "out" {
		return false, nil
	}
	var last string
	err := db.QueryRow("SELECT status FROM stops WHERE order_id=? ORDER BY attempt DESC LIMIT 1", o.ID).Scan(&last)
	if err == sql.ErrNoRows {
		return false, nil
	}
	return last == "partial", err
}

// undelivered says whether an order failed, in full or in part.
func (c *Ctx) undelivered(o order) (bool, error) {
	if o.Status == "failed" {
		return true, nil
	}
	return partlyDelivered(c.db, o)
}

// closeDeliveryExceptions resolves the open delivery exceptions of an order that a person handled on
// the order itself: none of their resolutions could be made any more.
func (c *Ctx) closeDeliveryExceptions(orderID int64, resolution, note string) error {
	now := stamp(c.now())
	_, err := c.db.Exec("UPDATE exceptions SET status='resolved',resolution=?,note=CASE WHEN note='' THEN ? ELSE note END,resolved_at=?,resolved_by=?,version=version+1,updated_at=? "+
		"WHERE order_id=? AND status<>'resolved' AND kind IN ("+deliveryKinds+")", resolution, note, now, c.u.Name, now, orderID)
	return err
}

// nextAttempt answers the attempt number the order's next stop takes: a new one when the current one has a stop.
func (c *Ctx) nextAttempt(o order) (int, error) {
	var taken int
	err := c.db.QueryRow("SELECT COUNT(*) FROM stops WHERE order_id=? AND attempt=?", o.ID, o.Attempts).Scan(&taken)
	if taken > 0 {
		return o.Attempts + 1, err
	}
	return o.Attempts, err
}

// openedAgain finds the open exception of the same kind and record. A stop is one record whatever
// route it is on now, so its exception follows the stop to another route.
func openedAgain(db querier, kind string, refs excRefs) (int64, error) {
	var id int64
	if refs.StopID > 0 {
		err := db.QueryRow("SELECT id FROM exceptions WHERE kind=? AND status<>'resolved' AND stop_id=? ORDER BY id LIMIT 1", kind, refs.StopID).Scan(&id)
		if err != nil {
			return 0, err
		}
		_, err = db.Exec("UPDATE exceptions SET route_id=? WHERE id=? AND COALESCE(route_id,0)<>?", nullable(refs.RouteID), id, refs.RouteID)
		return id, err
	}
	err := db.QueryRow(`SELECT id FROM exceptions WHERE kind=? AND status<>'resolved' AND COALESCE(order_id,0)=? AND COALESCE(stop_id,0)=?
		AND COALESCE(route_id,0)=? AND COALESCE(vehicle_id,0)=? AND COALESCE(driver_id,0)=? ORDER BY id LIMIT 1`,
		kind, refs.OrderID, refs.StopID, refs.RouteID, refs.VehicleID, refs.DriverID).Scan(&id)
	return id, err
}

func attemptsText(number string, made int) (en, nb string) {
	return fmt.Sprintf("Order %s has had %d attempts. Return it to the sender.", number, made), fmt.Sprintf("Ordre %s har hatt %d forsøk. Send den i retur.", number, made)
}

func tooManyAttempts(number string, made int) error {
	en, nb := attemptsText(number, made)
	return apiError(409, "maxAttempts", en, nb)
}

// messageDay writes a date as people read it in the language of the message.
func messageDay(day, lang string) string {
	t, err := time.Parse("2006-01-02", day)
	if err != nil {
		return day
	}
	if lang == "en" {
		return fmt.Sprintf("%d %s %d", t.Day(), t.Month(), t.Year())
	}
	return t.Format("02.01.2006")
}
