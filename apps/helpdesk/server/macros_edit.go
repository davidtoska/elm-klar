package main

import (
	"database/sql"
	"errors"
	"net/http"
	"regexp"
	"strconv"
	"strings"
)

// A macro is a reply in one or two languages plus an ordered list of actions (S28).
// The English body is also kept in macros.body, which the automations read.

type MacroAction struct {
	Kind  string `json:"kind"`
	Value string `json:"value"`
}

type Macro struct {
	ID          int64             `json:"id"`
	Name        string            `json:"name"`
	Description string            `json:"description"`
	Body        string            `json:"body"`
	Bodies      map[string]string `json:"bodies"`
	Actions     []MacroAction     `json:"actions"`
	QueueID     *int64            `json:"queueId"`
	Queue       string            `json:"queue"`
	Active      bool              `json:"active"`
	UsageCount  int               `json:"usageCount"`
	Version     int               `json:"version"`
	Internal    bool              `json:"internal"`
	UpdatedAt   moment            `json:"updatedAt"`
	// The first action of each older kind, for the reply box and bulk menu.
	SetStatus   string `json:"setStatus"`
	SetPriority string `json:"setPriority"`
	AddTagID    *int64 `json:"addTagId"`
	AssignToMe  bool   `json:"assignToMe"`
}

const macroColumns = `SELECT m.id,m.name,m.description,m.body,m.queue_id,COALESCE(q.name,''),m.active,m.usage_count,m.version,m.internal,m.updated_at FROM macros m LEFT JOIN queues q ON q.id=m.queue_id `

var macroKinds = []string{"setStatus", "setPriority", "addTag", "removeTag", "assignTo"}

func scanMacro(row scanner) (Macro, error) {
	var m Macro
	var queue sql.NullInt64
	var active, internal int
	err := row.Scan(&m.ID, &m.Name, &m.Description, &m.Body, &queue, &m.Queue, &active, &m.UsageCount, &m.Version, &internal, &m.UpdatedAt)
	if queue.Valid {
		m.QueueID = &queue.Int64
	}
	m.Active, m.Internal = active == 1, internal == 1
	m.Bodies = map[string]string{"en": m.Body}
	m.Actions = []MacroAction{}
	return m, err
}

// fillMacros adds bodies and actions, and the older single-valued fields derived from them.
func fillMacros(db DB, items []Macro) error {
	at := map[int64]int{}
	for i := range items {
		at[items[i].ID] = i
	}
	rows, err := db.Query(`SELECT macro_id,locale,body FROM macro_bodies`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id int64
		var locale, body string
		if err = rows.Scan(&id, &locale, &body); err != nil {
			rows.Close()
			return err
		}
		if i, ok := at[id]; ok {
			items[i].Bodies[locale] = body
		}
	}
	rows.Close()
	rows, err = db.Query(`SELECT macro_id,kind,value FROM macro_actions ORDER BY macro_id,position`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var a MacroAction
		if err = rows.Scan(&id, &a.Kind, &a.Value); err != nil {
			return err
		}
		if i, ok := at[id]; ok {
			m := &items[i]
			m.Actions = append(m.Actions, a)
			n, _ := strconv.ParseInt(a.Value, 10, 64)
			switch {
			case a.Kind == "setStatus" && m.SetStatus == "":
				m.SetStatus = a.Value
			case a.Kind == "setPriority" && m.SetPriority == "":
				m.SetPriority = a.Value
			case a.Kind == "addTag" && m.AddTagID == nil && n > 0:
				m.AddTagID = &n
			case a.Kind == "assignTo" && a.Value == "me":
				m.AssignToMe = true
			}
		}
	}
	return rows.Err()
}

func (c *Ctx) macro(id int64) (Macro, error) {
	items, err := c.macros(`m.id=?`, id)
	if err != nil {
		return Macro{}, err
	}
	if len(items) == 0 {
		return Macro{}, c.Fail(404, "notFound", "That macro does not exist.", "Makroen finnes ikke.")
	}
	return items[0], nil
}

// macros reads the macros a condition holds for, of those the user may see: a macro for a restricted
// queue would tell of the queue, so for anybody else it does not exist.
func (c *Ctx) macros(where string, args ...any) ([]Macro, error) {
	rows, err := c.DB.Query(macroColumns+`WHERE `+c.visibleMacros()+` AND `+where+` ORDER BY m.name COLLATE NOCASE`, args...)
	if err != nil {
		return nil, err
	}
	items := []Macro{}
	for rows.Next() {
		m, err := scanMacro(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		items = append(items, m)
	}
	rows.Close()
	return items, fillMacros(c.DB, items)
}

// listMacros: people who write macros see all of them, but for the queues they may not know of; everyone else the active ones that
// are for every queue or one of theirs.
func listMacros(c *Ctx) (any, error) {
	var items []Macro
	var err error
	if c.User.Can("macro.write") {
		items, err = c.macros(`1=1`)
	} else {
		items, err = c.macros(`m.active=1 AND (m.queue_id IS NULL OR m.queue_id IN (SELECT queue_id FROM queue_members WHERE user_id=?))`, c.User.ID)
	}
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items}, nil
}

var placeholderPattern = regexp.MustCompile(`\{\{([^{}]*)\}\}`)

var knownPlaceholders = []string{"customer.name", "customer.firstName", "agent.name", "agent.signature", "ticket.id", "ticket.subject", "organisation.name"}

// unknownPlaceholder returns the first placeholder in text that no macro may use, or "".
func unknownPlaceholder(text string) string {
	for _, m := range placeholderPattern.FindAllStringSubmatch(text, -1) {
		if name := strings.TrimSpace(m[1]); !contains(knownPlaceholders, name) {
			return "{{" + name + "}}"
		}
	}
	return ""
}

type macroInput struct {
	Name        string            `json:"name"`
	Description string            `json:"description"`
	Body        string            `json:"body"`
	Bodies      map[string]string `json:"bodies"`
	Actions     []MacroAction     `json:"actions"`
	QueueID     *int64            `json:"queueId"`
	Active      *bool             `json:"active"`
	Internal    bool              `json:"internal"`
	Version     int               `json:"version"`
	SetStatus   string            `json:"setStatus"`
	SetPriority string            `json:"setPriority"`
	AddTagID    *int64            `json:"addTagId"`
	AssignToMe  bool              `json:"assignToMe"`
}

// normalise folds the older single-valued fields into bodies and actions.
func (in *macroInput) normalise() {
	in.Name = strings.TrimSpace(in.Name)
	in.Description = strings.TrimSpace(in.Description)
	if in.Bodies == nil {
		in.Bodies = map[string]string{}
	}
	if in.Bodies["en"] == "" {
		in.Bodies["en"] = in.Body
	}
	if strings.TrimSpace(in.Bodies["nb"]) == "" {
		delete(in.Bodies, "nb")
	}
	if in.Actions == nil {
		in.Actions = []MacroAction{}
		if in.SetStatus != "" {
			in.Actions = append(in.Actions, MacroAction{"setStatus", in.SetStatus})
		}
		if in.SetPriority != "" {
			in.Actions = append(in.Actions, MacroAction{"setPriority", in.SetPriority})
		}
		if in.AddTagID != nil {
			in.Actions = append(in.Actions, MacroAction{"addTag", strconv.FormatInt(*in.AddTagID, 10)})
		}
		if in.AssignToMe {
			in.Actions = append(in.Actions, MacroAction{"assignTo", "me"})
		}
	}
}

// checkBodies reports a body of the wrong length or with a placeholder nobody knows, on the
// field of its language: body (English) or bodyNb.
func (c *Ctx) checkBodies(bodies map[string]string) error {
	f := c.Fields()
	for _, l := range []struct{ locale, field string }{{"en", "body"}, {"nb", "bodyNb"}} {
		text, has := bodies[l.locale]
		if n := length(text); l.locale == "en" && (n < 1 || n > 5000) || has && n > 5000 {
			f.Add(l.field, "The reply must be 1 to 5 000 characters.", "Svaret må være 1 til 5 000 tegn.")
		} else if bad := unknownPlaceholder(text); bad != "" {
			f.Add(l.field, "Unknown placeholder "+bad+".", "Ukjent plassholder "+bad+".")
		}
	}
	return f.Err()
}

func (c *Ctx) validateMacro(in *macroInput, id int64) error {
	f := c.Fields()
	if n := length(in.Name); n < 2 || n > 60 {
		f.Add("name", "The name must be 2 to 60 characters.", "Navnet må være 2 til 60 tegn.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM macros WHERE name=? AND id<>?`, in.Name, id) {
		f.Add("name", "Another macro has this name.", "En annen makro har dette navnet.")
	}
	if length(in.Description) > 200 {
		f.Add("description", "Use at most 200 characters.", "Bruk høyst 200 tegn.")
	}
	if in.QueueID != nil && !c.offersQueue(*in.QueueID) {
		f.Add("queueId", "Unknown queue.", "Ukjent kø.")
	}
	if len(in.Actions) > 8 {
		f.Add("actions", "At most 8 actions.", "Høyst 8 handlinger.")
	}
	for _, a := range in.Actions {
		n, _ := strconv.ParseInt(a.Value, 10, 64)
		ok := false
		switch a.Kind {
		case "setStatus":
			ok = contains(allStatuses, a.Value)
		case "setPriority":
			ok = contains(allPriorities, a.Value)
		case "addTag", "removeTag":
			ok = exists(c.DB, `SELECT COUNT(*) FROM tags WHERE id=?`, n)
		case "assignTo":
			ok = a.Value == "me" || exists(c.DB, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, n)
		default:
			f.Add("actions", "Unknown action "+a.Kind+".", "Ukjent handling "+a.Kind+".")
			continue
		}
		if !ok {
			f.Add("actions", "The value of "+a.Kind+" is not valid.", "Verdien til "+a.Kind+" er ikke gyldig.")
		}
	}
	if err := f.Err(); err != nil {
		return err
	}
	return c.checkBodies(in.Bodies)
}

func saveMacro(c *Ctx) (any, error) {
	var id int64
	creating := c.R.Method == http.MethodPost
	var old Macro
	if !creating {
		var err error
		if id, err = c.PathID("id"); err != nil {
			return nil, err
		}
		if old, err = c.macro(id); err != nil {
			return nil, err
		}
	}
	var in macroInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if !creating && in.Version != 0 && in.Version != old.Version {
		return nil, c.Fail(409, "conflict", "Someone else changed this macro. Reload it.", "Noen andre har endret makroen. Last den på nytt.")
	}
	in.normalise()
	if err := c.validateMacro(&in, id); err != nil {
		return nil, err
	}
	active := 1
	if in.Active != nil {
		active = boolInt(*in.Active)
	}
	now := stamp(c.Now())
	if creating {
		res, err := c.DB.Exec(`INSERT INTO macros(name,description,body,queue_id,active,internal,updated_at) VALUES(?,?,?,?,?,?,?)`,
			in.Name, in.Description, in.Bodies["en"], in.QueueID, active, boolInt(in.Internal), now)
		if err != nil {
			return nil, err
		}
		id, _ = res.LastInsertId()
	} else if _, err := c.DB.Exec(`UPDATE macros SET name=?,description=?,body=?,queue_id=?,active=?,internal=?,updated_at=?,version=version+1 WHERE id=?`,
		in.Name, in.Description, in.Bodies["en"], in.QueueID, active, boolInt(in.Internal), now, id); err != nil {
		return nil, err
	}
	if err := c.writeMacroParts(id, in); err != nil {
		return nil, err
	}
	action, changes := "macro.update", changesOf([][3]string{{"name", old.Name, in.Name}, {"queueId", idText(old.QueueID), idText(in.QueueID)},
		{"active", boolText(old.Active), boolText(active == 1)}, {"internal", boolText(old.Internal), boolText(in.Internal)}})
	if creating {
		action, changes = "macro.create", nil
	}
	if err := c.Audit(action, "macro", id, in.Name, changes); err != nil {
		return nil, err
	}
	m, err := c.macro(id)
	if err != nil {
		return nil, err
	}
	if creating {
		c.Status = http.StatusCreated
	}
	return m, nil
}

func (c *Ctx) writeMacroParts(id int64, in macroInput) error {
	if _, err := c.DB.Exec(`DELETE FROM macro_bodies WHERE macro_id=?`, id); err != nil {
		return err
	}
	if _, err := c.DB.Exec(`DELETE FROM macro_actions WHERE macro_id=?`, id); err != nil {
		return err
	}
	for locale, body := range in.Bodies {
		if _, err := c.DB.Exec(`INSERT INTO macro_bodies(macro_id,locale,body) VALUES(?,?,?)`, id, locale, body); err != nil {
			return err
		}
	}
	for i, a := range in.Actions {
		if _, err := c.DB.Exec(`INSERT INTO macro_actions(macro_id,position,kind,value) VALUES(?,?,?,?)`, id, i, a.Kind, a.Value); err != nil {
			return err
		}
	}
	return nil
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
	var using string
	err = c.DB.QueryRow(`SELECT a.name FROM automations a JOIN automation_actions x ON x.automation_id=a.id WHERE x.kind='sendReply' AND x.value=? LIMIT 1`, strconv.FormatInt(id, 10)).Scan(&using)
	if err == nil {
		return nil, c.Fail(409, "inUse", "The automation \""+using+"\" sends this macro. Change the automation first.", "Automatiseringen «"+using+"» sender denne makroen. Endre automatiseringen først.")
	}
	if !errors.Is(err, sql.ErrNoRows) {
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
