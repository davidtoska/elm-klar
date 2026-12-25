package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// The chat under the assistant's proposals (S39). It is as simulated as they are: the
// question is matched against keywords (English and Norwegian), the answer is built from
// the ticket on this server, and nothing outside it is called. An answer is stored whole
// and handed out in 3 to 8 pieces, one per poll, so a client shows it as it grows and can
// stop it. A conversation belongs to one person on one ticket.

// assistIntents are the questions it knows, in the order they are tried.
var assistIntents = []struct {
	name  string
	words []string
}{
	{"summary", []string{"summar", "oppsummer", "sammendrag", "what happened", "hva har skjedd"}},
	{"similar", []string{"similar", "like this", "same problem", "lignende", "liknende", "samme problem"}},
	{"sla", []string{"sla", "due", "deadline", "breach", "how long", "frist", "forfall", "brudd", "hvor lenge"}},
	{"reply", []string{"reply", "draft", "answer", "respond", "write to", "svar", "utkast", "skriv til"}},
}

// intentOf is the first intent one of whose words is in the question, else "help".
func intentOf(question string) string {
	q := strings.ToLower(question)
	for _, i := range assistIntents {
		for _, w := range i.words {
			if strings.Contains(q, w) {
				return i.name
			}
		}
	}
	return "help"
}

type chatMessage struct {
	ID        int64          `json:"id"`
	Role      string         `json:"role"` // "user" or "assistant"
	Body      string         `json:"body"`
	Intent    string         `json:"intent"`
	Tickets   []assistSource `json:"tickets"`
	Stopped   bool           `json:"stopped"`
	CreatedAt moment         `json:"createdAt"`
}

const chatColumns = `SELECT id,role,body,intent,sources,stopped,created_at FROM assist_messages `

func (c *Ctx) scanChat(row scanner) (chatMessage, error) {
	var m chatMessage
	var sources string
	err := row.Scan(&m.ID, &m.Role, &m.Body, &m.Intent, &sources, &m.Stopped, &m.CreatedAt)
	if err == nil {
		err = json.Unmarshal([]byte(sources), &m.Tickets)
	}
	return m, err
}

// assistHistory answers the caller's own conversation on the ticket, the last 50 messages,
// oldest first.
func assistHistory(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if _, err = c.ticket(id); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT * FROM (`+chatColumns+`WHERE ticket_id=? AND user_id=? ORDER BY id DESC LIMIT 50) ORDER BY id`, id, c.User.ID)
	if err != nil {
		return nil, err
	}
	items := []chatMessage{}
	for rows.Next() {
		m, err := c.scanChat(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		items = append(items, m)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	for i := range items {
		items[i].Tickets = c.stillVisible(items[i].Tickets)
	}
	return map[string]any{"items": items}, nil
}

// stillVisible drops the tickets the reader may no longer see.
func (c *Ctx) stillVisible(all []assistSource) []assistSource {
	raw, _ := json.Marshal(all)
	return c.visibleSources(string(raw))
}

type askInput struct {
	Question string `json:"question"`
}

// askAssistant stores the question and the whole answer, and names the run to poll.
func askAssistant(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	var in askInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	in.Question = strings.TrimSpace(in.Question)
	if n := length(in.Question); n < 1 || n > 2000 {
		return nil, c.Invalid("question", "The question must be 1 to 2 000 characters.", "Spørsmålet må være 1 til 2 000 tegn.")
	}
	intent := intentOf(in.Question)
	body, tickets, err := c.assistAnswer(t, intent)
	if err != nil {
		return nil, err
	}
	c.NoAudit() // a question about the ticket, not a change of it
	question, err := c.addChat(id, "user", in.Question, "", nil)
	if err != nil {
		return nil, err
	}
	answer, err := c.addChat(id, "assistant", body, intent, tickets)
	if err != nil {
		return nil, err
	}
	c.Status = 201
	return map[string]any{"question": question, "runId": answer.ID}, nil
}

func (c *Ctx) addChat(ticket int64, role, body, intent string, tickets []assistSource) (chatMessage, error) {
	sources, _ := json.Marshal(append([]assistSource{}, tickets...))
	chunks, _ := json.Marshal(chunksOf(body))
	return c.scanChat(c.DB.QueryRow(`INSERT INTO assist_messages(ticket_id,user_id,role,body,chunks,intent,sources,created_at) VALUES(?,?,?,?,?,?,?,?)
	  RETURNING id,role,body,intent,sources,stopped,created_at`, ticket, c.User.ID, role, body, string(chunks), intent, string(sources), stamp(c.Now())))
}

// chunksOf cuts a text into 3 to 8 pieces at spaces; together they are the text.
func chunksOf(body string) []string {
	words := strings.SplitAfter(body, " ")
	n := min(max(3, min(8, len(words)/10)), len(words))
	out := make([]string, 0, n)
	for i := 0; i < n; i++ {
		out = append(out, strings.Join(words[i*len(words)/n:(i+1)*len(words)/n], ""))
	}
	return out
}

// run reads an answer of the caller's own on a ticket they may still see: its pieces, and
// how many of them the client has (?after=).
func (c *Ctx) run() (m chatMessage, chunks []string, after int, err error) {
	id, err := c.PathID("id")
	if err != nil {
		return
	}
	missing := c.Fail(404, "notFound", "That answer does not exist.", "Svaret finnes ikke.")
	var ticket int64
	var raw string
	err = c.DB.QueryRow(`SELECT ticket_id,chunks FROM assist_messages WHERE id=? AND user_id=? AND role='assistant'`, id, c.User.ID).Scan(&ticket, &raw)
	if errors.Is(err, sql.ErrNoRows) {
		err = missing
	}
	if err != nil {
		return
	}
	if _, err = c.ticket(ticket); err != nil {
		return
	}
	if err = json.Unmarshal([]byte(raw), &chunks); err != nil {
		return
	}
	if v := c.Param("after"); v != "" {
		if after, err = strconv.Atoi(v); err != nil || after < 0 || after > len(chunks) {
			err = c.Invalid("after", "Must be a piece of the answer.", "Må være en del av svaret.")
			return
		}
	}
	m, err = c.scanChat(c.DB.QueryRow(chatColumns+`WHERE id=?`, id))
	return
}

// pollRun hands out the piece after the ones the client has. The last one comes with the
// finished message; a stopped answer has no more pieces.
func pollRun(c *Ctx) (any, error) {
	m, chunks, after, err := c.run()
	if err != nil {
		return nil, err
	}
	chunk := ""
	if after < len(chunks) && !m.Stopped {
		chunk = chunks[after]
		after++
	}
	done := m.Stopped || after == len(chunks)
	ans := map[string]any{"chunk": chunk, "after": after, "done": done, "message": nil}
	if done {
		m.Tickets = c.stillVisible(m.Tickets)
		ans["message"] = m
	}
	return ans, nil
}

// stopRun keeps the pieces the person has read and drops the rest. Stopping twice, or
// after the end, changes nothing.
func stopRun(c *Ctx) (any, error) {
	c.NoAudit()
	m, chunks, after, err := c.run()
	if err != nil {
		return nil, err
	}
	if m.Stopped || after == len(chunks) {
		return m, nil
	}
	kept, _ := json.Marshal(chunks[:after])
	return c.scanChat(c.DB.QueryRow(`UPDATE assist_messages SET body=?,chunks=?,sources='[]',stopped=1 WHERE id=?
	  RETURNING id,role,body,intent,sources,stopped,created_at`, strings.TrimSpace(strings.Join(chunks[:after], "")), string(kept), m.ID))
}

// assistAnswer writes the answer to one intent from the ticket, in the caller's language.
func (c *Ctx) assistAnswer(t Ticket, intent string) (string, []assistSource, error) {
	switch intent {
	case "summary":
		body, err := c.summaryAnswer(t)
		return body, nil, err
	case "similar":
		return c.similarAnswer(t)
	case "sla":
		return c.slaAnswer(t), nil, nil
	case "reply":
		return c.replyAnswer(t)
	}
	return c.Say("I can only do a few things, all from this ticket: **summarise** it, find **similar** tickets, **draft a reply**, and explain the **SLA**. Ask for one of them. I am rule-based, so I do not understand other questions.",
		"Jeg kan bare noen få ting, alle fra denne saken: **oppsummere** den, finne **lignende** saker, lage et **utkast til svar** og forklare **SLA-en**. Be om en av dem. Jeg følger faste regler og forstår ikke andre spørsmål."), nil, nil
}

func (c *Ctx) summaryAnswer(t Ticket) (string, error) {
	var public, notes int
	if err := c.DB.QueryRow(`SELECT COALESCE(SUM(internal=0 AND author_kind<>'system'),0),COALESCE(SUM(internal=1),0) FROM messages WHERE ticket_id=?`, t.ID).Scan(&public, &notes); err != nil {
		return "", err
	}
	said := func(order string) string {
		var body string
		_ = c.DB.QueryRow(`SELECT body FROM messages WHERE ticket_id=? AND author_kind='customer' ORDER BY id `+order+` LIMIT 1`, t.ID).Scan(&body)
		return preview(body)
	}
	who := c.Say("nobody", "ingen")
	if t.Assignee != nil {
		who = *t.Assignee
	}
	turn := c.Say("The customer waits for us.", "Kunden venter på oss.")
	if t.Awaiting != "agent" {
		turn = c.Say("We wait for the customer.", "Vi venter på kunden.")
	}
	if !activeStatuses[t.Status] {
		turn = c.Say("The ticket is "+t.Status+".", "Saken er avsluttet.")
	}
	first, last := said("ASC"), said("DESC")
	out := fmt.Sprintf(c.Say("**%s** from %s at %s, handled by %s in %s. Messages: %d. Internal notes: %d.", "**%s** fra %s hos %s, behandles av %s i %s. Meldinger: %d. Interne notater: %d."),
		t.Subject, t.Customer, t.Org, who, t.Queue, public, notes)
	if first != "" {
		out += "\n\n" + c.Say("The customer first wrote: ", "Kunden skrev først: ") + quoted(first)
	}
	if last != first {
		out += "\n\n" + c.Say("The latest from the customer: ", "Det siste fra kunden: ") + quoted(last)
	}
	return out + "\n\n" + turn, nil
}

func quoted(text string) string { return "\"" + text + "\"" }

func (c *Ctx) similarAnswer(t Ticket) (string, []assistSource, error) {
	g, err := c.reasonOf(t)
	if err != nil {
		return "", nil, err
	}
	none := c.Say("I found no solved ticket with the same contact reason.", "Jeg fant ingen løst sak med samme kontaktårsak.")
	if g.topic == nil {
		return none, nil, nil
	}
	tickets, err := c.similar(g.topic.ID, t.ID)
	if err != nil || len(tickets) == 0 {
		return none, nil, err
	}
	return fmt.Sprintf(c.Say("The newest solved tickets about **%s** are listed below. Open one to see how it was answered.", "De nyeste løste sakene om **%s** står under. Åpne en for å se hvordan den ble besvart."), c.Say(g.topic.Name, g.topic.NameNb)), tickets, nil
}

func (c *Ctx) replyAnswer(t Ticket) (string, []assistSource, error) {
	g, err := c.reasonOf(t)
	if err != nil {
		return "", nil, err
	}
	var def *topicDef
	if g.topic != nil {
		def = vocabulary(g.topic.code)
	}
	p, ok, err := c.replyProposal(t, def, "")
	if err != nil {
		return "", nil, err
	}
	if !ok {
		return c.Say("I have no text for this contact reason.", "Jeg har ingen tekst for denne kontaktårsaken."), nil, nil
	}
	return p.after, nil, nil
}

func (c *Ctx) slaAnswer(t Ticket) string {
	s := t.Sla
	plan := fmt.Sprintf(c.Say("The ticket is on the **%s** plan, which counts in the hours of the calendar **%s**.", "Saken følger avtalen **%s**, som teller i åpningstidene til kalenderen **%s**."), s.PlanName, s.CalendarName)
	if s.PlanName == "" {
		plan = c.Say("The ticket has no SLA plan.", "Saken har ingen SLA-avtale.")
	}
	clock := map[string]string{
		"firstResponse": c.Say("first response", "første svar"),
		"nextResponse":  c.Say("next response", "neste svar"),
		"resolution":    c.Say("resolution", "løsning"),
	}[s.Clock]
	switch {
	case !activeStatuses[t.Status]:
		return plan + " " + c.Say("It is "+t.Status+", so no clock runs; the targets were "+s.State+".", "Den er avsluttet, så ingen klokke går.")
	case !s.Running || s.DueAt == nil:
		return plan + " " + c.Say("No clock runs now: we wait for the customer, and that time does not count.", "Ingen klokke går nå: vi venter på kunden, og den tiden teller ikke.")
	}
	at := fromMillis(*s.DueAt).In(osloZone).Format("2006-01-02 15:04")
	if s.State == "breached" {
		return plan + " " + fmt.Sprintf(c.Say("The target for %s was %s and is **breached**. Answer now; the breach stays on the ticket.", "Målet for %s var %s og er **brutt**. Svar nå; bruddet blir stående på saken."), clock, at)
	}
	return plan + " " + fmt.Sprintf(c.Say("The clock that runs is %s, due %s.", "Klokken som går, er %s, med frist %s."), clock, at) + " " +
		c.Say("It stops when the ticket is set to pending on the customer.", "Den stopper når saken settes på vent på kunden.")
}
