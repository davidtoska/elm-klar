package main

import (
	"database/sql"
	"fmt"
	"net/url"
	"sort"
)

// POST /api/orders/bulk (plan 6.1, F22): one action on many orders. The target is the ids the
// person picked, or the list's own parameters (`filter`) with the ids taken out (`except`).
// Each order is moved by the same rules as its own action; one that cannot move is skipped
// with a reason and the rest still change.

const bulkCap = 5000

type bulkIn struct {
	Target struct {
		IDs    []int64           `json:"ids"`
		Filter map[string]string `json:"filter"`
		Except []int64           `json:"except"`
	} `json:"target"`
	Action string `json:"action"`
	Value  string `json:"value"`
}

type bulkSkip struct {
	ID     int64  `json:"id"`
	Number string `json:"number"`
	Reason string `json:"reason"`
}

// bulkIDs reads the ids of the target, in the order of the list.
func (s *Server) bulkIDs(c *Ctx, in bulkIn) ([]int64, error) {
	t := in.Target
	if (t.IDs == nil) == (t.Filter == nil) {
		return nil, fieldProblem("target", "Send either ids or a filter.", "Send enten id-er eller et filter.")
	}
	if t.Filter == nil {
		ids := append([]int64{}, t.IDs...)
		if len(ids) > bulkCap {
			return nil, fieldProblem("target", "At most 5 000 orders at a time.", "Høyst 5 000 ordrer om gangen.")
		}
		return ids, nil
	}
	q := url.Values{}
	for k, v := range t.Filter {
		if k == "page" || k == "pageSize" {
			continue
		}
		q.Set(k, v)
	}
	// The list reads its parameters from the request: give it the target's.
	u := *c.r.URL
	u.RawQuery = q.Encode()
	r2 := *c.r
	r2.URL = &u
	c.r, c.R = &r2, &r2
	l, _, _, err := s.orderSpec(c)
	if err != nil {
		return nil, err
	}
	l.Columns = "o.id"
	skip := map[int64]bool{}
	for _, id := range t.Except {
		skip[id] = true
	}
	var ids []int64
	total, err := c.All(l, bulkCap+1, func(rows *sql.Rows) error {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return err
		}
		if !skip[id] {
			ids = append(ids, id)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	if total > bulkCap+len(skip) && len(ids) > bulkCap {
		return nil, fieldProblem("target", "More than 5 000 orders match. Narrow the list first.", "Mer enn 5 000 ordrer treffer. Avgrens listen først.")
	}
	return ids, nil
}

// bulkSame is no reason to skip an order: it already has the value.
const bulkSame = "same"

func (s *Server) ordersBulk(c *Ctx) (any, error) {
	var in bulkIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	switch in.Action {
	case "setDueOn":
		if !isDate(in.Value) || in.Value < s.today() {
			return nil, fieldProblem("value", "Choose today or a later date.", "Velg i dag eller en senere dato.")
		}
	case "setPriority":
		if !contains(orderPriorities, in.Value) {
			return nil, fieldProblem("value", "Choose a priority.", "Velg en prioritet.")
		}
	case "hold":
	case "cancel":
		if !c.u.Can("order.cancel") {
			return nil, apiError(403, "forbidden", "Your role may not cancel orders.", "Rollen din kan ikke kansellere ordrer.")
		}
	default:
		return nil, fieldProblem("action", "Unknown action.", "Ukjent handling.")
	}
	ids, err := s.bulkIDs(c, in)
	if err != nil {
		return nil, err
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	changed, wrote, skipped := 0, 0, []bulkSkip{}
	seen := map[int64]bool{}
	for _, id := range ids {
		if seen[id] {
			continue
		}
		seen[id] = true
		o, err := c.loadOrder(id)
		if err != nil {
			skipped = append(skipped, bulkSkip{ID: id, Reason: "notFound"})
			continue
		}
		reason := c.bulkOne(o, in)
		if reason == bulkSame { // it is as asked for, and nobody's open edit gets a conflict for it
			changed++
			continue
		}
		if reason != "" {
			skipped = append(skipped, bulkSkip{ID: id, Number: o.Number, Reason: reason})
			continue
		}
		changed++
		wrote++
	}
	if wrote == 0 {
		return c.asItIs(map[string]any{"changed": changed, "skipped": skipped}, nil)
	}
	c.audit("order.bulk", "order", 0, fmt.Sprintf("Bulk %s: %d changed, %d skipped", in.Action, changed, len(skipped)), map[string]any{"action": in.Action, "value": in.Value, "changed": changed, "skipped": len(skipped)})
	return map[string]any{"changed": changed, "skipped": skipped}, nil
}

// bulkOne moves one order, or answers why it stays.
func (c *Ctx) bulkOne(o order, in bulkIn) string {
	if c.requireDepot(o.DepotID) != nil {
		return "otherDepot"
	}
	onRoute := contains([]string{"planned", "dispatched", "out"}, o.Status)
	switch in.Action {
	case "setDueOn":
		if onRoute {
			return "plannedOnRoute"
		}
		if o.Status != "new" && o.Status != "on_hold" {
			return "wrongState"
		}
		return c.bulkSet(o, "due_on", in.Value, "dueOn", o.DueOn, "Due date "+o.DueOn+" to "+in.Value)
	case "setPriority":
		if !contains([]string{"new", "planned", "on_hold"}, o.Status) {
			return "wrongState"
		}
		return c.bulkSet(o, "priority", in.Value, "priority", o.Priority, "Priority "+o.Priority+" to "+in.Value)
	case "hold":
		if o.Status != "new" && o.Status != "planned" {
			return "wrongState"
		}
		if c.leaveRoute(o) != nil || c.moveOrder(o, "on_hold", "held", "Put on hold (bulk)", ",route_id=NULL") != nil {
			return "failed"
		}
	case "cancel":
		if !contains([]string{"new", "planned", "on_hold", "failed"}, o.Status) {
			return "wrongState"
		}
		if c.leaveRoute(o) != nil || c.moveOrder(o, "cancelled", "cancelled", "Cancelled (bulk)", "") != nil {
			return "failed"
		}
	}
	return ""
}

func (c *Ctx) bulkSet(o order, column, value, field, from, detail string) string {
	if value == from {
		return bulkSame
	}
	if _, err := c.db.Exec("UPDATE orders SET "+column+"=?,version=version+1,updated_at=? WHERE id=?", value, stamp(c.now()), o.ID); err != nil {
		return "failed"
	}
	if c.orderEvent(o.ID, 0, "edited", detail+" (bulk)") != nil {
		return "failed"
	}
	c.audit("order.update", "order", o.ID, "Order "+o.Number+": "+detail,
		map[string]any{"changes": []map[string]any{{"field": field, "from": from, "to": value}}})
	return ""
}
