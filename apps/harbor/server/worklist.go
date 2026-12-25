package main

import (
	"database/sql"
	"net/url"
	"time"
)

// My work (H26, screen 38): what waits for the signed-in person, one by one. An approval is there
// only when the person has a seat in its current step; the rest are the tasks a person owns and
// the exceptions of the role, each counted with the same filters as the lists.

type workItem struct {
	ID       string   `json:"id"`
	Kind     string   `json:"kind"`
	Revision int      `json:"revision"`
	Number   string   `json:"number"`
	Title    string   `json:"title"`
	Status   string   `json:"status"`
	Why      string   `json:"why"`   // approve, change, asked, send, task, late, place, failed, short, return, take-in, to-credit, incident, credit, disputed, shortage, hold
	Party    string   `json:"party"` // the customer or supplier
	Amount   int64    `json:"amount"`
	Currency string   `json:"currency"`
	Owner    string   `json:"owner"`
	Due      string   `json:"due"`
	Since    string   `json:"since"`
	Age      int      `json:"age"` // whole days since
	Actions  []Action `json:"actions"`
	Approval any      `json:"approval,omitempty"`
}

type workSource struct{ why, kind, query string }

// workSources are the lists a role works off, the most urgent first.
var workSources = map[string][]workSource{
	"sales":       {{"asked", "quotations", "quick=asked&owner=me"}, {"send", "quotations", "status=approved&owner=me"}, {"shortage", "orders", "quick=shortage&owner=me"}},
	"commercial":  {{"approve", "quotations", "status=in+review"}, {"approve", "price-changes", "status=in+review"}, {"change", "order-changes", "status=commercial+review"}},
	"procurement": {{"late", "purchases", "quick=late"}, {"place", "purchases", "status=approved"}},
	"warehouse":   {{"failed", "shipments", "quick=failed"}, {"short", "shipments", "quick=short-week"}, {"take-in", "returns", "status=authorized"}, {"count", "counts", "status=open"}},
	"planner":     {{"change", "order-changes", "status=planning+review"}, {"failed", "shipments", "quick=failed"}},
	"quality":     {{"incident", "incidents", "status=open"}, {"return", "returns", "quick=open"}, {"post-count", "counts", "status=counted"}},
	"finance":     {{"approve", "purchases", "status=awaiting+approval"}, {"approve", "credits", "status=awaiting+approval"}, {"approve", "price-changes", "status=in+review"}, {"credit", "orders", "quick=credit"}, {"to-credit", "returns", "status=inspected"}, {"disputed", "invoices", "status=disputed"}},
	"manager":     {{"approve", "quotations", "status=in+review"}, {"approve", "purchases", "status=awaiting+approval"}, {"approve", "credits", "status=awaiting+approval"}, {"approve", "price-changes", "status=in+review"}, {"change", "order-changes", "status=commercial+review&status=planning+review"}, {"post-count", "counts", "status=counted"}, {"hold", "orders", "quick=hold"}},
}

// workLimit is how many of one source the queue takes; `more` says when there were others.
const workLimit = 25

// work answers P/work. An external contact has the portal and an empty queue here.
func (c *Ctx) work() (any, error) {
	items, more, e := c.s.workItems(c.db, c.a, c.s.languageOf(c.r, c.a))
	if e != nil {
		return nil, e
	}
	return Object{"items": items, "more": more}, nil
}

func (s *Server) workItems(db DB, a Actor, language string) ([]workItem, bool, error) {
	items, more, seen := []workItem{}, false, map[string]bool{}
	sources := workSources[a.Role]
	if can(a, "delivery.read") && !external(a) {
		sources = append(append([]workSource{}, sources...), workSource{"task", "work-items", "owner=me&status=ready&status=in+progress&status=blocked"})
	}
	for _, source := range sources {
		v, e := url.ParseQuery(source.query)
		if e != nil {
			return nil, false, e
		}
		if v.Get("owner") == "me" {
			v.Set("owner", a.ID)
		}
		l := recordList(a, source.kind)
		if own := memberWarehouses(db, a); source.kind == "counts" && len(own) > 0 {
			l.WhereIn("warehouse", own)
		}
		if e = l.apply(v, ""); e != nil {
			return nil, false, e
		}
		// The oldest first; an approval without a seat for the person is skipped, so ask for all of them.
		max := workLimit + 1
		if source.why == "approve" || source.why == "change" {
			max = 500
		}
		l.Columns = "id"
		rows, e := l.query(db, "updated,id", max, 0)
		if e != nil {
			return nil, false, e
		}
		ids, e := scanAll(rows, func(rows *sql.Rows) (any, error) {
			var id string
			e := rows.Scan(&id)
			return id, e
		})
		if e != nil {
			return nil, false, e
		}
		taken := 0
		for _, id := range ids {
			if taken == workLimit {
				more = true
				break
			}
			if seen[id.(string)] {
				continue
			}
			item, ok, e := s.workItem(db, a, language, source.why, id.(string))
			if e != nil {
				return nil, false, e
			}
			if ok {
				seen[item.ID] = true
				items = append(items, item)
				taken++
			}
		}
	}
	return items, more, nil
}

// workItem is one record as an item; false when it is an approval the person has no seat in.
func (s *Server) workItem(db DB, a Actor, language, why, id string) (workItem, bool, error) {
	r, e := getRecord(db, a.Org, id)
	if e != nil {
		return workItem{}, false, e
	}
	item := workItem{ID: r.ID, Kind: r.Kind, Revision: r.Revision, Title: r.Title, Status: r.Status, Why: why, Since: r.Updated, Actions: []Action{}}
	e = db.QueryRow(`SELECT r.number,r.amount,r.currency,r.owner,r.date,coalesce(p.title,'') FROM records r LEFT JOIN records p ON p.org=r.org AND p.id=CASE WHEN r.supplier!='' THEN r.supplier ELSE r.customer END WHERE r.org=? AND r.id=?`, a.Org, id).
		Scan(&item.Number, &item.Amount, &item.Currency, &item.Owner, &item.Due, &item.Party)
	if e != nil {
		return workItem{}, false, e
	}
	if since, e := time.Parse(time.RFC3339, r.Updated); e == nil {
		item.Age = max(0, int(clock().Sub(since).Hours()/24))
	}
	if why == "change" && r.CreatedBy == a.ID {
		return workItem{}, false, nil // another person has to look at it
	}
	if why == "approve" {
		view, e := approvalView(db, r, clock())
		if e != nil {
			return workItem{}, false, e
		}
		if !hasSeat(view, a.ID) {
			return workItem{}, false, nil
		}
		item.Approval = view
	}
	visible := projected(a, r)
	for _, action := range actionCatalog(r.Kind) {
		wanted := map[string][]string{"approve": {"approve", "reject"}, "change": {"commercial-review", "planning-review", "reject"}, "task": {"start", "complete"}, "send": {"send"}, "credit": {"release-credit"},
			"place": {"place"}, "take-in": {"receive"}, "to-credit": {"credit"}}[why]
		if contains(wanted, action.ID) && contains(action.Roles, a.Role) && contains(action.States, r.Status) {
			s.fillFields(a, visible, &action)
			item.Actions = append(item.Actions, action.inLanguage(language))
		}
	}
	return item, true, nil
}

// workOutcome answers P/work-outcome/{id}: who changed the record last, how and when. The queue shows it
// for an item another person finished while it was open.
func (c *Ctx) workOutcome() (any, error) {
	r, e := authorized(c.db, c.a, c.params["id"])
	if e != nil {
		return nil, e
	}
	if p := readPermission(r.Kind); p != "" && !can(c.a, p) {
		return nil, forbidden(p)
	}
	history, e := auditEntries(c.db, c.a.Org, r.ID, 20)
	if e != nil {
		return nil, e
	}
	// Newest first. A comment is not a decision.
	out := Object{"id": r.ID, "status": r.Status, "revision": r.Revision, "by": "", "actor": "", "action": "", "at": r.Updated}
	for _, h := range history {
		if h.Action != "comment-shared" && h.Action != "comment-internal" {
			out["by"], out["actor"], out["at"] = h.ActorName, h.Actor, h.At
			out["action"] = actionLabels(c.s.languageOf(c.r, c.a))(r.Kind, h.Action)
			break
		}
	}
	return out, nil
}
