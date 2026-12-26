package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
	"strings"
)

// The simulated assistant (plan F6, slice S35). It is a rule-based classifier that runs on
// this server and calls nothing outside it: the same ticket at the same version always gets
// the same proposals. It matches the subject and the last customer message against the
// words of the contact reasons (table topics, changed under Contact reasons) and proposes queue,
// priority, contact reason, tags and a reply from the reason's macro. Each proposal carries
// a rationale and its sources: the three newest solved tickets of the same reason (only
// those the reader may see) and the macro. Applying decisions is in assist_apply.go.

// topicMacro names the seeded macro that answers each contact reason; any other reason
// is answered with "Acknowledge".
var topicMacro = map[string]string{
	"Charged twice": "Refund issued", "Refund request": "Refund issued", "Invoice missing VAT number": "Invoice copy",
	"SSO login loop": "Known issue", "Password reset not arriving": "Password reset help", "Two-factor lockout": "Security follow-up",
	"Webhook deliveries delayed": "Known issue", "Signature check fails": "Request logs", "API key rotation": "Security follow-up",
	"Export download fails": "Request logs", "App crashes on login": "Request logs", "Receipt scan fails": "Ask for details",
}

var urgentWords = []string{"urgent", "asap", "emergency", "immediately", "outage", "haster", "umiddelbart", "kritisk", "nedetid", "akutt"}

// guess is what the classifier found: a contact reason (nil for none) and the words that
// matched.
type guess struct {
	topic *topicRow
	hits  []string
	text  string // the subject and the last customer message, as read
}

// classify picks the reason with the most matching keywords; a tie goes to the longer
// matched text, then to the lower id. A reason that is not on offer is not proposed.
func classify(text string, topics []topicRow) guess {
	text = strings.ToLower(text)
	var best *topicRow
	var bestHits []string
	bestLen := 0
	for i, t := range topics {
		if t.ParentID == nil || !t.Offered {
			continue
		}
		var hits []string
		n := 0
		for _, k := range t.Words {
			if strings.Contains(text, strings.ToLower(k)) {
				hits = append(hits, k)
				n += len(k)
			}
		}
		if len(hits) > len(bestHits) || len(hits) == len(bestHits) && len(hits) > 0 && n > bestLen {
			best, bestHits, bestLen = &topics[i], hits, n
		}
	}
	return guess{best, bestHits, ""}
}

type assistSource struct {
	Kind    string `json:"kind"` // "ticket", "macro" or "article"
	ID      int64  `json:"id"`
	Title   string `json:"title"`
	Excerpt string `json:"excerpt"`
}

type suggestionRow struct {
	ID        int64          `json:"id"`
	TicketID  int64          `json:"ticketId"`
	Revision  int            `json:"revision"`
	Kind      string         `json:"kind"`
	Before    string         `json:"before"`
	After     string         `json:"after"`
	Value     string         `json:"value"`
	Rationale string         `json:"rationale"`
	Sources   []assistSource `json:"sources"`
	CreatedAt moment         `json:"createdAt"`
	DecidedBy *string        `json:"decidedBy"`
	Approved  *bool          `json:"approved"`
	Reason    string         `json:"reason"`
}

// proposal is one proposed change before it is stored.
type proposal struct {
	kind, before, after, value, rationale string
	language                              string // of a reply: the one its text is written in
	macro                                 int64
}

// suggestionsAnswer is what the three routes return: the ticket's version now (a proposal
// made at another version is stale), the proposals, and a one-line hint for the inbox.
type suggestionsAnswer struct {
	Revision int             `json:"revision"`
	Items    []suggestionRow `json:"items"`
	Hint     string          `json:"hint"`
}

// reasonOf finds the contact reason the assistant works from: the best keyword match in the
// subject and the last customer message, else the ticket's own reason.
func (c *Ctx) reasonOf(t Ticket) (guess, error) {
	var last string
	_ = c.DB.QueryRow(`SELECT body FROM messages WHERE ticket_id=? AND author_kind='customer' ORDER BY id DESC LIMIT 1`, t.ID).Scan(&last)
	topics, err := topicRows(c.DB, false)
	g := classify(t.Subject+"\n"+last, topics)
	g.text = strings.ToLower(t.Subject + "\n" + last)
	for i := range topics {
		if g.topic == nil && t.TopicID != nil && topics[i].ID == *t.TopicID {
			g.topic = &topics[i]
		}
	}
	return g, err
}

// priorityFor raises the reason's usual priority to urgent for an urgent word, and to high
// for an enterprise organisation.
func (c *Ctx) priorityFor(t Ticket, base, text string) string {
	for _, w := range urgentWords {
		if strings.Contains(text, w) {
			return "urgent"
		}
	}
	var plan string
	_ = c.DB.QueryRow(`SELECT plan FROM organisations WHERE id=?`, t.OrgID).Scan(&plan)
	if plan == "enterprise" && (base == "low" || base == "normal") {
		return "high"
	}
	return base
}

// similar is the three newest solved tickets of a contact reason that the reader may see.
func (c *Ctx) similar(topicID, except int64) ([]assistSource, error) {
	rows, err := c.DB.Query(`SELECT t.id,t.subject,t.status FROM tickets t WHERE t.topic_id=? AND t.status IN ('solved','closed') AND t.id<>? AND `+c.visibleTickets()+
		` ORDER BY t.resolved_at DESC, t.id DESC LIMIT 3`, topicID, except)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []assistSource{}
	for rows.Next() {
		var s assistSource
		var status string
		if err = rows.Scan(&s.ID, &s.Title, &status); err != nil {
			return nil, err
		}
		s.Kind, s.Excerpt = "ticket", status
		out = append(out, s)
	}
	return out, rows.Err()
}

// bestArticle is the newest published article of a contact reason, in the customer's language
// when there is one, as one more source, and the address at which the customer can read it.
func (c *Ctx) bestArticle(topicID int64, language string) (assistSource, string, bool) {
	var s assistSource
	var token string
	err := c.DB.QueryRow(`SELECT id,title,`+excerptSQL("body", 160)+`,share_token FROM kb_articles
	  WHERE topic_id=? AND status='published' ORDER BY locale=? DESC, published_at DESC, id DESC LIMIT 1`, topicID, language).Scan(&s.ID, &s.Title, &s.Excerpt, &token)
	s.Kind, s.Excerpt = "article", excerpt(s.Excerpt, 160)
	return s, c.helpURL(token), err == nil
}

// propose builds the proposals of one ticket and the sources they share.
func (c *Ctx) propose(t Ticket) ([]proposal, []assistSource, error) {
	g, err := c.reasonOf(t)
	if err != nil || g.topic == nil {
		return nil, nil, err
	}
	def := vocabulary(g.topic.code)
	topicID := g.topic.ID
	reason := c.Say(g.topic.Name, g.topic.NameNb)
	sources, err := c.similar(topicID, t.ID)
	if err != nil {
		return nil, nil, err
	}
	matched := c.Say("Kept the contact reason already set: "+reason+".", "Beholdt kontaktårsaken som allerede er satt: "+reason+".")
	if len(g.hits) > 0 {
		quoted := "'" + strings.Join(g.hits, "', '") + "'"
		matched = c.Say("Matched "+quoted+": "+reason+".", "Traff "+quoted+": "+reason+".")
	}
	if len(sources) > 0 {
		n := strconv.Itoa(len(sources))
		matched += c.Say(" "+n+" similar tickets were solved.", " "+n+" lignende saker er løst.")
	}
	var out []proposal
	if q := g.topic.QueueID; q != nil && *q != t.QueueID && c.queueVisible(*q) {
		queueName := c.queueName(*q)
		out = append(out, proposal{kind: "queue", before: t.Queue, after: queueName, value: strconv.FormatInt(*q, 10), rationale: matched + c.Say(" The queue that usually handles it is "+queueName+".", " Køen som vanligvis tar den er "+queueName+".")})
	}
	usual, why := t.Priority, c.Say(" Urgent words or an enterprise plan raise the priority.", " Hastende ord eller en enterprise-plan hever prioriteten.")
	if def != nil {
		usual, why = def.Priority, c.Say(" The usual priority is "+c.priorityName(def.Priority)+"; urgent words or an enterprise plan raise it.", " Vanlig prioritet er "+c.priorityName(def.Priority)+"; hastende ord eller en enterprise-plan hever den.")
	}
	if p := c.priorityFor(t, usual, g.text); p != t.Priority {
		out = append(out, proposal{kind: "priority", before: t.Priority, after: p, value: p, rationale: matched + why})
	}
	if t.TopicID == nil || *t.TopicID != topicID {
		out = append(out, proposal{kind: "topic", before: t.Topic, after: reason, value: topicValue(topicID), rationale: matched})
	}
	if p, ok := c.tagProposal(t, def, matched); ok {
		out = append(out, p)
	}
	if t.Status != "closed" && t.Status != "solved" {
		if p, ok, err := c.replyProposal(t, def, matched); err != nil {
			return nil, nil, err
		} else if ok {
			// The reply is the customer's: this sentence is in the language of the macro above it.
			if a, address, found := c.bestArticle(topicID, p.language); found {
				help := "This article may help: "
				if p.language == "nb" {
					help = "Denne artikkelen kan hjelpe: "
				}
				p.after += "\n\n" + help + a.Title + " (" + address + ")"
				p.value = p.after
				sources = append(sources, a)
			}
			out = append(out, p)
			sources = append(sources, assistSource{Kind: "macro", ID: p.macro, Title: macroNameOf(def)})
		}
	}
	return out, sources, nil
}

func macroNameOf(def *topicDef) string {
	if def != nil && topicMacro[def.Name] != "" {
		return topicMacro[def.Name]
	}
	return "Acknowledge"
}

func (c *Ctx) tagProposal(t Ticket, def *topicDef, matched string) (proposal, bool) {
	if def == nil { // only the seeded reasons know their usual tags
		return proposal{}, false
	}
	have := map[int64]bool{}
	var before []string
	for _, g := range t.Tags {
		have[g.ID] = true
		before = append(before, g.Name)
	}
	var add, names []string
	for _, g := range def.Tags {
		id := int64(g + 1)
		var name string
		if have[id] || c.DB.QueryRow(`SELECT name FROM tags WHERE id=? AND archived=0`, id).Scan(&name) != nil {
			continue
		}
		add, names = append(add, strconv.FormatInt(id, 10)), append(names, name)
	}
	if len(add) == 0 {
		return proposal{}, false
	}
	return proposal{kind: "tags", before: strings.Join(before, ", "), after: strings.Join(append(before, names...), ", "), value: strings.Join(add, ","), rationale: matched + c.Say(" Tickets of this reason carry: "+strings.Join(names, ", ")+".", " Saker med denne årsaken har: "+strings.Join(names, ", ")+".")}, true
}

// replyProposal renders the reason's macro for this ticket in the customer's language.
func (c *Ctx) replyProposal(t Ticket, def *topicDef, matched string) (proposal, bool, error) {
	name := macroNameOf(def)
	var id int64
	if err := c.DB.QueryRow(`SELECT m.id FROM macros m WHERE m.name=? AND m.active=1 AND `+c.visibleMacros(), name).Scan(&id); err != nil {
		if err == sql.ErrNoRows {
			return proposal{}, false, nil
		}
		return proposal{}, false, err
	}
	m, err := c.macro(id)
	if err != nil {
		return proposal{}, false, err
	}
	body, language, _ := c.macroBody(t, m)
	return proposal{kind: "reply", language: language, after: body, value: body, macro: id, rationale: matched + c.Say(" The reply is the macro '"+name+"', filled in for this customer. Approving it sends it.", " Svaret er makroen '"+name+"', fylt ut for denne kunden. Godkjenner du det, sendes det.")}, true, nil
}

// hint is the one line of the inbox: what the assistant would propose, with no write.
func (c *Ctx) hint(t Ticket) string {
	g, err := c.reasonOf(t)
	if err != nil || g.topic == nil {
		return ""
	}
	parts := []string{c.Say(g.topic.Name, g.topic.NameNb)}
	if q := g.topic.QueueID; q != nil && c.queueVisible(*q) {
		parts = append(parts, c.queueName(*q))
	}
	usual := t.Priority
	if def := vocabulary(g.topic.code); def != nil {
		usual = def.Priority
	}
	return strings.Join(append(parts, c.priorityName(c.priorityFor(t, usual, g.text))), " · ")
}

// priorityName is a priority in the reader's words, as Copy.priorityName has it.
func (c *Ctx) priorityName(code string) string {
	switch code {
	case "urgent":
		return c.Say("urgent", "haster")
	case "high":
		return c.Say("high", "høy")
	case "normal":
		return c.Say("normal", "normal")
	case "low":
		return c.Say("low", "lav")
	}
	return code
}

func (c *Ctx) queueName(id int64) string {
	var name string
	_ = c.DB.QueryRow(`SELECT name FROM queues WHERE id=?`, id).Scan(&name)
	return name
}

// suggestionsOf reads the ticket's proposals, newest batch last. Ticket sources the reader
// may not see are dropped here, whoever generated the proposals.
func (c *Ctx) suggestionsOf(t Ticket) (suggestionsAnswer, error) {
	ans := suggestionsAnswer{Revision: t.Version, Items: []suggestionRow{}, Hint: c.hint(t)}
	rows, err := c.DB.Query(`SELECT s.id,s.ticket_id,s.revision,s.kind,s.before,s.after,s.value,s.rationale,s.sources,s.created_at,u.name,s.approved,s.reason
	  FROM suggestions s LEFT JOIN users u ON u.id=s.decided_by WHERE s.ticket_id=? ORDER BY s.id DESC LIMIT 30`, t.ID)
	if err != nil {
		return ans, err
	}
	var raw []string
	for rows.Next() {
		var r suggestionRow
		var sources string
		var by sql.NullString
		var approved sql.NullInt64
		if err = rows.Scan(&r.ID, &r.TicketID, &r.Revision, &r.Kind, &r.Before, &r.After, &r.Value, &r.Rationale, &sources, &r.CreatedAt, &by, &approved, &r.Reason); err != nil {
			rows.Close()
			return ans, err
		}
		if by.Valid {
			r.DecidedBy = &by.String
		}
		if approved.Valid {
			ok := approved.Int64 == 1
			r.Approved = &ok
		}
		raw = append(raw, sources)
		ans.Items = append(ans.Items, r)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return ans, err
	}
	for i := range ans.Items {
		ans.Items[i].Sources = c.visibleSources(raw[i])
	}
	// Oldest first, so a batch reads in the order it was made.
	for a, b := 0, len(ans.Items)-1; a < b; a, b = a+1, b-1 {
		ans.Items[a], ans.Items[b] = ans.Items[b], ans.Items[a]
	}
	return ans, nil
}

func (c *Ctx) visibleSources(raw string) []assistSource {
	var all []assistSource
	_ = json.Unmarshal([]byte(raw), &all)
	out := []assistSource{}
	for _, s := range all {
		if s.Kind == "ticket" && !exists(c.DB, `SELECT COUNT(*) FROM tickets t WHERE t.id=? AND `+c.visibleTickets(), s.ID) {
			continue
		}
		out = append(out, s)
	}
	return out
}

func listSuggestions(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	return c.suggestionsOf(t)
}

// generateSuggestions replaces the ticket's undecided proposals with fresh ones made at the
// ticket's version now.
func generateSuggestions(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	props, sources, err := c.propose(t)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM suggestions WHERE ticket_id=? AND decided_by IS NULL`, id); err != nil {
		return nil, err
	}
	c.NoAudit() // a proposal changes nothing until somebody decides on it
	raw, _ := json.Marshal(append([]assistSource{}, sources...))
	for _, p := range props {
		if _, err = c.DB.Exec(`INSERT INTO suggestions(ticket_id,revision,kind,before,after,value,rationale,sources,created_at) VALUES(?,?,?,?,?,?,?,?,?)`,
			id, t.Version, p.kind, p.before, p.after, p.value, p.rationale, string(raw), stamp(c.Now())); err != nil {
			return nil, err
		}
	}
	c.Status = 201
	return c.suggestionsOf(t)
}
