package main

import (
	"database/sql"
	"errors"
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
