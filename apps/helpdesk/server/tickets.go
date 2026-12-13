package main

import (
	"database/sql"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

type TagRef struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	Color string `json:"color"`
}

type Ticket struct {
	ID               int64    `json:"id"`
	Subject          string   `json:"subject"`
	Status           string   `json:"status"`
	Priority         string   `json:"priority"`
	QueueID          int64    `json:"queueId"`
	Queue            string   `json:"queue"`
	AssigneeID       *int64   `json:"assigneeId"`
	Assignee         *string  `json:"assignee"`
	CustomerID       int64    `json:"customerId"`
	Customer         string   `json:"customer"`
	OrgID            int64    `json:"orgId"`
	Org              string   `json:"org"`
	Channel          string   `json:"channel"`
	Tags             []TagRef `json:"tags"`
	CreatedAt        string   `json:"createdAt"`
	UpdatedAt        string   `json:"updatedAt"`
	FirstResponseDue string   `json:"firstResponseDue"`
	ResolutionDue    string   `json:"resolutionDue"`
	FirstRespondedAt *string  `json:"firstRespondedAt"`
	ResolvedAt       *string  `json:"resolvedAt"`
	Revision         int      `json:"revision"`
	Csat             *int     `json:"csat"`
	CsatComment      string   `json:"csatComment"`
	// Sla is "ok", "atRisk", "breached" while the ticket is active and
	// "met" or "missed" once it is solved.
	Sla string `json:"sla"`
}

type Message struct {
	ID         int64  `json:"id"`
	TicketID   int64  `json:"ticketId"`
	AuthorKind string `json:"authorKind"`
	AuthorID   *int64 `json:"authorId"`
	AuthorName string `json:"authorName"`
	Internal   bool   `json:"internal"`
	Body       string `json:"body"`
	CreatedAt  string `json:"createdAt"`
}

type Page[T any] struct {
	Items []T `json:"items"`
	Total int `json:"total"`
	Page  int `json:"page"`
	Size  int `json:"size"`
}

const ticketFrom = ` FROM tickets t JOIN customers cu ON cu.id=t.customer_id JOIN organisations o ON o.id=cu.org_id
 JOIN queues qu ON qu.id=t.queue_id LEFT JOIN users u ON u.id=t.assignee_id `

const ticketColumns = `SELECT t.id,t.subject,t.status,t.priority,t.queue_id,qu.name,t.assignee_id,u.name,t.customer_id,cu.name,cu.org_id,o.name,t.channel,
 t.created_at,t.updated_at,t.first_response_due,t.resolution_due,t.first_responded_at,t.resolved_at,t.revision,t.csat,t.csat_comment`

var activeStatuses = map[string]bool{"new": true, "open": true, "pending": true}
var allStatuses = []string{"new", "open", "pending", "solved", "closed"}
var allPriorities = []string{"low", "normal", "high", "urgent"}
var allChannels = []string{"email", "web", "chat", "phone"}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

type scanner interface{ Scan(...any) error }

func scanTicket(row scanner) (Ticket, error) {
	var t Ticket
	var assigneeID, csat sql.NullInt64
	var assignee, first, resolved sql.NullString
	err := row.Scan(&t.ID, &t.Subject, &t.Status, &t.Priority, &t.QueueID, &t.Queue, &assigneeID, &assignee, &t.CustomerID, &t.Customer, &t.OrgID, &t.Org,
		&t.Channel, &t.CreatedAt, &t.UpdatedAt, &t.FirstResponseDue, &t.ResolutionDue, &first, &resolved, &t.Revision, &csat, &t.CsatComment)
	if err != nil {
		return t, err
	}
	if assigneeID.Valid {
		t.AssigneeID, t.Assignee = &assigneeID.Int64, &assignee.String
	}
	if first.Valid {
		t.FirstRespondedAt = &first.String
	}
	if resolved.Valid {
		t.ResolvedAt = &resolved.String
	}
	if csat.Valid {
		v := int(csat.Int64)
		t.Csat = &v
	}
	t.Tags = []TagRef{}
	return t, nil
}

// slaState derives the SLA label from the stored timestamps. Pending tickets keep
// their clock running (documented in SPEC.md).
func slaState(t Ticket, now time.Time) string {
	n := now.Format(timeLayout)
	if !activeStatuses[t.Status] {
		missed := (t.FirstRespondedAt == nil || *t.FirstRespondedAt > t.FirstResponseDue) || (t.ResolvedAt != nil && *t.ResolvedAt > t.ResolutionDue)
		if missed {
			return "missed"
		}
		return "met"
	}
	if (t.FirstRespondedAt == nil && t.FirstResponseDue < n) || t.ResolutionDue < n {
		return "breached"
	}
	soon := now.Add(time.Hour).Format(timeLayout)
	late := now.Add(2 * time.Hour).Format(timeLayout)
	if (t.FirstRespondedAt == nil && t.FirstResponseDue < soon) || t.ResolutionDue < late {
		return "atRisk"
	}
	return "ok"
}

func loadTags(db DB, tickets []Ticket) error {
	if len(tickets) == 0 {
		return nil
	}
	index := map[int64]int{}
	args := make([]any, len(tickets))
	for i, t := range tickets {
		index[t.ID] = i
		args[i] = t.ID
	}
	rows, err := db.Query(`SELECT tt.ticket_id,g.id,g.name,g.color FROM ticket_tags tt JOIN tags g ON g.id=tt.tag_id WHERE tt.ticket_id IN (`+placeholders(len(args))+`) ORDER BY g.name`, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var tid int64
		var g TagRef
		if err = rows.Scan(&tid, &g.ID, &g.Name, &g.Color); err != nil {
			return err
		}
		tickets[index[tid]].Tags = append(tickets[index[tid]].Tags, g)
	}
	return rows.Err()
}

func getTicket(db DB, id int64, now time.Time) (Ticket, error) {
	t, err := scanTicket(db.QueryRow(ticketColumns+ticketFrom+`WHERE t.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return t, fail(404, "notFound", "That ticket does not exist.")
	}
	if err != nil {
		return t, err
	}
	list := []Ticket{t}
	if err = loadTags(db, list); err != nil {
		return t, err
	}
	list[0].Sla = slaState(list[0], now)
	return list[0], nil
}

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

func listTickets(c *Ctx) (any, error) {
	where, args, err := c.ticketFilter()
	if err != nil {
		return nil, err
	}
	page, size, order, err := c.paging(ticketSorts, "created", "desc")
	if err != nil {
		return nil, err
	}
	var total int
	if err = c.db.QueryRow(`SELECT COUNT(*)`+ticketFrom+where, args...).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(ticketColumns+ticketFrom+where+order+" LIMIT ? OFFSET ?", append(args, size, (page-1)*size)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Ticket{}
	for rows.Next() {
		t, err := scanTicket(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, t)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	if err = loadTags(c.db, items); err != nil {
		return nil, err
	}
	for i := range items {
		items[i].Sla = slaState(items[i], c.now)
	}
	return Page[Ticket]{Items: items, Total: total, Page: page, Size: size}, nil
}

// ---- detail ----

type Brief struct {
	ID        int64  `json:"id"`
	Subject   string `json:"subject"`
	Status    string `json:"status"`
	CreatedAt string `json:"createdAt"`
}

type HistoryEntry struct {
	At     string `json:"at"`
	Actor  string `json:"actor"`
	Action string `json:"action"`
	Detail string `json:"detail"`
}

type Detail struct {
	Ticket   Ticket         `json:"ticket"`
	Messages []Message      `json:"messages"`
	Customer Customer       `json:"customer"`
	Related  []Brief        `json:"related"`
	History  []HistoryEntry `json:"history"`
}

func getDetail(c *Ctx, id int64) (Detail, error) {
	var d Detail
	t, err := getTicket(c.db, id, c.now)
	if err != nil {
		return d, err
	}
	d.Ticket = t
	d.Messages = []Message{}
	rows, err := c.db.Query(`SELECT id,ticket_id,author_kind,author_id,author_name,internal,body,created_at FROM messages WHERE ticket_id=? ORDER BY id`, id)
	if err != nil {
		return d, err
	}
	for rows.Next() {
		var m Message
		var author sql.NullInt64
		var internal int
		if err = rows.Scan(&m.ID, &m.TicketID, &m.AuthorKind, &author, &m.AuthorName, &internal, &m.Body, &m.CreatedAt); err != nil {
			rows.Close()
			return d, err
		}
		if author.Valid {
			m.AuthorID = &author.Int64
		}
		m.Internal = internal == 1
		d.Messages = append(d.Messages, m)
	}
	rows.Close()
	if d.Customer, err = getCustomer(c.db, t.CustomerID); err != nil {
		return d, err
	}
	d.Related = []Brief{}
	rel, err := c.db.Query(`SELECT id,subject,status,created_at FROM tickets WHERE customer_id=? AND id<>? ORDER BY id DESC LIMIT 5`, t.CustomerID, id)
	if err != nil {
		return d, err
	}
	for rel.Next() {
		var b Brief
		if err = rel.Scan(&b.ID, &b.Subject, &b.Status, &b.CreatedAt); err != nil {
			rel.Close()
			return d, err
		}
		d.Related = append(d.Related, b)
	}
	rel.Close()
	d.History = []HistoryEntry{}
	his, err := c.db.Query(`SELECT at,actor_name,action,detail FROM audit WHERE entity='ticket' AND entity_id=? ORDER BY id DESC LIMIT 30`, id)
	if err != nil {
		return d, err
	}
	defer his.Close()
	for his.Next() {
		var h HistoryEntry
		if err = his.Scan(&h.At, &h.Actor, &h.Action, &h.Detail); err != nil {
			return d, err
		}
		d.History = append(d.History, h)
	}
	return d, his.Err()
}

func showTicket(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

// ---- writes ----

type ticketInput struct {
	Subject    string  `json:"subject"`
	Body       string  `json:"body"`
	Status     string  `json:"status"`
	Priority   string  `json:"priority"`
	Channel    string  `json:"channel"`
	QueueID    int64   `json:"queueId"`
	CustomerID int64   `json:"customerId"`
	AssigneeID *int64  `json:"assigneeId"`
	Tags       []int64 `json:"tags"`
	Revision   int     `json:"revision"`
}

func exists(db DB, query string, args ...any) bool {
	var n int
	return db.QueryRow(query, args...).Scan(&n) == nil && n > 0
}

func length(s string) int { return utf8.RuneCountInString(strings.TrimSpace(s)) }

func (c *Ctx) validateTicket(in *ticketInput, creating bool) error {
	f := map[string]string{}
	in.Subject = strings.TrimSpace(in.Subject)
	if n := length(in.Subject); n < 3 || n > 160 {
		f["subject"] = "The subject must be 3 to 160 characters."
	}
	if !contains(allPriorities, in.Priority) {
		f["priority"] = "Choose low, normal, high or urgent."
	}
	if !exists(c.db, `SELECT COUNT(*) FROM queues WHERE id=?`, in.QueueID) {
		f["queueId"] = "Choose a queue."
	}
	if creating {
		if n := length(in.Body); n < 1 || n > 20000 {
			f["body"] = "Describe the problem in 1 to 20 000 characters."
		}
		if !exists(c.db, `SELECT COUNT(*) FROM customers WHERE id=?`, in.CustomerID) {
			f["customerId"] = "Choose a customer."
		}
		if !contains(allChannels, in.Channel) {
			f["channel"] = "Choose email, web, chat or phone."
		}
	} else if !contains(allStatuses, in.Status) {
		f["status"] = "Choose a status."
	}
	if in.AssigneeID != nil && !exists(c.db, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, *in.AssigneeID) {
		f["assigneeId"] = "That agent does not exist or is inactive."
	}
	for _, g := range in.Tags {
		if !exists(c.db, `SELECT COUNT(*) FROM tags WHERE id=?`, g) {
			f["tags"] = "Unknown tag."
			break
		}
	}
	if len(f) > 0 {
		return invalid(f)
	}
	return nil
}

// canAssign: lead and admin assign anyone; an agent takes an unassigned ticket,
// keeps or releases their own, and cannot touch another agent's.
func (c *Ctx) canAssign(current, target *int64) bool {
	if rank(c.user.Role) >= rank("lead") {
		return true
	}
	if current == nil && target == nil || current != nil && target != nil && *current == *target {
		return true
	}
	mine := current == nil || *current == c.user.ID
	return mine && (target == nil || *target == c.user.ID)
}

func (c *Ctx) policy(priority string) (first, resolve time.Duration, err error) {
	var a, b int
	if err = c.db.QueryRow(`SELECT first_response_minutes,resolution_minutes FROM sla_policies WHERE priority=?`, priority).Scan(&a, &b); err != nil {
		return
	}
	return time.Duration(a) * time.Minute, time.Duration(b) * time.Minute, nil
}

func createTicket(c *Ctx) (any, error) {
	var in ticketInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateTicket(&in, true); err != nil {
		return nil, err
	}
	if !c.canAssign(nil, in.AssigneeID) {
		return nil, oneInvalid("assigneeId", "Agents can only assign a new ticket to themselves.")
	}
	first, resolve, err := c.policy(in.Priority)
	if err != nil {
		return nil, err
	}
	now := c.now
	res, err := c.db.Exec(`INSERT INTO tickets(subject,status,priority,queue_id,assignee_id,customer_id,channel,created_at,updated_at,first_response_due,resolution_due) VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
		in.Subject, "new", in.Priority, in.QueueID, in.AssigneeID, in.CustomerID, in.Channel,
		now.Format(timeLayout), now.Format(timeLayout), now.Add(first).Format(timeLayout), now.Add(resolve).Format(timeLayout))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	var cname string
	if err = c.db.QueryRow(`SELECT name FROM customers WHERE id=?`, in.CustomerID).Scan(&cname); err != nil {
		return nil, err
	}
	if _, err = c.db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`,
		id, "customer", in.CustomerID, cname, 0, strings.TrimSpace(in.Body), now.Format(timeLayout)); err != nil {
		return nil, err
	}
	if err = setTags(c.db, id, in.Tags); err != nil {
		return nil, err
	}
	if err = c.audit("ticket.create", "ticket", id, in.Subject); err != nil {
		return nil, err
	}
	d, err := getDetail(c, id)
	if err != nil {
		return nil, err
	}
	return created{d}, nil
}

func setTags(db DB, ticket int64, tags []int64) error {
	if _, err := db.Exec(`DELETE FROM ticket_tags WHERE ticket_id=?`, ticket); err != nil {
		return err
	}
	for _, g := range tags {
		if _, err := db.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, ticket, g); err != nil {
			return err
		}
	}
	return nil
}

func updateTicket(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in ticketInput
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := getTicket(c.db, id, c.now)
	if err != nil {
		return nil, err
	}
	if cur.Revision != in.Revision {
		return nil, &Problem{Status: 409, Code: "conflict", Message: "Someone else changed this ticket. Review the current version.", Fields: map[string]string{}, Current: cur}
	}
	if err = c.validateTicket(&in, false); err != nil {
		return nil, err
	}
	if !c.canAssign(cur.AssigneeID, in.AssigneeID) {
		return nil, &Problem{Status: 403, Code: "forbidden", Message: "Only a team lead can reassign another agent's ticket.", Fields: map[string]string{"assigneeId": "Only a team lead can reassign another agent's ticket."}}
	}
	if in.Status == "new" && cur.FirstRespondedAt != nil {
		return nil, oneInvalid("status", "A ticket that has been answered cannot go back to new.")
	}
	if cur.Status == "closed" && in.Status != "closed" && rank(c.user.Role) < rank("lead") {
		return nil, oneInvalid("status", "Only a team lead can reopen a closed ticket.")
	}
	frd, rd := cur.FirstResponseDue, cur.ResolutionDue
	if in.Priority != cur.Priority {
		first, resolve, err := c.policy(in.Priority)
		if err != nil {
			return nil, err
		}
		created, _ := time.Parse(timeLayout, cur.CreatedAt)
		frd, rd = created.Add(first).Format(timeLayout), created.Add(resolve).Format(timeLayout)
	}
	var resolved any
	switch {
	case activeStatuses[in.Status]:
		resolved = nil
	case cur.ResolvedAt != nil:
		resolved = *cur.ResolvedAt
	default:
		resolved = c.now.Format(timeLayout)
	}
	res, err := c.db.Exec(`UPDATE tickets SET subject=?,status=?,priority=?,queue_id=?,assignee_id=?,first_response_due=?,resolution_due=?,resolved_at=?,updated_at=?,revision=revision+1 WHERE id=? AND revision=?`,
		in.Subject, in.Status, in.Priority, in.QueueID, in.AssigneeID, frd, rd, resolved, c.now.Format(timeLayout), id, in.Revision)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return nil, fail(409, "conflict", "Someone else changed this ticket.")
	}
	if err = setTags(c.db, id, in.Tags); err != nil {
		return nil, err
	}
	var changes []string
	diff := func(name, a, b string) {
		if a != b {
			changes = append(changes, name+" "+a+" -> "+b)
		}
	}
	diff("status", cur.Status, in.Status)
	diff("priority", cur.Priority, in.Priority)
	diff("queue", strconv.FormatInt(cur.QueueID, 10), strconv.FormatInt(in.QueueID, 10))
	diff("assignee", idText(cur.AssigneeID), idText(in.AssigneeID))
	diff("subject", cur.Subject, in.Subject)
	if len(changes) == 0 {
		changes = append(changes, "tags or no visible change")
	}
	if err = c.audit("ticket.update", "ticket", id, strings.Join(changes, "; ")); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

func idText(v *int64) string {
	if v == nil {
		return "none"
	}
	return strconv.FormatInt(*v, 10)
}

type messageInput struct {
	Body     string `json:"body"`
	Internal bool   `json:"internal"`
	Status   string `json:"status"`
	Revision int    `json:"revision"`
}

// addMessage appends an agent message and applies its effect on the ticket: the
// first public reply stops the first-response clock, a new ticket becomes open,
// an unassigned ticket goes to the author, and an optional status is applied.
func (c *Ctx) addMessage(t Ticket, body string, internal bool, status string) error {
	if t.Status == "closed" {
		return fail(409, "ticketClosed", "A closed ticket cannot take new messages. Reopen it first.")
	}
	now := c.now.Format(timeLayout)
	if _, err := c.db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`,
		t.ID, "agent", c.user.ID, c.user.Name, boolInt(internal), body, now); err != nil {
		return err
	}
	next := t.Status
	if status != "" {
		next = status
	} else if t.Status == "new" {
		next = "open"
	}
	if next == "new" && t.FirstRespondedAt != nil {
		next = t.Status
	}
	var first any = t.FirstRespondedAt
	if t.FirstRespondedAt == nil && !internal {
		first = now
	}
	var resolved any = t.ResolvedAt
	if activeStatuses[next] {
		resolved = nil
	} else if t.ResolvedAt == nil {
		resolved = now
	}
	var assignee any = t.AssigneeID
	if t.AssigneeID == nil && !internal {
		assignee = c.user.ID
	}
	_, err := c.db.Exec(`UPDATE tickets SET status=?,first_responded_at=?,resolved_at=?,assignee_id=?,updated_at=?,revision=revision+1 WHERE id=?`, next, first, resolved, assignee, now, t.ID)
	return err
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

func postMessage(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in messageInput
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	in.Body = strings.TrimSpace(in.Body)
	if n := length(in.Body); n < 1 || n > 20000 {
		f["body"] = "Write 1 to 20 000 characters."
	}
	if in.Status != "" && !contains(allStatuses, in.Status) {
		f["status"] = "Choose a status."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	t, err := getTicket(c.db, id, c.now)
	if err != nil {
		return nil, err
	}
	if in.Revision != 0 && in.Revision != t.Revision {
		return nil, &Problem{Status: 409, Code: "conflict", Message: "Someone else changed this ticket. Review the current version.", Fields: map[string]string{}, Current: t}
	}
	if err = c.addMessage(t, in.Body, in.Internal, in.Status); err != nil {
		return nil, err
	}
	action := "ticket.reply"
	if in.Internal {
		action = "ticket.note"
	}
	if err = c.audit(action, "ticket", id, fmt.Sprintf("%d characters", len(in.Body))); err != nil {
		return nil, err
	}
	d, err := getDetail(c, id)
	if err != nil {
		return nil, err
	}
	return created{d}, nil
}

func applyMacro(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	mid, err := c.pathID("macro")
	if err != nil {
		return nil, err
	}
	m, err := getMacro(c.db, mid)
	if err != nil {
		return nil, err
	}
	t, err := getTicket(c.db, id, c.now)
	if err != nil {
		return nil, err
	}
	body := strings.NewReplacer("{{customer.name}}", t.Customer, "{{agent.name}}", c.user.Name, "{{ticket.id}}", strconv.FormatInt(t.ID, 10)).Replace(m.Body)
	if err = c.addMessage(t, body, m.Internal, m.SetStatus); err != nil {
		return nil, err
	}
	if m.SetPriority != "" && m.SetPriority != t.Priority {
		first, resolve, err := c.policy(m.SetPriority)
		if err != nil {
			return nil, err
		}
		created, _ := time.Parse(timeLayout, t.CreatedAt)
		if _, err = c.db.Exec(`UPDATE tickets SET priority=?,first_response_due=?,resolution_due=? WHERE id=?`, m.SetPriority, created.Add(first).Format(timeLayout), created.Add(resolve).Format(timeLayout), id); err != nil {
			return nil, err
		}
	}
	if m.AddTagID != nil {
		if _, err = c.db.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, id, *m.AddTagID); err != nil {
			return nil, err
		}
	}
	if m.AssignToMe && c.canAssign(t.AssigneeID, &c.user.ID) {
		if _, err = c.db.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, c.user.ID, id); err != nil {
			return nil, err
		}
	}
	if err = c.audit("ticket.macro", "ticket", id, m.Name); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

type csatInput struct {
	Score   int    `json:"score"`
	Comment string `json:"comment"`
}

func rateTicket(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in csatInput
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	if in.Score < 1 || in.Score > 5 {
		f["score"] = "The score is 1 to 5."
	}
	if length(in.Comment) > 500 {
		f["comment"] = "At most 500 characters."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	t, err := getTicket(c.db, id, c.now)
	if err != nil {
		return nil, err
	}
	if activeStatuses[t.Status] {
		return nil, fail(409, "notResolved", "Only a solved ticket can be rated.")
	}
	if t.Csat != nil {
		return nil, fail(409, "alreadyRated", "This ticket has already been rated.")
	}
	if _, err = c.db.Exec(`UPDATE tickets SET csat=?,csat_comment=?,revision=revision+1 WHERE id=?`, in.Score, strings.TrimSpace(in.Comment), id); err != nil {
		return nil, err
	}
	if err = c.audit("ticket.csat", "ticket", id, strconv.Itoa(in.Score)); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

// sortedKeys is a small helper for stable output in tests and messages.
func sortedKeys(m map[string]string) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}
