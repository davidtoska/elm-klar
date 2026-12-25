package main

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
	// SnoozedUntilAt is when a snoozed ticket comes back to the inbox, or null.
	SnoozedUntilAt *moment `json:"snoozedUntilAt"`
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
	if d.SnoozedUntilAt, err = snoozedUntil(c.DB, id, c.Now()); err != nil {
		return d, err
	}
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
	d.History, err = c.ticketTrail(id)
	return d, err
}

func showTicket(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	return getDetail(c, id)
}
