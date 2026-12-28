package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Action items (plan X3): what a postmortem asks somebody to do. They are written as rows of the draft
// and stay editable after it is published. Overdue is derived: open with a due date before today.

var (
	itemPriorities = []string{"high", "medium", "low"}
	itemStatuses   = []string{"open", "done", "wontfix"}
)

type actionItem struct {
	ID           int64     `json:"id"`
	PostmortemID int64     `json:"postmortemId"`
	Number       int64     `json:"number"`
	Incident     string    `json:"incident"`
	Team         string    `json:"team"`
	Title        string    `json:"title"`
	Owner        personOut `json:"owner"`
	Due          string    `json:"due"`
	Priority     string    `json:"priority"`
	Status       string    `json:"status"`
	Reason       string    `json:"reason"`
	DoneAt       *int64    `json:"doneAt"`
	Overdue      bool      `json:"overdue"`
	Version      int       `json:"version"`
}

const itemFrom = `action_items x JOIN incidents i ON i.id=x.incident_id JOIN services s ON s.id=i.service_id JOIN teams t ON t.id=s.team_id JOIN users u ON u.id=x.owner_id`
const itemColumns = `x.id,x.postmortem_id,i.number,i.title,t.name,x.title,x.owner_id,u.name,x.due,x.priority,x.status,COALESCE(x.reason,''),x.done_at,x.version`

func (c *Ctx) today() string { return c.Now().In(c.zone()).Format("2006-01-02") }

func (c *Ctx) scanItem(r interface{ Scan(...any) error }) (actionItem, error) {
	var a actionItem
	var done sql.NullString
	err := r.Scan(&a.ID, &a.PostmortemID, &a.Number, &a.Incident, &a.Team, &a.Title, &a.Owner.ID, &a.Owner.Name, &a.Due, &a.Priority, &a.Status, &a.Reason, &done, &a.Version)
	a.DoneAt, a.Overdue = optMillis(done), a.Status == "open" && a.Due < c.today()
	return a, err
}

func (c *Ctx) itemsOfPostmortem(id int64) ([]actionItem, error) {
	rows, err := c.DB.Query(`SELECT `+itemColumns+` FROM `+itemFrom+` WHERE x.postmortem_id=? ORDER BY x.id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []actionItem{}
	for rows.Next() {
		a, err := c.scanItem(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

// itemFields is the whitelist of the list's filter bar (rule=).
var itemFields = map[string]ruleField{
	"status":   {kind: kindChoice, column: "x.status", choices: itemStatuses},
	"priority": {kind: kindChoice, column: "x.priority", choices: itemPriorities},
	"owner":    {kind: kindText, column: "u.name"},
	"team":     {kind: kindText, column: "t.key"},
	"due":      {kind: kindDate, column: "CAST(strftime('%s',x.due) AS INTEGER)"},
	"closed":   {kind: kindDate, column: "CAST(strftime('%s',x.done_at) AS INTEGER)"},
}

func (c *Ctx) itemsList() (*klar.List, error) {
	l := &klar.List{
		Columns: itemColumns, From: itemFrom, Key: "x.id",
		Sorts: map[string]string{
			"title": "x.title COLLATE NOCASE", "incident": "i.number", "owner": "u.name COLLATE NOCASE", "due": "x.due",
			"priority": "CASE x.priority WHEN 'high' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END",
			"next":     "CASE x.status WHEN 'open' THEN 0 ELSE 1 END, x.due", // the default: open first, by due date
			"status":   "CASE x.status WHEN 'open' THEN 0 WHEN 'done' THEN 1 ELSE 2 END",
		},
		Sort: "next",
	}
	l.Search(c.Param("q"), "x.title", "u.name", "i.title", "('INC-'||i.number)")
	return l, c.ruleList(l, itemFields)
}

func (s *Server) listActionItems(c *Ctx) (any, error) {
	l, err := c.itemsList()
	if err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return c.scanItem(rows) })
}

// actionItemSummary is GET /action-items/summary: the three tiles.
func (s *Server) actionItemSummary(c *Ctx) (any, error) {
	var open, overdue, closed, mine int
	err := c.DB.QueryRow(`SELECT COUNT(*) FILTER (WHERE status='open'),COUNT(*) FILTER (WHERE status='open' AND due<?),
COUNT(*) FILTER (WHERE status<>'open' AND done_at>=?),COUNT(*) FILTER (WHERE status='open' AND owner_id=?) FROM action_items`,
		c.today(), stamp(c.Now().Add(-30*24*time.Hour)), c.User.ID).Scan(&open, &overdue, &closed, &mine)
	return map[string]int{"open": open, "overdue": overdue, "closedLast30": closed, "mine": mine}, err
}

func (s *Server) exportActionItems(c *Ctx) (any, error) {
	l, err := c.itemsList()
	if err != nil {
		return nil, err
	}
	var lines []actionItem
	total, err := c.All(l, maxExportRows, func(rows *sql.Rows) error {
		a, err := c.scanItem(rows)
		lines = append(lines, a)
		return err
	})
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "actionItem", "", "Exported the action items", map[string]any{"rows": len(lines)}); err != nil {
		return nil, err
	}
	w := c.csvWriter("pulse-action-items-"+c.Now().UTC().Format("2006-01-02")+".csv", []string{c.Say("Title", "Tittel"), c.Say("Incident", "Hendelse"), c.Say("Team", "Team"),
		c.Say("Owner", "Eier"), c.Say("Due", "Frist"), c.Say("Priority", "Prioritet"), "Status", c.Say("Reason", "Begrunnelse")})
	for _, a := range lines {
		_ = w.Write([]string{csvCell(a.Title), incidentLabel(a.Number), csvCell(a.Team), csvCell(a.Owner.Name), a.Due, a.Priority, a.Status, csvCell(a.Reason)})
	}
	if total > maxExportRows {
		_ = w.Write([]string{c.Say("Cut at 100000 rows.", "Kuttet ved 100000 rader.")})
	}
	return w.file(), nil
}

func (c *Ctx) itemByID(id int64) (actionItem, error) {
	a, err := c.scanItem(c.DB.QueryRow(`SELECT `+itemColumns+` FROM `+itemFrom+` WHERE x.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return a, c.NotFound()
	}
	return a, err
}

type itemBody struct {
	ID       int64  `json:"id"`
	Title    string `json:"title"`
	OwnerID  int64  `json:"ownerId"`
	Due      string `json:"due"`
	Priority string `json:"priority"`
	Status   string `json:"status"`
	Reason   string `json:"reason"`
	Version  int    `json:"version"`
}

// checkItem validates one item; the messages land on prefix+field.
func (c *Ctx) checkItem(b *itemBody, prefix string, f map[string]string) {
	b.Title, b.Reason = strings.TrimSpace(b.Title), strings.TrimSpace(b.Reason)
	if n := utf8.RuneCountInString(b.Title); n < 3 || n > 200 {
		f[prefix+"title"] = c.Say("Use 3 to 200 characters.", "Bruk 3 til 200 tegn.")
	}
	if !c.activeUser(b.OwnerID) {
		f[prefix+"ownerId"] = c.Say("Choose an active person.", "Velg en aktiv person.")
	}
	if _, err := time.Parse("2006-01-02", b.Due); err != nil {
		f[prefix+"due"] = c.Say("Choose a due date.", "Velg en frist.")
	}
	if !slices.Contains(itemPriorities, b.Priority) {
		f[prefix+"priority"] = c.Say("Choose high, medium or low.", "Velg høy, middels eller lav.")
	}
	if !slices.Contains(itemStatuses, b.Status) {
		f[prefix+"status"] = c.Say("Choose open, done or won't fix.", "Velg åpen, ferdig eller gjøres ikke.")
	}
	if b.Status == "wontfix" && b.Reason == "" {
		f[prefix+"reason"] = c.Say("Say why it will not be done.", "Si hvorfor det ikke blir gjort.")
	} else if utf8.RuneCountInString(b.Reason) > 500 {
		f[prefix+"reason"] = c.Say("Use at most 500 characters.", "Bruk høyst 500 tegn.")
	}
	if b.Status != "wontfix" {
		b.Reason = ""
	}
}

// doneStamp keeps the moment an item was closed while its status stays, and clears it on reopen.
func (c *Ctx) doneStamp(old *actionItem, status string) any {
	switch {
	case status == "open":
		return nil
	case old != nil && old.Status == status && old.DoneAt != nil:
		return stamp(time.UnixMilli(*old.DoneAt))
	}
	return stamp(c.Now())
}

func (c *Ctx) saveItem(old *actionItem, b *itemBody) error {
	_, err := c.DB.Exec(`UPDATE action_items SET title=?,owner_id=?,due=?,priority=?,status=?,reason=NULLIF(?,''),done_at=?,version=version+1 WHERE id=?`,
		b.Title, b.OwnerID, b.Due, b.Priority, b.Status, b.Reason, c.doneStamp(old, b.Status), old.ID)
	return err
}

// patchActionItem is PATCH /action-items/:id: the fields sent, with the version the person read. It works
// on a published postmortem too.
func (s *Server) patchActionItem(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.itemByID(id)
	if err != nil {
		return nil, err
	}
	b := itemBody{Title: old.Title, OwnerID: old.Owner.ID, Due: old.Due, Priority: old.Priority, Status: old.Status, Reason: old.Reason}
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this action item first.", "Noen andre endret dette tiltaket først."), Fields: map[string]string{}, Current: old}
	}
	f := map[string]string{}
	c.checkItem(&b, "", f)
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	if err = c.saveItem(&old, &b); err != nil {
		return nil, err
	}
	changes := []map[string]any{}
	add := func(field string, from, to any) {
		if from != to {
			changes = append(changes, map[string]any{"field": field, "from": from, "to": to})
		}
	}
	now, err := c.itemByID(id)
	if err != nil {
		return nil, err
	}
	add("title", old.Title, now.Title)
	add("owner", old.Owner.Name, now.Owner.Name)
	add("due", old.Due, now.Due)
	add("priority", old.Priority, now.Priority)
	add("status", old.Status, now.Status)
	add("reason", old.Reason, now.Reason)
	return now, c.Audit("actionItem.update", "actionItem", fmtID(id), c.User.Name+" changed the action item "+now.Title, map[string]any{"changes": changes})
}

type itemBulkBody struct {
	seen
	Action  string  `json:"action"` // done, open or assign
	IDs     []int64 `json:"ids"`
	Matches bool    `json:"matching"`
	Q       string  `json:"q"`
	Rule    string  `json:"rule"`
	Except  []int64 `json:"except"`
	OwnerID int64   `json:"ownerId"`
}

const bulkItemLimit = 500

// bulkActionItems is POST /action-items/bulk: mark done, reopen or give to another person. The answer
// lists the changed ids. An item that already is so, and an item that will not be done, is left alone by
// "done" and not listed, so an Undo brings back exactly what was.
func (s *Server) bulkActionItems(c *Ctx) (any, error) {
	var b itemBulkBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if !slices.Contains([]string{"done", "open", "assign"}, b.Action) {
		return nil, c.invalid(map[string]string{"action": c.Say("Choose done, open or assign.", "Velg done, open eller assign.")})
	}
	if b.Action == "assign" && !c.activeUser(b.OwnerID) {
		return nil, c.invalid(map[string]string{"ownerId": c.Say("Choose an active person.", "Velg en aktiv person.")})
	}
	ids := b.IDs
	if b.Matches {
		saved := c.R.URL.RawQuery
		c.R.URL.RawQuery = url.Values{"q": {b.Q}, "rule": {b.Rule}}.Encode()
		l, err := c.itemsList()
		c.R.URL.RawQuery = saved
		if err != nil {
			return nil, err
		}
		l.Columns, ids = "x.id", nil
		if _, err = c.All(l, bulkItemLimit+len(b.Except)+1, func(rows *sql.Rows) error {
			var id int64
			if err := rows.Scan(&id); err != nil {
				return err
			}
			if !slices.Contains(b.Except, id) {
				ids = append(ids, id)
			}
			return nil
		}); err != nil {
			return nil, err
		}
	}
	if len(ids) == 0 {
		return nil, c.invalid(map[string]string{"ids": c.Say("Choose action items.", "Velg tiltak.")})
	}
	if len(ids) > bulkItemLimit {
		return nil, c.invalid(map[string]string{"ids": c.Say("A bulk change touches at most 500 action items. Narrow the list.", "En massehandling gjelder høyst 500 tiltak. Snevre inn listen.")})
	}
	done := []int64{}
	for _, id := range ids {
		old, err := c.itemByID(id)
		if err != nil {
			return nil, err
		}
		b2 := itemBody{Title: old.Title, OwnerID: old.Owner.ID, Due: old.Due, Priority: old.Priority, Status: old.Status, Reason: old.Reason}
		if b.Action == "assign" {
			b2.OwnerID = b.OwnerID
		} else {
			b2.Status, b2.Reason = b.Action, ""
		}
		if b2.OwnerID == old.Owner.ID && b2.Status == old.Status || b.Action == "done" && old.Status != "open" {
			continue
		}
		if err = c.saveItem(&old, &b2); err != nil {
			return nil, err
		}
		done = append(done, id)
	}
	if err := c.Audit("actionItem.bulk", "actionItem", "", fmt.Sprintf("%s: %s %d of %d action items", c.User.Name, b.Action, len(done), len(ids)), map[string]any{"action": b.Action, "ids": done}); err != nil {
		return nil, err
	}
	return map[string]any{"done": done, "unchanged": len(ids) - len(done)}, nil
}
