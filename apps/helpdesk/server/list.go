package main

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
)

// ---- lists: one query contract, one SQL builder (COMMON 1.12) ----

// listSpec describes one list. columns, from and sorts are written by the programmer and
// never come from the request; text from the request reaches SQL only as an argument.
type listSpec struct {
	columns, from           string
	sorts                   map[string]string // request key -> SQL expression
	defaultSort, defaultDir string
	where                   []string
	args                    []any
	page, pageSize          int
	order                   string
}

// ListPage is the answer of every list.
type ListPage struct {
	Items    []any `json:"items"`
	Total    int   `json:"total"`
	Page     int   `json:"page"`
	PageSize int   `json:"pageSize"`
}

func (l *listSpec) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

// like adds a text search over the columns; % _ and \ in the text are escaped.
func (l *listSpec) like(q string, columns ...string) {
	if q == "" {
		return
	}
	var parts []string
	var args []any
	for _, col := range columns {
		parts = append(parts, col+` LIKE ? ESCAPE '\'`)
		args = append(args, likePattern(q))
	}
	l.and("("+strings.Join(parts, " OR ")+")", args...)
}

// in adds `column IN (?, ?, ...)`, one placeholder per value.
func (l *listSpec) in(column string, values []string) {
	if len(values) == 0 {
		return
	}
	l.and(column+" IN ("+placeholders(len(values))+")", anySlice(values)...)
}

func likePattern(q string) string {
	r := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return "%" + r.Replace(q) + "%"
}

func csv(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func anySlice(s []string) []any {
	out := make([]any, len(s))
	for i, v := range s {
		out[i] = v
	}
	return out
}

func parseID(v string) (int64, error) { return strconv.ParseInt(v, 10, 64) }

// intList reads a comma-separated list of numbers; ok is false for anything else.
func intList(v string) ([]any, bool) {
	var out []any
	for _, p := range csv(v) {
		n, err := strconv.ParseInt(p, 10, 64)
		if err != nil {
			return nil, false
		}
		out = append(out, n)
	}
	return out, len(out) > 0
}

// oneOf validates a comma-separated filter against the allowed values: an unknown value
// is 422 with the parameter name.
func (c *Ctx) oneOf(param string, allowed []string) ([]string, error) {
	v := c.query(param)
	if v == "" {
		return nil, nil
	}
	list := csv(v)
	for _, s := range list {
		if !contains(allowed, s) {
			return nil, oneInvalid(param, c.say("Unknown value "+s+".", "Ukjent verdi "+s+"."))
		}
	}
	return list, nil
}

// parseList reads page, pageSize, sort and dir; the sort key is looked up in the map and
// the order always ends with the primary key, so paging is stable.
func (c *Ctx) parseList(l *listSpec) error {
	l.page, l.pageSize = 1, 25
	var err error
	if v := c.query("page"); v != "" {
		if l.page, err = strconv.Atoi(v); err != nil || l.page < 1 {
			return oneInvalid("page", c.say("Page must be 1 or more.", "Side må være 1 eller mer."))
		}
	}
	if v := c.query("pageSize"); v != "" {
		if l.pageSize, err = strconv.Atoi(v); err != nil || l.pageSize < 1 || l.pageSize > 200 {
			return oneInvalid("pageSize", c.say("Page size must be between 1 and 200.", "Sidestørrelsen må være mellom 1 og 200."))
		}
	}
	key, dir := l.defaultSort, l.defaultDir
	if v := c.query("sort"); v != "" {
		key = v
	}
	if v := c.query("dir"); v != "" {
		dir = v
	}
	expr, ok := l.sorts[key]
	if !ok {
		return oneInvalid("sort", c.say("Cannot sort by "+key+".", "Kan ikke sortere etter "+key+"."))
	}
	if dir != "asc" && dir != "desc" {
		return oneInvalid("dir", c.say("Direction must be asc or desc.", "Retningen må være asc eller desc."))
	}
	d := strings.ToUpper(dir)
	l.order = " ORDER BY " + expr + " " + d + ", " + l.sorts["id"] + " " + d
	return nil
}

// dateRange applies from and to (YYYY-MM-DD, both days included) to a stored-moment column.
func (c *Ctx) dateRange(l *listSpec, column string) error {
	if v := c.query("from"); v != "" {
		t, err := time.Parse("2006-01-02", v)
		if err != nil {
			return oneInvalid("from", c.say("Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD."))
		}
		l.and(column+">=?", stamp(t))
	}
	if v := c.query("to"); v != "" {
		t, err := time.Parse("2006-01-02", v)
		if err != nil {
			return oneInvalid("to", c.say("Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD."))
		}
		l.and(column+"<?", stamp(t.AddDate(0, 0, 1)))
	}
	return nil
}

// paged runs the count and the page of a parsed list.
func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*ListPage, error) {
	clause := ""
	if len(l.where) > 0 {
		clause = " WHERE " + strings.Join(l.where, " AND ")
	}
	var total int
	if err := c.db.QueryRow(`SELECT COUNT(*)`+l.from+clause, l.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, l.args...), l.pageSize, (l.page-1)*l.pageSize)
	rows, err := c.db.Query(`SELECT `+l.columns+l.from+clause+l.order+" LIMIT ? OFFSET ?", args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []any{}
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, item)
	}
	return &ListPage{Items: items, Total: total, Page: l.page, PageSize: l.pageSize}, rows.Err()
}

// ---- the ticket list's filters ----

var ticketSorts = map[string]string{
	"id": "t.id", "subject": "t.subject COLLATE NOCASE", "status": "t.status",
	"priority": "CASE t.priority WHEN 'urgent' THEN 4 WHEN 'high' THEN 3 WHEN 'normal' THEN 2 ELSE 1 END",
	"queue":    "qu.name", "assignee": "u.name", "customer": "cu.name COLLATE NOCASE", "org": "o.name",
	"topic": "tp.name COLLATE NOCASE", "created": "t.created_at", "updated": "t.updated_at", "due": "t.next_due_at",
}

func (c *Ctx) ticketFilter(l *listSpec) error {
	numbers := func(param, column string) error {
		v := c.query(param)
		if v == "" {
			return nil
		}
		ids, ok := intList(v)
		if !ok {
			return oneInvalid(param, c.say("Use a list of numbers.", "Bruk en liste med tall."))
		}
		l.and(column+" IN ("+placeholders(len(ids))+")", ids...)
		return nil
	}
	statuses, err := c.oneOf("status", allStatuses)
	if err != nil {
		return err
	}
	l.in("t.status", statuses)
	priorities, err := c.oneOf("priority", allPriorities)
	if err != nil {
		return err
	}
	l.in("t.priority", priorities)
	if err = numbers("queue", "t.queue_id"); err != nil {
		return err
	}
	if err = numbers("customer", "t.customer_id"); err != nil {
		return err
	}
	if err = numbers("org", "cu.org_id"); err != nil {
		return err
	}
	if v := c.query("topic"); v != "" { // reason ids; an area id matches all its reasons
		ids, ok := intList(v)
		if !ok {
			return oneInvalid("topic", c.say("Use a list of numbers.", "Bruk en liste med tall."))
		}
		ph := placeholders(len(ids))
		l.and("(t.topic_id IN ("+ph+") OR t.topic_id IN (SELECT id FROM topics WHERE parent_id IN ("+ph+")))", append(append([]any{}, ids...), ids...)...)
	}
	switch v := c.query("assignee"); v {
	case "":
	case "me":
		l.and("t.assignee_id=?", c.user.ID)
	case "none":
		l.and("t.assignee_id IS NULL")
	default:
		n, err := parseID(v)
		if err != nil {
			return oneInvalid("assignee", c.say("Assignee must be me, none or a user id.", "Ansvarlig må være me, none eller en bruker-id."))
		}
		l.and("t.assignee_id=?", n)
	}
	if v := c.query("tag"); v != "" {
		ids, ok := intList(v)
		if !ok {
			return oneInvalid("tag", c.say("Use a list of numbers.", "Bruk en liste med tall."))
		}
		l.and("EXISTS(SELECT 1 FROM ticket_tags tt WHERE tt.ticket_id=t.id AND tt.tag_id IN ("+placeholders(len(ids))+"))", ids...)
	}
	if v := c.query("sla"); v != "" {
		var conds []string
		for _, state := range csv(v) {
			cond, args, ok := slaWhere(state, c.now)
			if !ok {
				return oneInvalid("sla", c.say("SLA must be breached, atRisk, paused, ok, met or missed.", "SLA må være breached, atRisk, paused, ok, met eller missed."))
			}
			conds = append(conds, cond)
			l.args = append(l.args, args...)
		}
		if len(conds) == 0 {
			return oneInvalid("sla", c.say("Choose an SLA state.", "Velg en SLA-tilstand."))
		}
		l.where = append(l.where, "("+strings.Join(conds, " OR ")+")")
	}
	if err = c.dateRange(l, "t.created_at"); err != nil {
		return err
	}
	if v := c.query("q"); v != "" {
		if strings.HasPrefix(v, "#") {
			if n, err := parseID(v[1:]); err == nil {
				l.and("t.id=?", n)
				return nil
			}
		}
		l.like(v, "t.subject", "cu.name", "cu.email", "o.name")
	}
	return nil
}
