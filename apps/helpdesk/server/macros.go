package main

import (
	"database/sql"
	"errors"
	"net/http"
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
	t, err := c.ticket(id)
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
	body := c.renderMacro(t, m)
	waitingOn := ""
	if m.SetStatus == "pending" {
		waitingOn = "customer" // a macro answers the customer, so "pending" means waiting on them
	}
	if err := c.addMessage(t, body, m.Internal, m.SetStatus, waitingOn, nil, "macro", &m.ID); err != nil {
		return err
	}
	return c.macroActions(t, m)
}

// macroActions applies what a macro changes besides its reply and status: the priority,
// a tag, and assigning the ticket to the person who used it.
func (c *Ctx) macroActions(t Ticket, m Macro) error {
	id := t.ID
	var err error
	if m.SetPriority != "" && m.SetPriority != t.Priority {
		if _, err = c.DB.Exec(`UPDATE tickets SET priority=? WHERE id=?`, m.SetPriority, id); err != nil {
			return err
		}
		env, err := loadSlaEnv(c.DB)
		if err != nil {
			return err
		}
		if err = applySLA(c.DB, env, id, c.Now(), slaChange{who: userActor(c.User), cause: c.cause}); err != nil {
			return err
		}
		if err = c.event(id, "priority", t.Priority, m.SetPriority); err != nil {
			return err
		}
	}
	if m.AddTagID != nil {
		res, err := c.DB.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, id, *m.AddTagID)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 1 {
			var name string
			if err = c.DB.QueryRow(`SELECT name FROM tags WHERE id=?`, *m.AddTagID).Scan(&name); err != nil {
				return err
			}
			if err = c.event(id, "tag.add", "", name); err != nil {
				return err
			}
		}
	}
	if m.AssignToMe && c.canAssign(t.AssigneeID, &c.User.ID) {
		var now int64
		if err = c.DB.QueryRow(`SELECT COALESCE(assignee_id,0) FROM tickets WHERE id=?`, id).Scan(&now); err != nil {
			return err
		}
		if _, err = c.DB.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, c.User.ID, id); err != nil {
			return err
		}
		if now != c.User.ID {
			from := "none"
			if now != 0 {
				from = strconv.FormatInt(now, 10)
			}
			if err = c.event(id, "assignee", from, idText(&c.User.ID)); err != nil {
				return err
			}
		}
	}
	return nil
}

type Macro struct {
	ID          int64  `json:"id"`
	Name        string `json:"name"`
	Body        string `json:"body"`
	SetStatus   string `json:"setStatus"`
	SetPriority string `json:"setPriority"`
	AddTagID    *int64 `json:"addTagId"`
	AssignToMe  bool   `json:"assignToMe"`
	Internal    bool   `json:"internal"`
	UpdatedAt   moment `json:"updatedAt"`
}

const macroColumns = `SELECT id,name,body,set_status,set_priority,add_tag_id,assign_to_me,internal,updated_at FROM macros `

func scanMacro(row scanner) (Macro, error) {
	var m Macro
	var tag sql.NullInt64
	var me, internal int
	err := row.Scan(&m.ID, &m.Name, &m.Body, &m.SetStatus, &m.SetPriority, &tag, &me, &internal, &m.UpdatedAt)
	if tag.Valid {
		m.AddTagID = &tag.Int64
	}
	m.AssignToMe, m.Internal = me == 1, internal == 1
	return m, err
}

func (c *Ctx) macro(id int64) (Macro, error) {
	m, err := scanMacro(c.DB.QueryRow(macroColumns+`WHERE id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return m, c.Fail(404, "notFound", "That macro does not exist.", "Makroen finnes ikke.")
	}
	return m, err
}

func listMacros(c *Ctx) (any, error) {
	rows, err := c.DB.Query(macroColumns + `ORDER BY name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Macro{}
	for rows.Next() {
		m, err := scanMacro(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, m)
	}
	return map[string]any{"items": items}, rows.Err()
}

func (c *Ctx) validateMacro(m *Macro, id int64) error {
	f := c.Fields()
	m.Name = strings.TrimSpace(m.Name)
	if n := length(m.Name); n < 2 || n > 60 {
		f.Add("name", "The name must be 2 to 60 characters.", "Navnet må være 2 til 60 tegn.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM macros WHERE name=? AND id<>?`, m.Name, id) {
		f.Add("name", "Another macro has this name.", "En annen makro har dette navnet.")
	}
	if n := length(m.Body); n < 1 || n > 5000 {
		f.Add("body", "The reply must be 1 to 5 000 characters.", "Svaret må være 1 til 5 000 tegn.")
	}
	if m.SetStatus != "" && !contains(allStatuses, m.SetStatus) {
		f.Add("setStatus", "Choose a status or leave it empty.", "Velg en status eller la feltet stå tomt.")
	}
	if m.SetPriority != "" && !contains(allPriorities, m.SetPriority) {
		f.Add("setPriority", "Choose a priority or leave it empty.", "Velg en prioritet eller la feltet stå tomt.")
	}
	if m.AddTagID != nil && !exists(c.DB, `SELECT COUNT(*) FROM tags WHERE id=?`, *m.AddTagID) {
		f.Add("addTagId", "Unknown tag.", "Ukjent merke.")
	}
	if err := f.Err(); err != nil {
		return err
	}
	return nil
}

func saveMacro(c *Ctx) (any, error) {
	var id int64
	creating := c.R.Method == http.MethodPost
	if !creating {
		var err error
		if id, err = c.PathID("id"); err != nil {
			return nil, err
		}
		if _, err = c.macro(id); err != nil {
			return nil, err
		}
	}
	var in Macro
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateMacro(&in, id); err != nil {
		return nil, err
	}
	now := stamp(c.Now())
	if creating {
		res, err := c.DB.Exec(`INSERT INTO macros(name,body,set_status,set_priority,add_tag_id,assign_to_me,internal,updated_at) VALUES(?,?,?,?,?,?,?,?)`,
			in.Name, in.Body, in.SetStatus, in.SetPriority, in.AddTagID, boolInt(in.AssignToMe), boolInt(in.Internal), now)
		if err != nil {
			return nil, err
		}
		id, _ = res.LastInsertId()
	} else if _, err := c.DB.Exec(`UPDATE macros SET name=?,body=?,set_status=?,set_priority=?,add_tag_id=?,assign_to_me=?,internal=?,updated_at=? WHERE id=?`,
		in.Name, in.Body, in.SetStatus, in.SetPriority, in.AddTagID, boolInt(in.AssignToMe), boolInt(in.Internal), now, id); err != nil {
		return nil, err
	}
	action := "macro.update"
	if creating {
		action = "macro.create"
	}
	if err := c.Audit(action, "macro", id, in.Name, nil); err != nil {
		return nil, err
	}
	m, err := c.macro(id)
	if err != nil {
		return nil, err
	}
	if creating {
		c.Status = http.StatusCreated
		return m, nil
	}
	return m, nil
}

func deleteMacro(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	m, err := c.macro(id)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM macros WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("macro.delete", "macro", id, m.Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}
