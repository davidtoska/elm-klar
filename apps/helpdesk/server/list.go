package main

import (
	"errors"
	"strconv"
	"strings"
	"time"
)

// ---- list with server-side paging, sorting and filtering ----

const nextDue = `CASE WHEN t.first_responded_at IS NULL THEN MIN(t.first_response_due,t.resolution_due) ELSE t.resolution_due END`

var ticketSorts = map[string]string{
	"id": "t.id", "subject": "t.subject COLLATE NOCASE", "status": "t.status",
	"priority": "CASE t.priority WHEN 'urgent' THEN 4 WHEN 'high' THEN 3 WHEN 'normal' THEN 2 ELSE 1 END",
	"queue":    "qu.name", "assignee": "u.name", "customer": "cu.name COLLATE NOCASE", "org": "o.name",
	"created": "t.created_at", "updated": "t.updated_at", "due": nextDue,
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

func (c *Ctx) ticketFilter() (string, []any, error) {
	var where []string
	var args []any
	add := func(cond string, a ...any) { where = append(where, cond); args = append(args, a...) }
	bad := func(field, msg string) (string, []any, error) { return "", nil, oneInvalid(field, msg) }
	if v := c.query("status"); v != "" {
		list := csv(v)
		for _, s := range list {
			if !contains(allStatuses, s) {
				return bad("status", "Unknown status "+s+".")
			}
		}
		add("t.status IN ("+placeholders(len(list))+")", anySlice(list)...)
	}
	if v := c.query("priority"); v != "" {
		list := csv(v)
		for _, s := range list {
			if !contains(allPriorities, s) {
				return bad("priority", "Unknown priority "+s+".")
			}
		}
		add("t.priority IN ("+placeholders(len(list))+")", anySlice(list)...)
	}
	if v := c.query("queue"); v != "" {
		ids, err := intList(v)
		if err != nil {
			return bad("queue", "Queue must be a list of numbers.")
		}
		add("t.queue_id IN ("+placeholders(len(ids))+")", ids...)
	}
	switch v := c.query("assignee"); v {
	case "":
	case "me":
		add("t.assignee_id=?", c.user.ID)
	case "none":
		add("t.assignee_id IS NULL")
	default:
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return bad("assignee", "Assignee must be me, none or a user id.")
		}
		add("t.assignee_id=?", n)
	}
	if v := c.query("tag"); v != "" {
		ids, err := intList(v)
		if err != nil {
			return bad("tag", "Tag must be a list of numbers.")
		}
		add("EXISTS(SELECT 1 FROM ticket_tags tt WHERE tt.ticket_id=t.id AND tt.tag_id IN ("+placeholders(len(ids))+"))", ids...)
	}
	if v := c.query("customer"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return bad("customer", "Customer must be a number.")
		}
		add("t.customer_id=?", n)
	}
	if v := c.query("org"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return bad("org", "Organisation must be a number.")
		}
		add("cu.org_id=?", n)
	}
	now := c.now.Format(timeLayout)
	soon := c.now.Add(time.Hour).Format(timeLayout)
	late := c.now.Add(2 * time.Hour).Format(timeLayout)
	breached := `(t.status IN ('new','open','pending') AND ((t.first_responded_at IS NULL AND t.first_response_due<?) OR t.resolution_due<?))`
	switch v := c.query("sla"); v {
	case "":
	case "breached":
		add(breached, now, now)
	case "atRisk":
		add(`(t.status IN ('new','open','pending') AND NOT `+breached+` AND ((t.first_responded_at IS NULL AND t.first_response_due<?) OR t.resolution_due<?))`, now, now, soon, late)
	case "ok":
		add(`(t.status IN ('new','open','pending') AND NOT ((t.first_responded_at IS NULL AND t.first_response_due<?) OR t.resolution_due<?))`, soon, late)
	default:
		return bad("sla", "SLA must be breached, atRisk or ok.")
	}
	if v := c.query("from"); v != "" {
		add("t.created_at>=?", v)
	}
	if v := c.query("to"); v != "" {
		add("t.created_at<?", v)
	}
	if v := c.query("q"); v != "" {
		if strings.HasPrefix(v, "#") {
			if n, err := strconv.ParseInt(v[1:], 10, 64); err == nil {
				add("t.id=?", n)
				goto done
			}
		}
		add(`(t.subject LIKE ? ESCAPE '\' OR cu.name LIKE ? ESCAPE '\' OR cu.email LIKE ? ESCAPE '\' OR o.name LIKE ? ESCAPE '\')`,
			likePattern(v), likePattern(v), likePattern(v), likePattern(v))
	}
done:
	if len(where) == 0 {
		return "", nil, nil
	}
	return " WHERE " + strings.Join(where, " AND "), args, nil
}

func anySlice(s []string) []any {
	out := make([]any, len(s))
	for i, v := range s {
		out[i] = v
	}
	return out
}

func intList(v string) ([]any, error) {
	var out []any
	for _, p := range csv(v) {
		n, err := strconv.ParseInt(p, 10, 64)
		if err != nil {
			return nil, err
		}
		out = append(out, n)
	}
	if len(out) == 0 {
		return nil, errors.New("empty")
	}
	return out, nil
}

// paging reads page and size, and the sort and dir against a whitelist.
func (c *Ctx) paging(sorts map[string]string, defaultSort, defaultDir string) (page, size int, order string, err error) {
	page, size = 1, 25
	if v := c.query("page"); v != "" {
		if page, err = strconv.Atoi(v); err != nil || page < 1 {
			return 0, 0, "", oneInvalid("page", "Page must be 1 or more.")
		}
	}
	if v := c.query("size"); v != "" {
		if size, err = strconv.Atoi(v); err != nil || size < 1 || size > 200 {
			return 0, 0, "", oneInvalid("size", "Size must be between 1 and 200.")
		}
	}
	key, dir := defaultSort, defaultDir
	if v := c.query("sort"); v != "" {
		key = v
	}
	if v := c.query("dir"); v != "" {
		dir = v
	}
	expr, ok := sorts[key]
	if !ok {
		return 0, 0, "", oneInvalid("sort", "Cannot sort by "+key+".")
	}
	if dir != "asc" && dir != "desc" {
		return 0, 0, "", oneInvalid("dir", "Direction must be asc or desc.")
	}
	idCol := sorts["id"]
	return page, size, " ORDER BY " + expr + " " + strings.ToUpper(dir) + ", " + idCol + " " + strings.ToUpper(dir), nil
}
