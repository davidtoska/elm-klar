package main

import (
	"database/sql"
	"errors"
	"net/http"
	"strconv"
	"strings"
)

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
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	c.cause = "macro:" + strconv.FormatInt(mid, 10)
	if err = c.applyMacroTo(t, m); err != nil {
		return nil, err
	}
	if err = c.audit("ticket.macro", "ticket", id, m.Name, ""); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

// applyMacroTo writes the macro's reply and its changes on one ticket; the caller has
// checked membership and set the cause. The single route and the bulk route share it.
func (c *Ctx) applyMacroTo(t Ticket, m Macro) error {
	id := t.ID
	body := strings.NewReplacer("{{customer.name}}", t.Customer, "{{agent.name}}", c.user.Name, "{{ticket.id}}", strconv.FormatInt(t.ID, 10)).Replace(m.Body)
	waitingOn := ""
	if m.SetStatus == "pending" {
		waitingOn = "customer" // a macro answers the customer, so "pending" means waiting on them
	}
	if err := c.addMessage(t, body, m.Internal, m.SetStatus, waitingOn, nil); err != nil {
		return err
	}
	var err error
	if m.SetPriority != "" && m.SetPriority != t.Priority {
		if _, err = c.db.Exec(`UPDATE tickets SET priority=? WHERE id=?`, m.SetPriority, id); err != nil {
			return err
		}
		env, err := loadSlaEnv(c.db)
		if err != nil {
			return err
		}
		if err = applySLA(c.db, env, id, c.now, slaChange{who: userActor(c.user), cause: c.cause}); err != nil {
			return err
		}
		if err = c.event(id, "priority", t.Priority, m.SetPriority); err != nil {
			return err
		}
	}
	if m.AddTagID != nil {
		res, err := c.db.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, id, *m.AddTagID)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 1 {
			var name string
			if err = c.db.QueryRow(`SELECT name FROM tags WHERE id=?`, *m.AddTagID).Scan(&name); err != nil {
				return err
			}
			if err = c.event(id, "tag.add", "", name); err != nil {
				return err
			}
		}
	}
	if m.AssignToMe && c.canAssign(t.AssigneeID, &c.user.ID) {
		var now int64
		if err = c.db.QueryRow(`SELECT COALESCE(assignee_id,0) FROM tickets WHERE id=?`, id).Scan(&now); err != nil {
			return err
		}
		if _, err = c.db.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, c.user.ID, id); err != nil {
			return err
		}
		if now != c.user.ID {
			from := "none"
			if now != 0 {
				from = strconv.FormatInt(now, 10)
			}
			if err = c.event(id, "assignee", from, idText(&c.user.ID)); err != nil {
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

func getMacro(db DB, id int64) (Macro, error) {
	m, err := scanMacro(db.QueryRow(macroColumns+`WHERE id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return m, fail(404, "notFound", "That macro does not exist.", "Makroen finnes ikke.")
	}
	return m, err
}

func listMacros(c *Ctx) (any, error) {
	rows, err := c.db.Query(macroColumns + `ORDER BY name COLLATE NOCASE`)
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
	f := map[string]string{}
	m.Name = strings.TrimSpace(m.Name)
	if n := length(m.Name); n < 2 || n > 60 {
		f["name"] = c.say("The name must be 2 to 60 characters.", "Navnet må være 2 til 60 tegn.")
	} else if exists(c.db, `SELECT COUNT(*) FROM macros WHERE name=? AND id<>?`, m.Name, id) {
		f["name"] = c.say("Another macro has this name.", "En annen makro har dette navnet.")
	}
	if n := length(m.Body); n < 1 || n > 5000 {
		f["body"] = c.say("The reply must be 1 to 5 000 characters.", "Svaret må være 1 til 5 000 tegn.")
	}
	if m.SetStatus != "" && !contains(allStatuses, m.SetStatus) {
		f["setStatus"] = c.say("Choose a status or leave it empty.", "Velg en status eller la feltet stå tomt.")
	}
	if m.SetPriority != "" && !contains(allPriorities, m.SetPriority) {
		f["setPriority"] = c.say("Choose a priority or leave it empty.", "Velg en prioritet eller la feltet stå tomt.")
	}
	if m.AddTagID != nil && !exists(c.db, `SELECT COUNT(*) FROM tags WHERE id=?`, *m.AddTagID) {
		f["addTagId"] = c.say("Unknown tag.", "Ukjent merke.")
	}
	if len(f) > 0 {
		return invalid(f)
	}
	return nil
}

func saveMacro(c *Ctx) (any, error) {
	var id int64
	creating := c.r.Method == http.MethodPost
	if !creating {
		var err error
		if id, err = c.pathID("id"); err != nil {
			return nil, err
		}
		if _, err = getMacro(c.db, id); err != nil {
			return nil, err
		}
	}
	var in Macro
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateMacro(&in, id); err != nil {
		return nil, err
	}
	now := stamp(c.now)
	if creating {
		res, err := c.db.Exec(`INSERT INTO macros(name,body,set_status,set_priority,add_tag_id,assign_to_me,internal,updated_at) VALUES(?,?,?,?,?,?,?,?)`,
			in.Name, in.Body, in.SetStatus, in.SetPriority, in.AddTagID, boolInt(in.AssignToMe), boolInt(in.Internal), now)
		if err != nil {
			return nil, err
		}
		id, _ = res.LastInsertId()
	} else if _, err := c.db.Exec(`UPDATE macros SET name=?,body=?,set_status=?,set_priority=?,add_tag_id=?,assign_to_me=?,internal=?,updated_at=? WHERE id=?`,
		in.Name, in.Body, in.SetStatus, in.SetPriority, in.AddTagID, boolInt(in.AssignToMe), boolInt(in.Internal), now, id); err != nil {
		return nil, err
	}
	action := "macro.update"
	if creating {
		action = "macro.create"
	}
	if err := c.audit(action, "macro", id, in.Name, ""); err != nil {
		return nil, err
	}
	m, err := getMacro(c.db, id)
	if err != nil {
		return nil, err
	}
	if creating {
		return created{m}, nil
	}
	return m, nil
}

func deleteMacro(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	m, err := getMacro(c.db, id)
	if err != nil {
		return nil, err
	}
	if _, err = c.db.Exec(`DELETE FROM macros WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.audit("macro.delete", "macro", id, m.Name, ""); err != nil {
		return nil, err
	}
	return empty{}, nil
}
