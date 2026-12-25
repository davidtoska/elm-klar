package main

import (
	"database/sql"
	"errors"
	"sort"
	"sync"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Collision (S16, feature F3): who else has the ticket open, and what happened on it
// since the person last looked. Presence is memory only (plan section 3): a map on the
// Server, not audited, lost at a restart, and an entry past its `until` counts for nothing.

// presenceTTL is how long one poll keeps a person on a ticket. The client polls every 10 s.
const presenceTTL = 30 * time.Second

type presenceEntry struct {
	mode  string
	until time.Time
}

// presenceBook is ticket id -> user id -> entry.
type presenceBook struct {
	mu   sync.Mutex
	seen map[int64]map[int64]presenceEntry
}

func (b *presenceBook) set(ticket, user int64, mode string, until time.Time) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.seen == nil {
		b.seen = map[int64]map[int64]presenceEntry{}
	}
	if b.seen[ticket] == nil {
		b.seen[ticket] = map[int64]presenceEntry{}
	}
	b.seen[ticket][user] = presenceEntry{mode, until}
}

type presenceOf struct {
	user int64
	mode string
}

// others lists the people but `me` whose entry has not run out, by user id, and drops the
// entries that have.
func (b *presenceBook) others(ticket, me int64, now time.Time) []presenceOf {
	b.mu.Lock()
	defer b.mu.Unlock()
	out := []presenceOf{}
	for user, e := range b.seen[ticket] {
		if !e.until.After(now) {
			delete(b.seen[ticket], user)
			continue
		}
		if user != me {
			out = append(out, presenceOf{user, e.mode})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].user < out[j].user })
	return out
}

// Colleague is one other person on the ticket: what they are doing, and when their draft
// was last saved when they have one.
type Colleague struct {
	UserID  int64   `json:"userId"`
	Name    string  `json:"name"`
	Mode    string  `json:"mode"`
	DraftAt *moment `json:"draftAt"`
}

func validPresenceMode(mode string) bool { return mode == "viewing" || mode == "replying" }

// ticketPresence is GET /tickets/{id}/presence?mode=viewing|replying: it records the
// caller on the ticket for 30 s and lists the others.
func (s *Server) ticketPresence(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	mode := c.Param("mode")
	if mode == "" {
		mode = "viewing"
	}
	if !validPresenceMode(mode) {
		return nil, c.Invalid("mode", "Choose viewing or replying.", "Velg viewing eller replying.")
	}
	if _, err = c.ticket(id); err != nil {
		return nil, err
	}
	now := c.Now()
	s.presence.set(id, c.User.ID, mode, now.Add(presenceTTL))
	items := []Colleague{}
	for _, o := range s.presence.others(id, c.User.ID, now) {
		col := Colleague{UserID: o.user, Mode: o.mode}
		if err = c.DB.QueryRow(`SELECT name FROM users WHERE id=?`, o.user).Scan(&col.Name); err != nil {
			continue // a person who is gone from the staff list
		}
		var at moment
		err = c.DB.QueryRow(`SELECT updated_at FROM drafts WHERE user_id=? AND ticket_id=? AND body<>''`, o.user, id).Scan(&at)
		if err == nil {
			col.DraftAt = &at
		} else if !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
		items = append(items, col)
	}
	return map[string]any{"items": items}, nil
}

// newActivity is the 409 of a reply whose `lastMessageId` is behind the thread: the
// messages of others since then (customers, colleagues, notes; not system lines and not
// the caller's own), and the id the client should send next time.
func (c *Ctx) newActivity(ticketID, after int64) (*klar.Problem, error) {
	rows, err := c.DB.Query(`SELECT m.id,m.ticket_id,m.author_kind,m.author_id,m.author_name,m.internal,m.body,m.created_at,
	 COALESCE(NULLIF(m.via,''), CASE WHEN m.author_kind='customer' THEN t.channel ELSE 'web' END),m.macro_id
	 FROM messages m JOIN tickets t ON t.id=m.ticket_id
	 WHERE m.ticket_id=? AND m.id>? AND m.author_kind<>'system' AND NOT (m.author_kind='agent' AND m.author_id=?)
	 ORDER BY m.id LIMIT 20`, ticketID, after, c.User.ID)
	if err != nil {
		return nil, err
	}
	news := []Message{}
	for rows.Next() {
		var m Message
		var author, macro sql.NullInt64
		var internal int
		if err = rows.Scan(&m.ID, &m.TicketID, &m.AuthorKind, &author, &m.AuthorName, &internal, &m.Body, &m.CreatedAt, &m.Via, &macro); err != nil {
			rows.Close()
			return nil, err
		}
		if author.Valid {
			m.AuthorID = &author.Int64
		}
		if macro.Valid {
			m.MacroID = &macro.Int64
		}
		m.Internal = internal == 1
		news = append(news, m)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	if len(news) == 0 {
		return nil, nil
	}
	if err = withAttachments(c.DB, news); err != nil {
		return nil, err
	}
	var last int64
	if err = c.DB.QueryRow(`SELECT COALESCE(MAX(id),0) FROM messages WHERE ticket_id=?`, ticketID).Scan(&last); err != nil {
		return nil, err
	}
	return &klar.Problem{
		Status:  409,
		Code:    "newActivity",
		Message: c.Say("There is new activity on this ticket. Review it before you send.", "Det har skjedd noe nytt på saken. Se gjennom det før du sender."),
		Fields:  map[string]string{},
		Current: map[string]any{"messages": news, "lastMessageId": last},
	}, nil
}

// ---- demo routes (registered only with --demo) ----

type demoPresenceInput struct {
	TicketID int64  `json:"ticketId"`
	UserID   int64  `json:"userId"`
	Mode     string `json:"mode"`
	Seconds  int    `json:"seconds"`
}

// demoPresence is POST /demo/presence: put a colleague on a ticket for a while, so one
// person can show the collision banner. It writes the memory map and nothing else.
func (s *Server) demoPresence(c *Ctx) (any, error) {
	var in demoPresenceInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	if in.TicketID < 1 {
		f.Add("ticketId", "Choose a ticket.", "Velg en sak.")
	}
	if in.UserID < 1 {
		f.Add("userId", "Choose a colleague.", "Velg en kollega.")
	}
	if !validPresenceMode(in.Mode) {
		f.Add("mode", "Choose viewing or replying.", "Velg viewing eller replying.")
	}
	if in.Seconds == 0 {
		in.Seconds = 60
	}
	if in.Seconds < 1 || in.Seconds > 600 {
		f.Add("seconds", "Choose 1 to 600 seconds.", "Velg 1 til 600 sekunder.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	if _, err := c.ticket(in.TicketID); err != nil {
		return nil, err
	}
	var name string
	err := c.DB.QueryRow(`SELECT name FROM users WHERE id=? AND active=1`, in.UserID).Scan(&name)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That colleague does not exist.", "Kollegaen finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	until := c.Now().Add(time.Duration(in.Seconds) * time.Second)
	s.presence.set(in.TicketID, in.UserID, in.Mode, until)
	return map[string]any{"ticketId": in.TicketID, "userId": in.UserID, "name": name, "mode": in.Mode, "until": moment(stamp(until))}, nil
}

// demoCustomerReply is POST /demo/customer-reply: the customer writes on the ticket, as
// the ticker's customer step does (the same customerMessage).
func demoCustomerReply(c *Ctx) (any, error) {
	var in struct {
		TicketID int64 `json:"ticketId"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	t, err := c.ticket(in.TicketID)
	if err != nil {
		return nil, err
	}
	var language string
	if err = c.DB.QueryRow(`SELECT language FROM customers WHERE id=?`, t.CustomerID).Scan(&language); err != nil {
		return nil, err
	}
	body := "Thanks, but I still see the same problem on my side. Can you look again?"
	if language == "nb" {
		body = "Takk, men jeg ser fortsatt det samme problemet hos meg. Kan dere se på det igjen?"
	}
	landed, err := customerMessageTo(c.DB, c.Now(), t.ID, body)
	if err != nil {
		return nil, err
	}
	var changes []klar.Change
	if landed == t.ID {
		changes = reopening(t)
	}
	var id int64
	if err = c.DB.QueryRow(`SELECT MAX(id) FROM messages WHERE ticket_id=?`, landed).Scan(&id); err != nil {
		return nil, err
	}
	if err = c.Audit("demo.customerReply", "ticket", landed, "Simulated customer reply", changes); err != nil {
		return nil, err
	}
	return map[string]any{"ticketId": landed, "messageId": id, "followUp": landed != t.ID}, nil
}
