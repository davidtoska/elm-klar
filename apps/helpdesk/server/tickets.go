package main

import (
	"database/sql"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/http"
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
	ID                 int64    `json:"id"`
	Subject            string   `json:"subject"`
	Status             string   `json:"status"`
	Priority           string   `json:"priority"`
	QueueID            int64    `json:"queueId"`
	Queue              string   `json:"queue"`
	AssigneeID         *int64   `json:"assigneeId"`
	Assignee           *string  `json:"assignee"`
	CustomerID         int64    `json:"customerId"`
	Customer           string   `json:"customer"`
	OrgID              int64    `json:"orgId"`
	Org                string   `json:"org"`
	Channel            string   `json:"channel"`
	Tags               []TagRef `json:"tags"`
	CreatedAt          moment   `json:"createdAt"`
	UpdatedAt          moment   `json:"updatedAt"`
	FirstResponseDueAt moment   `json:"firstResponseDueAt"`
	ResolutionDueAt    moment   `json:"resolutionDueAt"`
	FirstRespondedAt   *moment  `json:"firstRespondedAt"`
	ResolvedAt         *moment  `json:"resolvedAt"`
	Version            int      `json:"version"`
	Csat               *int     `json:"csat"`
	CsatComment        string   `json:"csatComment"`
	WaitingOn          string   `json:"waitingOn"`
	Type               string   `json:"type"`
	TopicID            *int64   `json:"topicId"`
	Topic              string   `json:"topic"`   // the contact reason's name in English, "" when none
	TopicNb            string   `json:"topicNb"` // and in Norwegian
	// MergedIntoID is the ticket this one was merged into (S31); such a ticket is closed.
	MergedIntoID *int64 `json:"mergedIntoId"`
	// ProblemID is the problem ticket an incident is linked to; FollowUpOf the closed ticket
	// this one continues (S32).
	ProblemID  *int64 `json:"problemId"`
	FollowUpOf *int64 `json:"followUpOf"`
	// Awaiting is whose turn it is: "agent" while the customer waits, else "customer".
	Awaiting string  `json:"awaiting"`
	Sla      SlaInfo `json:"sla"`
	st       slaStored
}

type Message struct {
	ID         int64  `json:"id"`
	TicketID   int64  `json:"ticketId"`
	AuthorKind string `json:"authorKind"`
	AuthorID   *int64 `json:"authorId"`
	AuthorName string `json:"authorName"`
	Internal   bool   `json:"internal"`
	Body       string `json:"body"`
	CreatedAt  moment `json:"createdAt"`
	// Via is how the message came: email, web, chat, phone, macro, automation or assistant.
	Via     string `json:"via"`
	MacroID *int64 `json:"macroId"`
	// Attachments are the files sent with the message (S41).
	Attachments []Attachment `json:"attachments"`
}

const ticketFrom = ` FROM tickets t JOIN customers cu ON cu.id=t.customer_id JOIN organisations o ON o.id=cu.org_id
 JOIN queues qu ON qu.id=t.queue_id LEFT JOIN users u ON u.id=t.assignee_id LEFT JOIN topics tp ON tp.id=t.topic_id `

const ticketColumns = `SELECT t.id,t.subject,t.status,t.priority,t.queue_id,qu.name,t.assignee_id,u.name,t.customer_id,cu.name,cu.org_id,o.name,t.channel,
 t.created_at,t.updated_at,t.first_response_due,t.resolution_due,t.first_responded_at,t.resolved_at,t.version,t.csat,t.csat_comment,
 t.waiting_on,t.type,t.sla_plan_id,t.next_due_at,t.at_risk_at,t.next_response_due,t.sla_paused_at,t.first_response_breached_at,t.resolution_breached_at,
 t.last_customer_message_at,t.last_agent_message_at,t.topic_id,COALESCE(tp.name,''),COALESCE(tp.name_nb,'')`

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
		&t.Channel, &t.CreatedAt, &t.UpdatedAt, &t.FirstResponseDueAt, &t.ResolutionDueAt, &first, &resolved, &t.Version, &csat, &t.CsatComment,
		&t.WaitingOn, &t.Type, &t.st.planID, &t.st.nextDueAt, &t.st.atRiskAt, &t.st.nextResponseDue, &t.st.pausedAt, &t.st.frBreached, &t.st.resBreached, &t.st.lastCust, &t.st.lastAgent, &t.TopicID, &t.Topic, &t.TopicNb)
	if err != nil {
		return t, err
	}
	if assigneeID.Valid {
		t.AssigneeID, t.Assignee = &assigneeID.Int64, &assignee.String
	}
	if first.Valid {
		fm := moment(first.String)
		t.FirstRespondedAt = &fm
	}
	if resolved.Valid {
		rm := moment(resolved.String)
		t.ResolvedAt = &rm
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
	if err != nil {
		return t, err
	}
	t.MergedIntoID = mergedInto(db, id)
	t.ProblemID, t.FollowUpOf = problemLinks(db, id)
	list := []Ticket{t}
	if err = loadTags(db, list); err != nil {
		return t, err
	}
	env, err := loadSlaEnv(db)
	if err != nil {
		return t, err
	}
	env.fill(&list[0], now)
	return list[0], nil
}

func listTickets(c *Ctx) (any, error) {
	l := &klar.List{Columns: strings.TrimPrefix(ticketColumns, "SELECT "), From: strings.TrimPrefix(ticketFrom, " FROM "), Sorts: ticketSorts, Sort: "created", Desc: true, Key: "t.id"}
	if err := c.ticketFilter(l); err != nil {
		return nil, err
	}
	l.Where(c.visibleTickets())
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) { return scanTicket(rows) })
	if err != nil {
		return nil, err
	}
	raw := page.Items.([]any)
	items := make([]Ticket, len(raw))
	for i, it := range raw {
		items[i] = it.(Ticket)
	}
	if err = loadTags(c.DB, items); err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	for i := range items {
		env.fill(&items[i], c.Now())
		raw[i] = items[i]
	}
	return page, nil
}

// ---- detail ----

type Brief struct {
	ID        int64  `json:"id"`
	Subject   string `json:"subject"`
	Status    string `json:"status"`
	CreatedAt moment `json:"createdAt"`
}

type HistoryEntry struct {
	At      moment `json:"at"`
	User    string `json:"user"`
	Action  string `json:"action"`
	Summary string `json:"summary"`
	Detail  string `json:"detail"`
}

type Detail struct {
	Ticket   Ticket    `json:"ticket"`
	Messages []Message `json:"messages"`
	Customer Customer  `json:"customer"`
	Related  []Brief   `json:"related"`
	// OrgRelated is the organisation's tickets from other customers (newest five).
	OrgRelated []Brief        `json:"orgRelated"`
	Followers  []Follower     `json:"followers"`
	History    []HistoryEntry `json:"history"`
	// Earlier is how many messages come before the first one in Messages (the last 50).
	Earlier int              `json:"earlier"`
	Allowed map[string]Allow `json:"allowed"`
	Draft   *Draft           `json:"draft"`
	// PossibleDuplicate is the duplicate hint of S31, or null.
	PossibleDuplicate *Duplicate `json:"possibleDuplicate"`
	// Problem is the problem an incident is linked to; Incidents the active incidents linked
	// to a problem (at most 50, IncidentCount is all of them); FollowUpOf the ticket this
	// one continues and FollowUps the tickets that continue this one (S32).
	Problem       *Brief  `json:"problem"`
	Incidents     []Brief `json:"incidents"`
	IncidentCount int     `json:"incidentCount"`
	FollowUpOf    *Brief  `json:"followUpOf"`
	FollowUps     []Brief `json:"followUps"`
	// Articles are the knowledge-base articles linked in replies (S34).
	Articles []ArticleBrief `json:"articles"`
	// Unsent are my own files that wait on the ticket's reply box (S41).
	Unsent []Attachment `json:"unsent"`
}

func getDetail(c *Ctx, id int64) (Detail, error) {
	var d Detail
	t, err := c.ticket(id)
	if err != nil {
		return d, err
	}
	d.Ticket = t
	if d.Messages, d.Earlier, err = loadMessages(c.DB, id, 0); err != nil {
		return d, err
	}
	if d.Allowed, err = c.allowed(t); err != nil {
		return d, err
	}
	if d.Draft, err = c.draftOf(id); err != nil {
		return d, err
	}
	if d.PossibleDuplicate, err = c.possibleDuplicate(t); err != nil {
		return d, err
	}
	if d.Articles, err = c.articlesOf(id); err != nil {
		return d, err
	}
	if d.Unsent, err = c.myUnsent(id); err != nil {
		return d, err
	}
	if err = c.problemDetail(&d); err != nil {
		return d, err
	}
	if d.Customer, err = c.customer(t.CustomerID, c.visibleTickets()); err != nil {
		return d, err
	}
	d.Related = []Brief{}
	rel, err := c.DB.Query(`SELECT id,subject,status,created_at FROM tickets t WHERE t.customer_id=? AND t.id<>? AND `+c.visibleTickets()+` ORDER BY id DESC LIMIT 5`, t.CustomerID, id)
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
	if d.OrgRelated, err = orgRelated(c, t); err != nil {
		return d, err
	}
	if d.Followers, err = followersOf(c.DB, id); err != nil {
		return d, err
	}
	d.History, err = trailOf(c.DB, "ticket", id)
	return d, err
}

func showTicket(c *Ctx) (any, error) {
	id, err := c.PathID("id")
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
	WaitingOn  string  `json:"waitingOn"`
	Priority   string  `json:"priority"`
	Channel    string  `json:"channel"`
	QueueID    int64   `json:"queueId"`
	CustomerID int64   `json:"customerId"`
	AssigneeID *int64  `json:"assigneeId"`
	Tags       []int64 `json:"tags"`
	Version    int     `json:"version"`
	// TopicID is the contact reason; left out, an update keeps the ticket's own.
	TopicID *int64 `json:"topicId"`
	// SolveAnyway confirms solving an incident whose problem is not solved (S32).
	SolveAnyway bool `json:"solveAnyway"`
	// AttachmentIDs are my uploaded files that come with the first message of a new ticket.
	AttachmentIDs []int64 `json:"attachmentIds"`
	// onTicket is the ticket an update changes (0 when creating): an archived tag it
	// already carries may stay.
	onTicket int64
}

func exists(db DB, query string, args ...any) bool {
	var n int
	return db.QueryRow(query, args...).Scan(&n) == nil && n > 0
}

func length(s string) int { return utf8.RuneCountInString(strings.TrimSpace(s)) }

func (c *Ctx) validateTicket(in *ticketInput, creating bool) error {
	f := c.Fields()
	in.Subject = strings.TrimSpace(in.Subject)
	if n := length(in.Subject); n < 3 || n > 160 {
		f.Add("subject", "The subject must be 3 to 160 characters.", "Emnet må være 3 til 160 tegn.")
	}
	if !contains(allPriorities, in.Priority) {
		f.Add("priority", "Choose low, normal, high or urgent.", "Velg low, normal, high eller urgent.")
	}
	if !exists(c.DB, `SELECT COUNT(*) FROM queues WHERE id=?`, in.QueueID) {
		f.Add("queueId", "Choose a queue.", "Velg en kø.")
	}
	if creating {
		if n := length(in.Body); n < 1 || n > 20000 {
			f.Add("body", "Describe the problem in 1 to 20 000 characters.", "Beskriv problemet med 1 til 20 000 tegn.")
		}
		if !exists(c.DB, `SELECT COUNT(*) FROM customers WHERE id=?`, in.CustomerID) {
			f.Add("customerId", "Choose a customer.", "Velg en kunde.")
		} else if exists(c.DB, `SELECT COUNT(*) FROM customers WHERE id=? AND blocked=1`, in.CustomerID) {
			f.Add("customerId", "This customer is blocked.", "Denne kunden er blokkert.")
		}
		if !contains(allChannels, in.Channel) {
			f.Add("channel", "Choose email, web, chat or phone.", "Velg email, web, chat eller phone.")
		}
	} else if !contains(allStatuses, in.Status) {
		f.Add("status", "Choose a status.", "Velg en status.")
	}
	if in.WaitingOn != "" && in.WaitingOn != "customer" && in.WaitingOn != "vendor" {
		f.Add("waitingOn", "Choose customer or vendor.", "Velg customer eller vendor.")
	}
	if in.AssigneeID != nil && !exists(c.DB, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, *in.AssigneeID) {
		f.Add("assigneeId", "That agent does not exist or is inactive.", "Den agenten finnes ikke eller er deaktivert.")
	}
	for _, g := range in.Tags {
		if !exists(c.DB, `SELECT COUNT(*) FROM tags WHERE id=?`, g) {
			f.Add("tags", "Unknown tag.", "Ukjent merke.")
			break
		}
		if exists(c.DB, `SELECT COUNT(*) FROM tags WHERE id=? AND archived=1 AND id NOT IN (SELECT tag_id FROM ticket_tags WHERE ticket_id=?)`, g, in.onTicket) {
			f.Add("tags", "That tag is archived.", "Det merket er arkivert.")
			break
		}
	}
	if err := f.Err(); err != nil {
		return err
	}
	return nil
}

// canAssign: lead and admin assign anyone; an agent takes an unassigned ticket,
// keeps or releases their own, and cannot touch another agent's.
func (c *Ctx) canAssign(current, target *int64) bool {
	if c.User.Can("ticket.assignAny") {
		return true
	}
	if current == nil && target == nil || current != nil && target != nil && *current == *target {
		return true
	}
	if !c.User.Can("ticket.assignSelf") {
		return false
	}
	mine := current == nil || *current == c.User.ID
	return mine && (target == nil || *target == c.User.ID)
}

func createTicket(c *Ctx) (any, error) {
	var in ticketInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateTicket(&in, true); err != nil {
		return nil, err
	}
	if !c.canAssign(nil, in.AssigneeID) {
		return nil, c.Invalid("assigneeId", "Agents can only assign a new ticket to themselves.", "Agenter kan bare tildele en ny sak til seg selv.")
	}
	if !c.queueVisible(in.QueueID) {
		return nil, c.Invalid("queueId", "Choose a queue.", "Velg en kø.")
	}
	if err := c.requireMember(in.QueueID); err != nil {
		return nil, err
	}
	id, err := insertTicket(c.DB, c.Now(), newTicketRow{
		subject: in.Subject, priority: in.Priority, channel: in.Channel, body: strings.TrimSpace(in.Body),
		queue: in.QueueID, customer: in.CustomerID, assignee: in.AssigneeID,
		answered: in.Channel == "phone" || in.Channel == "chat", // answered live: first response met
		who:      userActor(c.User), cause: c.cause,
	})
	if err != nil {
		return nil, err
	}
	if len(in.AttachmentIDs) > 0 {
		var first int64
		if err = c.DB.QueryRow(`SELECT MIN(id) FROM messages WHERE ticket_id=?`, id).Scan(&first); err != nil {
			return nil, err
		}
		if err = c.attach(in.AttachmentIDs, nil, id, first); err != nil {
			return nil, err
		}
	}
	if err = c.setTagsLogged(id, in.Tags); err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.create", "ticket", id, in.Subject, nil); err != nil {
		return nil, err
	}
	d, err := getDetail(c, id)
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return d, nil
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
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in ticketInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.writable(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(cur.QueueID); err != nil {
		return nil, err
	}
	if in.QueueID != cur.QueueID {
		if !c.queueVisible(in.QueueID) {
			return nil, c.Invalid("queueId", "Choose a queue.", "Velg en kø.")
		}
		if err = c.requireMember(in.QueueID); err != nil {
			return nil, err
		}
	}
	if cur.Version != in.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this ticket. Review the current version.", "Noen andre har endret saken. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
	}
	in.onTicket = id
	if err = c.validateTicket(&in, false); err != nil {
		return nil, err
	}
	if !c.canAssign(cur.AssigneeID, in.AssigneeID) {
		return nil, &klar.Problem{Status: 403, Code: "forbidden", Message: c.Say("Only a team lead can reassign another agent's ticket.", "Bare en teamleder kan gi en annen agents sak til noen andre."), Fields: map[string]string{"assigneeId": c.Say("Only a team lead can reassign another agent's ticket.", "Bare en teamleder kan gi en annen agents sak til noen andre.")}}
	}
	if cur.Status == "closed" && in.Status != "closed" && !c.User.Can("ticket.assignAny") {
		return nil, c.Invalid("status", "Only a team lead can reopen a closed ticket.", "Bare en teamleder kan gjenåpne en lukket sak.")
	}
	// The first change by an agent to a new ticket opens it, unless the request sets a status.
	if cur.Status == "new" && in.Status == "new" && (idText(cur.AssigneeID) != idText(in.AssigneeID) || cur.Priority != in.Priority || cur.QueueID != in.QueueID || cur.Subject != in.Subject) {
		in.Status = "open"
	}
	if in.Status == cur.Status && in.WaitingOn == "" {
		in.WaitingOn = cur.WaitingOn
	}
	topic, err := c.topicFor(cur.TopicID, in.TopicID)
	if err != nil {
		return nil, err
	}
	c.solveAnyway = in.SolveAnyway
	waiting, err := c.checkMove(cur, in.Status, in.WaitingOn, hasPublicAgentMessage(c.DB, id), in.AssigneeID, topic)
	if err != nil {
		return nil, err
	}
	if err = c.saveTopic(id, cur.TopicID, topic); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE tickets SET subject=?,priority=?,queue_id=?,assignee_id=?,updated_at=?,version=version+1 WHERE id=? AND version=?`,
		in.Subject, in.Priority, in.QueueID, in.AssigneeID, stamp(c.Now()), id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return nil, c.Fail(409, "conflict", "Someone else changed this ticket.", "Noen andre har endret saken.")
	}
	if err = c.setTagsLogged(id, in.Tags); err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	if err = applySLA(c.DB, env, id, c.Now(), slaChange{move: true, status: in.Status, waitingOn: waiting, replan: cur.QueueID != in.QueueID, who: userActor(c.User), cause: c.cause}); err != nil {
		return nil, err
	}
	for _, e := range []struct{ kind, from, to string }{
		{"priority", cur.Priority, in.Priority},
		{"queue", strconv.FormatInt(cur.QueueID, 10), strconv.FormatInt(in.QueueID, 10)},
		{"assignee", idText(cur.AssigneeID), idText(in.AssigneeID)},
	} {
		if e.from != e.to {
			if err = c.event(id, e.kind, e.from, e.to); err != nil {
				return nil, err
			}
		}
	}
	if in.AssigneeID != nil && idText(cur.AssigneeID) != idText(in.AssigneeID) && *in.AssigneeID != c.User.ID {
		if err = notify(c.DB, c.Now(), in.AssigneeID, "assigned", id, in.Subject, c.User.Name); err != nil {
			return nil, err
		}
	}
	var changes []klar.Change
	diff := func(name, a, b string) {
		if a != b {
			changes = append(changes, klar.Change{Field: name, From: a, To: b})
		}
	}
	diff("status", cur.Status, in.Status)
	diff("waitingOn", cur.WaitingOn, waiting)
	diff("priority", cur.Priority, in.Priority)
	diff("queueId", strconv.FormatInt(cur.QueueID, 10), strconv.FormatInt(in.QueueID, 10))
	diff("assigneeId", idText(cur.AssigneeID), idText(in.AssigneeID))
	diff("subject", cur.Subject, in.Subject)
	diff("topicId", idText(cur.TopicID), idText(topic))
	if err = c.Audit("ticket.update", "ticket", id, "Ticket updated", changes); err != nil {
		return nil, err
	}
	if len(changes) > 0 {
		if err = runTriggers(c.DB, c.Now(), "ticket.updated", id, lastEventID(c.DB, id)); err != nil {
			return nil, err
		}
	}
	return getDetail(c, id)
}

func idText(v *int64) string {
	if v == nil {
		return "none"
	}
	return strconv.FormatInt(*v, 10)
}
