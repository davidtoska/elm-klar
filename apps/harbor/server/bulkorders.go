package main

import (
	"fmt"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// bulkResult is one line of the answer to a bulk release: what happened to one order.
type bulkResult struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Done   bool   `json:"done"`
	Reason string `json:"reason"`
}

type bulkRelease struct {
	ID  string   `json:"id"`
	IDs []string `json:"ids"`
}

// bulkOrders answers POST P/orders/bulk/release and P/orders/bulk/invoice: the action on every order the
// person picked. Each order is its own unit inside the request's transaction (a savepoint), so a refusal
// names the order and the reason and the others still go through.
func (s *Store) bulkOrders(action string) func(c *klar.Ctx[*Member]) (any, error) {
	return func(c *klar.Ctx[*Member]) (any, error) { return s.runBulkOrders(c, action) }
}

func (s *Store) runBulkOrders(c *klar.Ctx[*Member], action string) (any, error) {
	var in bulkRelease
	if e := c.Decode(&in); e != nil {
		return nil, e
	}
	if in.ID == "" || in.ID != c.R.Header.Get("Idempotency-Key") {
		return nil, invalid("command", "The command id must be the request's Idempotency-Key.")
	}
	if len(in.IDs) == 0 || len(in.IDs) > 200 {
		return nil, invalid("ids", "Pick between 1 and 200 orders.")
	}
	if _, known := permissions["orders."+action]; known {
		if e := c.Require("orders." + action); e != nil {
			return nil, e
		}
	}
	results := []bulkResult{}
	done := 0
	for i, id := range in.IDs {
		res := bulkResult{ID: id, Title: id}
		order, e := getRecord(c.DB, c.User.Actor.Org, id)
		if e != nil || order.Kind != "orders" {
			res.Reason = "No order has this id."
			results = append(results, res)
			continue
		}
		res.Title = order.Title
		point := fmt.Sprintf("bulk_release_%d", i)
		if _, e = c.DB.Exec("SAVEPOINT " + point); e != nil {
			return nil, e
		}
		_, e = executeIn(c.DB, c.User.Actor, "orders", id, Command{ID: fmt.Sprintf("%s-%d", in.ID, i+1), Action: action, Revision: order.Revision})
		if e != nil {
			if _, back := c.DB.Exec("ROLLBACK TO " + point); back != nil {
				return nil, back
			}
			c.DB.Exec("RELEASE " + point)
			if p, ok := e.(*Problem); ok {
				res.Reason = p.Message
				results = append(results, res)
				continue
			}
			return nil, e
		}
		if _, e = c.DB.Exec("RELEASE " + point); e != nil {
			return nil, e
		}
		res.Done = true
		done++
		results = append(results, res)
	}
	return map[string]any{"results": results, "done": done, "refused": len(results) - done},
		c.Audit("orders."+action, "orders", in.ID, fmt.Sprintf("%s: %s %d of %d orders", c.User.Name, action, done, len(results)), nil)
}
