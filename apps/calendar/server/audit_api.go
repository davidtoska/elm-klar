package main

// N13b: the audit log for those who may read it: GET api/audit (the list contract) and its CSV.
// The log is not a way around a calendar's sharing: what an event is called and what was changed in
// it leave the server only for a reader who could open the event (rule R10); the row itself, with
// who, when and what kind of change, is always there.

import (
	"database/sql"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"net/url"
	"strconv"
	"strings"
	"time"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/audit", "audit.read", auditRoute},
		{kindRead, "GET", "/api/audit/export.csv", "audit.read", auditCSVRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

// maxAuditCSV is the most rows one file holds; a narrower range gives the rest.
const maxAuditCSV = 50000

type auditRow struct {
	ID, At                                                 int64
	User, UserName, Action, Entity, EntityID, Text, Detail string
}

func (a auditRow) view(readable bool) object {
	view := object{"id": a.ID, "atMs": a.At, "user": a.User, "userName": actorOf(a.UserName, a.Detail), "action": a.Action, "entity": a.Entity,
		"entityId": a.EntityID, "summary": "", "changes": []object{}, "masked": !readable}
	if readable {
		view["summary"], view["changes"] = a.Text, changesOf(a.Detail)
	}
	return view
}

// auditSpec: from and to are days of the reader's zone. A search never matches the summary of an
// event, because the reader might not be allowed to see it.
func auditSpec(c *Ctx) (*listSpec, error) {
	l := &listSpec{columns: "id,at,user_id,user_name,action,entity,entity_id,summary,detail", from: "audit_log",
		defaultSort: "at", defaultDir: "desc", pk: "id", dateColumn: "''",
		sorts:   map[string]string{"at": "at", "user": "fold(user_name)", "action": "action", "entity": "entity"},
		filters: map[string]filterSpec{"entity": {column: "entity"}, "action": {column: "action"}, "user": {column: "user_id"}}}
	query := c.r.URL.Query()
	if q := strings.TrimSpace(query.Get("q")); q != "" {
		like := likePattern(q)
		l.and(`(fold(user_name) LIKE ? ESCAPE '\' OR fold(entity_id) LIKE ? ESCAPE '\' OR (entity<>'event' AND fold(summary) LIKE ? ESCAPE '\'))`, like, like, like)
	}
	loc, err := c.readerZone()
	if err != nil {
		return nil, err
	}
	from, badFrom := time.ParseInLocation("2006-01-02", query.Get("from"), loc)
	to, badTo := time.ParseInLocation("2006-01-02", query.Get("to"), loc)
	if badFrom == nil && badTo == nil && to.Before(from) {
		return nil, fieldProblem(c, map[string]string{"to": c.say("rangeOrder")})
	}
	if badFrom == nil {
		l.and("at>=?", from.UnixMilli())
		query.Del("from")
	}
	if badTo == nil {
		l.and("at<?", to.AddDate(0, 0, 1).UnixMilli())
		query.Del("to")
	}
	query.Del("q")
	c.setQuery(query) // a date that is none stays, and the list contract refuses it by name
	return l, nil
}

// readerZone is the `zone` of the request, or the one of the person's settings.
func (c *Ctx) readerZone() (*time.Location, error) {
	if zone := c.r.URL.Query().Get("zone"); knownZone(zone) {
		return location(zone), nil
	}
	settings, _, err := loadSettings(c)
	return location(settings.Zone), err
}

func (c *Ctx) setQuery(query url.Values) { c.r.URL.RawQuery = query.Encode() }

func scanAudit(rows *sql.Rows) (any, error) {
	var a auditRow
	err := rows.Scan(&a.ID, &a.At, &a.User, &a.UserName, &a.Action, &a.Entity, &a.EntityID, &a.Text, &a.Detail)
	return a, err
}

// readableEvents says which of these events the caller could open with their title: a reader of the
// calendar (a writer, when the event is private) or somebody invited. An id may carry its calendar.
func readableEvents(c *Ctx, items []any) (map[string]bool, error) {
	ids, args := []string{}, []any{}
	readable := map[string]bool{}
	for _, item := range items {
		if a := item.(auditRow); a.Entity == "event" && a.EntityID != "" && !contains(ids, a.EntityID) {
			ids = append(ids, a.EntityID)
			args = append(args, a.EntityID[strings.LastIndex(a.EntityID, "/")+1:])
		}
	}
	if len(ids) == 0 {
		return readable, nil
	}
	owners := []string{}
	for _, id := range ids {
		if cut := strings.LastIndex(id, "/"); cut > 0 {
			owners = append(owners, id[:cut])
		}
	}
	cals, err := readCalendars(c.tx, c.user.Email, owners...)
	if err != nil {
		return nil, err
	}
	rows, err := c.tx.Query(`SELECT e.calendar_id,e.id,e.visibility,EXISTS(SELECT 1 FROM event_attendees a WHERE a.calendar_id=e.calendar_id AND a.event_id=e.id AND a.email=?)
FROM events e WHERE e.id IN (`+strings.TrimSuffix(strings.Repeat("?,", len(args)), ",")+")", append([]any{c.user.Email}, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	seen := map[string]bool{} // an id that two calendars hold must be readable in both
	for rows.Next() {
		var cal, id, visibility string
		var invited bool
		if err = rows.Scan(&cal, &id, &visibility, &invited); err != nil {
			return nil, err
		}
		need := "reader"
		if visibility == "private" {
			need = "writer"
		}
		may := invited || cals[cal] != nil && roleRank[roleOf(cals[cal], &user{Email: c.user.Email})] >= roleRank[need]
		readable[cal+"/"+id] = may
		readable[id] = may && (!seen[id] || readable[id])
		seen[id] = true
	}
	return readable, rows.Err()
}

func auditPage(c *Ctx) (*Page, map[string]bool, error) {
	l, err := auditSpec(c)
	if err != nil {
		return nil, nil, err
	}
	page, err := c.paged(l, scanAudit)
	if err != nil {
		return nil, nil, err
	}
	readable, err := readableEvents(c, page.Items)
	return page, readable, err
}

func (a auditRow) open(readable map[string]bool) bool {
	return a.Entity != "event" || readable[a.EntityID]
}

func auditRoute(c *Ctx) (any, error) {
	page, readable, err := auditPage(c)
	if err != nil {
		return nil, err
	}
	for i, item := range page.Items {
		a := item.(auditRow)
		page.Items[i] = a.view(a.open(readable))
	}
	return page, nil
}

func auditCSVRoute(c *Ctx) (any, error) {
	if err := c.require("export.csv"); err != nil {
		return nil, err
	}
	var out strings.Builder
	out.WriteString("\xef\xbb\xbf")
	w := csv.NewWriter(&out)
	_ = w.Write([]string{c.say("csvTime"), c.say("csvName"), c.say("csvEmail"), c.say("csvAction"), c.say("csvRecord"), c.say("csvRecordID"), c.say("csvSummary")})
	loc, err := c.readerZone()
	if err != nil {
		return nil, err
	}
	asked := c.r.URL.Query()
	asked.Set("pageSize", "200")
	for page, got := 1, 0; got < maxAuditCSV; page++ {
		query, _ := url.ParseQuery(asked.Encode())
		query.Set("page", strconv.Itoa(page))
		c.setQuery(query)
		list, readable, err := auditPage(c)
		if err != nil {
			return nil, err
		}
		for _, item := range list.Items {
			a := item.(auditRow)
			text := ""
			if a.open(readable) {
				text = a.Text
			}
			_ = w.Write([]string{time.UnixMilli(a.At).In(loc).Format("2006-01-02 15:04:05"), csvGuard(actorOf(a.UserName, a.Detail)), csvGuard(a.User), csvGuard(c.actionWord(a.Action)), csvGuard(c.word(entityWords, a.Entity)), csvGuard(a.EntityID), csvGuard(text)})
		}
		if got += len(list.Items); len(list.Items) == 0 || got >= list.Total {
			break
		}
	}
	w.Flush()
	c.w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	c.w.Header().Set("Content-Disposition", `attachment; filename="audit.csv"`)
	return &rawBody{data: []byte(out.String())}, nil
}

// changesOf reads the changes of an audit detail as text, field by field.
func changesOf(detail string) []object {
	changes := []object{}
	var parsed struct {
		Changes []struct {
			Field string `json:"field"`
			From  any    `json:"from"`
			To    any    `json:"to"`
		} `json:"changes"`
	}
	if json.Unmarshal([]byte(detail), &parsed) == nil {
		for _, ch := range parsed.Changes {
			text := diffText
			if ch.Field == "workingHours" {
				text = weekText
			}
			changes = append(changes, object{"field": ch.Field, "before": text(ch.From), "after": text(ch.To)})
		}
	}
	return changes
}

// weekText is a stored week as "1: 08:00-16:00; 2: ...", with the ISO number of the weekday.
func weekText(v any) string {
	raw, _ := json.Marshal(v)
	week := map[string][][2]int{}
	if json.Unmarshal(raw, &week) != nil {
		return diffText(v)
	}
	days := []string{}
	for _, key := range weekdayKeys {
		spans := []string{}
		for _, h := range week[key] {
			spans = append(spans, minuteText(h[0])+"-"+minuteText(h[1]))
		}
		if len(spans) > 0 {
			days = append(days, fmt.Sprintf("%s: %s", key, strings.Join(spans, ", ")))
		}
	}
	return strings.Join(days, "; ")
}
