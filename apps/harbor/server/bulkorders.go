package main

import (
	"fmt"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// bulkResult is one line of the answer to a bulk action: what happened to one record.
type bulkResult struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Done   bool   `json:"done"`
	Reason string `json:"reason"`
}

type bulkCommand struct {
	ID  string   `json:"id"`
	IDs []string `json:"ids"`
	// Revisions are the ones the person saw. A record that has changed since is refused; one that is
	// not named here is taken as it stands.
	Revisions map[string]int    `json:"revisions"`
	Fields    map[string]string `json:"fields"` // the same for every record
}

// bulk answers POST P/{kind}/bulk/{action} for the pairs routes.go names: the action on every record the
// person picked. Each record is its own unit inside the request's transaction (a savepoint), so a refusal
// names the record and the reason and the others still go through.
func (s *Store) bulk(kind, action string) func(c *klar.Ctx[*Member]) (any, error) {
	return func(c *klar.Ctx[*Member]) (any, error) { return s.runBulk(c, kind, action) }
}

func (s *Store) runBulk(c *klar.Ctx[*Member], kind, action string) (any, error) {
	var in bulkCommand
	if e := c.Decode(&in); e != nil {
		return nil, e
	}
	if in.ID == "" || in.ID != c.R.Header.Get("Idempotency-Key") {
		return nil, invalid("command", say("The command id must be the request's Idempotency-Key.", "Kommandoens id må være lik forespørselens Idempotency-Key."))
	}
	if len(in.IDs) == 0 || len(in.IDs) > 200 {
		return nil, invalid("ids", say("Pick between 1 and 200 records.", "Velg mellom 1 og 200 poster."))
	}
	if _, known := permissions[kind+"."+action]; known {
		if c.Require(kind+"."+action) != nil {
			return nil, forbidden(kind + "." + action)
		}
	}
	results := []bulkResult{}
	done := 0
	for i, id := range in.IDs {
		res := bulkResult{ID: id, Title: id}
		record, e := authorized(c.DB, c.User.Actor, id)
		if e != nil || record.Kind != kind {
			res.Reason = say("No record of this kind has this id.", "Ingen post av denne typen har denne id-en.")
			results = append(results, res)
			continue
		}
		res.Title = record.Title
		revision, seen := in.Revisions[id]
		if !seen {
			revision = record.Revision
		}
		point := fmt.Sprintf("bulk_%d", i)
		if _, e = c.DB.Exec("SAVEPOINT " + point); e != nil {
			return nil, e
		}
		_, e = executeIn(c.DB, c.User.Actor, kind, id, Command{ID: fmt.Sprintf("%s-%d", in.ID, i+1), Action: action, Revision: revision, Fields: in.Fields})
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
		c.Audit(kind+"."+action, kind, in.ID, fmt.Sprintf("%s: %s %d of %d %s", c.User.Name, action, done, len(results), kind), nil)
}
