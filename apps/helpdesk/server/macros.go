package main

import (
	"strconv"
	"strings"
)

func applyMacro(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	mid, err := c.PathID("macro")
	if err != nil {
		return nil, err
	}
	m, err := c.macro(mid)
	if err != nil {
		return nil, err
	}
	t, err := c.writable(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	var in struct {
		Preview bool `json:"preview"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Preview {
		c.NoAudit() // nothing is written
		return c.macroPreview(t, m)
	}
	c.cause = "macro:" + strconv.FormatInt(mid, 10)
	if err = c.applyMacroTo(t, m); err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.macro", "ticket", id, m.Name, nil); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

// applyMacroTo writes the macro's reply and its changes on one ticket; the caller has
// checked membership and set the cause. The single route and the bulk route share it.
func (c *Ctx) applyMacroTo(t Ticket, m Macro) error {
	body, _, _ := c.macroBody(t, m)
	waitingOn := ""
	if m.SetStatus == "pending" {
		waitingOn = "customer" // a macro answers the customer, so "pending" means waiting on them
	}
	if _, err := c.addMessage(t, body, m.Internal, m.SetStatus, waitingOn, nil, "macro", &m.ID); err != nil {
		return err
	}
	return c.macroActions(t, m)
}

// macroActions applies the macro's actions in their order, after its reply. The status
// went with the reply (addMessage); every other action writes its own ticket event, so the
// history shows them in the order the macro lists them. The macro's use is counted here.
func (c *Ctx) macroActions(t Ticket, m Macro) error {
	id := t.ID
	if _, err := c.DB.Exec(`UPDATE macros SET usage_count=usage_count+1 WHERE id=?`, m.ID); err != nil {
		return err
	}
	for _, a := range m.Actions {
		n, _ := strconv.ParseInt(a.Value, 10, 64)
		switch a.Kind {
		case "setPriority":
			var cur string
			if err := c.DB.QueryRow(`SELECT priority FROM tickets WHERE id=?`, id).Scan(&cur); err != nil {
				return err
			}
			if cur == a.Value {
				continue
			}
			if _, err := c.DB.Exec(`UPDATE tickets SET priority=? WHERE id=?`, a.Value, id); err != nil {
				return err
			}
			env, err := loadSlaEnv(c.DB)
			if err != nil {
				return err
			}
			if err = applySLA(c.DB, env, id, c.Now(), slaChange{who: userActor(c.User), cause: c.cause}); err != nil {
				return err
			}
			if err = c.event(id, "priority", cur, a.Value); err != nil {
				return err
			}
		case "addTag":
			res, err := c.DB.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, id, n)
			if err != nil {
				return err
			}
			if k, _ := res.RowsAffected(); k == 1 {
				if err = c.event(id, "tag.add", "", nameOf(c.DB, "tags", n)); err != nil {
					return err
				}
			}
		case "removeTag":
			res, err := c.DB.Exec(`DELETE FROM ticket_tags WHERE ticket_id=? AND tag_id=?`, id, n)
			if err != nil {
				return err
			}
			if k, _ := res.RowsAffected(); k == 1 {
				if err = c.event(id, "tag.remove", nameOf(c.DB, "tags", n), ""); err != nil {
					return err
				}
			}
		case "assignTo":
			to := c.User.ID
			if a.Value != "me" {
				to = n
			}
			var now int64
			if err := c.DB.QueryRow(`SELECT COALESCE(assignee_id,0) FROM tickets WHERE id=?`, id).Scan(&now); err != nil {
				return err
			}
			var current *int64
			if now != 0 {
				current = &now
			}
			if !c.canAssign(current, &to) || now == to || !mayTake(c.DB, to, t.QueueID) {
				continue
			}
			if _, err := c.DB.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, to, id); err != nil {
				return err
			}
			from := "none"
			if now != 0 {
				from = strconv.FormatInt(now, 10)
			}
			if err := c.event(id, "assignee", from, strconv.FormatInt(to, 10)); err != nil {
				return err
			}
		}
	}
	return nil
}

// macroValues are the placeholders of one ticket and one agent.
type macroValues struct {
	customer, org, subject, agent, signature string
	ticket                                   int64
}

func fillMacro(text string, v macroValues) string {
	return strings.NewReplacer(
		"{{customer.firstName}}", firstWord(v.customer),
		"{{customer.name}}", v.customer,
		"{{agent.name}}", v.agent,
		"{{agent.signature}}", v.signature,
		"{{ticket.id}}", strconv.FormatInt(v.ticket, 10),
		"{{ticket.subject}}", v.subject,
		"{{organisation.name}}", v.org,
	).Replace(text)
}

func (c *Ctx) macroValuesFor(t Ticket) macroValues {
	var signature string
	_ = c.DB.QueryRow(`SELECT signature FROM users WHERE id=?`, c.User.ID).Scan(&signature)
	return macroValues{t.Customer, t.Org, t.Subject, c.User.Name, signature, t.ID}
}

// pickBody chooses the body in the customer's language; English is the fallback, which
// the answer reports so the reply box can say so.
func pickBody(m Macro, language string) (text, used string) {
	if b := m.Bodies[language]; b != "" {
		return b, language
	}
	return m.Bodies["en"], "en"
}

// macroBody renders a macro for one ticket in the customer's language: the text, the
// language used, and whether English stood in for a language the macro lacks.
func (c *Ctx) macroBody(t Ticket, m Macro) (body, used string, fallback bool) {
	var language string
	_ = c.DB.QueryRow(`SELECT language FROM customers WHERE id=?`, t.CustomerID).Scan(&language)
	text, used := pickBody(m, language)
	return fillMacro(text, c.macroValuesFor(t)), used, language != "" && language != used
}

// macroPreview is the answer to a macro apply with preview: the reply as it would be
// sent, the language it is written in, and the changes, with nothing written.
func (c *Ctx) macroPreview(t Ticket, m Macro) (any, error) {
	var language string
	if err := c.DB.QueryRow(`SELECT language FROM customers WHERE id=?`, t.CustomerID).Scan(&language); err != nil {
		return nil, err
	}
	tag := ""
	if m.AddTagID != nil {
		tag = nameOf(c.DB, "tags", *m.AddTagID)
	}
	body, used, fallback := c.macroBody(t, m)
	return map[string]any{
		"macroId":          m.ID,
		"body":             body,
		"internal":         m.Internal,
		"language":         used,
		"customerLanguage": language,
		"fallback":         fallback,
		"changes": map[string]any{
			"status":     m.SetStatus,
			"priority":   m.SetPriority,
			"tag":        tag,
			"assignToMe": m.AssignToMe,
		},
	}, nil
}

// previewMacro renders text from the editor for a sample ticket, or for one the person
// names, in one language. An unknown placeholder is a 422 on the body field.
func previewMacro(c *Ctx) (any, error) {
	var in struct {
		Body     string `json:"body"`
		Language string `json:"language"`
		TicketID int64  `json:"ticketId"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	field := "body"
	if in.Language == "nb" {
		field = "bodyNb"
	}
	if bad := unknownPlaceholder(in.Body); bad != "" {
		return nil, c.Invalid(field, "Unknown placeholder "+bad+".", "Ukjent plassholder "+bad+".")
	}
	v := macroValues{"Kari Nordmann", "Fjord Logistics", "Charged twice for the November invoice", c.User.Name, "", 1042}
	_ = c.DB.QueryRow(`SELECT signature FROM users WHERE id=?`, c.User.ID).Scan(&v.signature)
	if in.TicketID > 0 {
		t, err := c.ticket(in.TicketID)
		if err != nil {
			return nil, err
		}
		v = c.macroValuesFor(t)
	}
	return map[string]any{"body": fillMacro(in.Body, v), "language": in.Language}, nil
}
