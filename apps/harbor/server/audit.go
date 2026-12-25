package main

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"strings"
	"sync"
)

type AuditEntry struct {
	ID     int    `json:"id"`
	Actor  string `json:"actor"`
	Action string `json:"action"`
	// The action as the catalogue names it, in both languages.
	ActionLabel string `json:"actionLabel"`
	Record      string `json:"record"`
	Revision    int    `json:"revision"`
	At          string `json:"at"`
	Summary     string `json:"summary"`
	Command     string `json:"command"`
	// H4: who, what kind of record, its number, and the fields that changed.
	ActorName string          `json:"actorName"`
	Kind      string          `json:"kind"`
	Number    string          `json:"number"`
	Detail    json.RawMessage `json:"detail"`
	Origin    string          `json:"origin"`
}

// appendAudit writes an audit row without a field diff.
func appendAudit(db DB, a Actor, command, action string, r Record, summary string) error {
	return appendAuditDetail(db, a, command, action, r, summary, nil)
}

// appendAuditDetail writes the row with `detail` = {"changes":[{field,from,to}]}.
func appendAuditDetail(db DB, a Actor, command, action string, r Record, summary string, changes []Object) error {
	name := a.Name
	if name == "" {
		_ = db.QueryRow(`SELECT name FROM memberships WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&name)
	}
	var number string
	_ = db.QueryRow(`SELECT number FROM records WHERE org=? AND id=?`, r.Org, r.ID).Scan(&number)
	if changes == nil {
		changes = []Object{}
	}
	return writeAudit(db, auditRow{Org: a.Org, Actor: a.ID, ActorName: name, Command: command, Action: action, Record: r.ID, Revision: r.Revision, At: now(), Origin: originOf(a), Summary: summary, Kind: r.Kind, Number: number}, Object{"changes": changes})
}

// originOf tells the simulated company's acts from a person's.
func originOf(a Actor) string {
	if a.Role == systemActor {
		return "system"
	}
	return "human"
}

// Harbor's audit trail is klar-go's klar_audit (K1): the organisation is tenant_id, the person
// user_id (the membership's rowid) and user_name, the record entity and entity_id; Harbor's own
// fields (org, actor, command, revision, origin, number) are in detail next to "changes". A row
// of the package itself (sign-in, request.write) has no origin and is not part of Harbor's trail.
const (
	auditFrom  = `klar_audit k JOIN organizations o ON o.rowid=k.tenant_id`
	auditOwn   = `json_extract(k.detail,'$.origin') IS NOT NULL`
	auditOrg   = `o.id`
	auditActor = `json_extract(k.detail,'$.actor')`
	// auditDetail is detail without Harbor's own fields: {"changes":[...]}.
	auditDetail = `json_remove(k.detail,'$.org','$.actor','$.command','$.revision','$.origin','$.number')`
)

// writeAudit adds one row of Harbor's trail to klar_audit. In a request a klar-go change could use
// Ctx.Audit, but the trail is also written by commands run outside one (tests, the seed).
func writeAudit(db DB, r auditRow, detail Object) error {
	if detail == nil {
		detail = Object{"changes": []Object{}}
	}
	detail["org"], detail["actor"], detail["command"], detail["revision"], detail["origin"], detail["number"] = r.Org, r.Actor, r.Command, r.Revision, r.Origin, r.Number
	_, e := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key,tenant_id)
VALUES(?,(SELECT rowid FROM memberships WHERE org=? AND actor=?),?,?,?,?,?,?,'',(SELECT rowid FROM organizations WHERE id=?))`,
		r.At, r.Org, r.Actor, r.ActorName, r.Action, r.Kind, r.Record, r.Summary, encoded(detail), r.Org)
	return e
}

func auditEntries(db DB, org, record string, limit int) ([]AuditEntry, error) {
	where := auditOwn + " AND " + auditOrg + "=?"
	args := []any{org}
	if record != "" {
		where += " AND k.entity_id=?"
		args = append(args, record)
	}
	args = append(args, limit)
	rows, e := db.Query(`SELECT k.id,`+auditActor+`,k.action,k.entity_id,json_extract(k.detail,'$.revision'),k.at,k.summary,json_extract(k.detail,'$.command'),k.user_name,k.entity,json_extract(k.detail,'$.number'),`+auditDetail+`,json_extract(k.detail,'$.origin') FROM `+auditFrom+` WHERE `+where+` ORDER BY k.id DESC LIMIT ?`, args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []AuditEntry{}
	for rows.Next() {
		var entry AuditEntry
		var detail string
		if e = rows.Scan(&entry.ID, &entry.Actor, &entry.Action, &entry.Record, &entry.Revision, &entry.At, &entry.Summary, &entry.Command, &entry.ActorName, &entry.Kind, &entry.Number, &detail, &entry.Origin); e != nil {
			return nil, e
		}
		entry.Detail = json.RawMessage(detail)
		entry.ActionLabel = actionName(entry.Kind, entry.Action)
		if title, found := strings.CutPrefix(entry.Summary, "Created "); found {
			entry.Summary = say(entry.Summary, "Opprettet "+title)
		} else if title, found := strings.CutPrefix(entry.Summary, "Submitted "); found {
			entry.Summary = say(entry.Summary, "Sendte inn "+title)
		}
		out = append(out, entry)
	}
	return out, rows.Err()
}

// auditFilters answers P/audit-filters: the people, actions and kinds the log can be narrowed to.
func (c *Ctx) auditFilters() (any, error) {
	people, e := c.db.Query(`SELECT actor,name FROM memberships WHERE org=? ORDER BY name,actor`, c.a.Org)
	if e != nil {
		return nil, e
	}
	actors, e := scanAll(people, func(rows *sql.Rows) (any, error) {
		var o Option
		e := rows.Scan(&o.Value, &o.Label)
		return o, e
	})
	if e != nil {
		return nil, e
	}
	out := Object{"actors": actors}
	label := actionLabels(c.s.languageOf(c.r, c.a))
	for name, column := range map[string]string{"actions": "k.action", "kinds": "k.entity"} {
		rows, e := c.db.Query(`SELECT DISTINCT `+column+` FROM `+auditFrom+` WHERE `+auditOwn+` AND `+auditOrg+`=? AND `+column+`!='' ORDER BY 1`, c.a.Org)
		if e != nil {
			return nil, e
		}
		if out[name], e = scanAll(rows, func(rows *sql.Rows) (any, error) {
			var o Option
			e := rows.Scan(&o.Value)
			o.Label = label("", o.Value)
			return o, e
		}); e != nil {
			return nil, e
		}
	}
	return out, nil
}

// otherActions are words of the log that are no action of the catalogue: what the application did
// itself, and the steps of the seeded history.
var otherActions = map[string]Text{
	"comment-shared": text("Shared comment", "Delt kommentar"), "comment-internal": text("Internal comment", "Intern kommentar"),
	"publish": text("Publish prices", "Publiser priser"), "export": text("Export CSV", "Eksporter CSV"), "export.csv": text("Export CSV", "Eksporter CSV"), "auth.switch": text("Switch person", "Bytt person"),
	"notify": text("Notify", "Varsle"), "create-purchases": text("Create purchases", "Opprett innkjøp"), "matching-settings": text("Change matching limits", "Endre avviksgrenser"),
	"auth.login": text("Sign in", "Logg inn"), "auth.logout": text("Sign out", "Logg ut"),
	"confirm": text("Confirm", "Bekreft"), "start": text("Start", "Start"), "fulfil": text("Fulfil", "Oppfyll"), "close": text("Close", "Lukk"), "expire": text("Expire", "Utløp"),
	"issue": text("Issue", "Utsted"), "settle": text("Settle", "Gjør opp"), "credit": text("Credit", "Krediter"), "pick": text("Pick", "Plukk"), "plan": text("Plan", "Planlegg"), "dispatch": text("Dispatch", "Send"),
}

// actionLabels gives the name of an action of a kind as the catalogue has it in a language; with no
// kind, the name it has at the first kind with such an action.
func actionLabels(language string) func(kind, action string) string {
	names := map[string]string{}
	for _, kind := range resourceKinds {
		actions := actionCatalog(kind)
		if create, ok := createAction(kind); ok {
			actions = append(actions, create)
		}
		for _, a := range actions {
			name := a.inLanguage(language).Label
			names[kind+"."+a.ID] = name
			if names["."+a.ID] == "" {
				names["."+a.ID] = name
			}
		}
	}
	return func(kind, action string) string {
		if name := names[kind+"."+action]; name != "" {
			return name
		}
		if name, ok := otherActions[action]; ok {
			if language == "nb" {
				return name.Nb
			}
			return name.En
		}
		// An act of one kind can change a record of another: settling an invoice changes its order.
		if name := names["."+action]; name != "" {
			return name
		}
		return strings.ReplaceAll(action, "-", " ")
	}
}

// catalogueNames are the labels of every action in both languages, read once.
var catalogueNames = sync.OnceValue(func() [2]func(kind, action string) string {
	return [2]func(kind, action string) string{actionLabels("en"), actionLabels("nb")}
})

func actionName(kind, action string) string {
	names := catalogueNames()
	return say(names[0](kind, action), names[1](kind, action))
}

func labelled(items any, language string) any {
	rows, _ := items.([]any)
	label := actionLabels(language)
	for i, item := range rows {
		if row, ok := item.(auditRow); ok {
			row.ActionLabel = label(row.Kind, row.Action)
			rows[i] = row
		}
	}
	return items
}

// auditEntry answers P/audit-entries/{id}: one row with the fields that changed. An administrator
// may read the log but not, say, an order: the changes of such a record are left out (`hidden`).
func (c *Ctx) auditEntry() (any, error) {
	l := auditList(c.a)
	l.Where("k.id=?", c.params["id"])
	rows, e := l.query(c.db, "k.id", 1, 0)
	if e != nil {
		return nil, e
	}
	found, e := scanAll(rows, scanAuditRow)
	if e != nil {
		return nil, e
	}
	if len(found) == 0 {
		return nil, fail(404, "notFound", say("The audit log has no such entry.", "Revisjonsloggen har ingen slik post."))
	}
	row := labelled(found, c.s.languageOf(c.r, c.a)).([]any)[0].(auditRow)
	var detail string
	if e = c.db.QueryRow(`SELECT `+auditDetail+` FROM klar_audit k WHERE k.id=?`, row.ID).Scan(&detail); e != nil {
		return nil, e
	}
	permission := readPermission(row.Kind)
	hidden := permission != "" && !strings.HasPrefix(permission, "admin.") && !can(c.a, permission)
	if hidden {
		detail = `{"changes":[]}`
	}
	detail = readableChanges(c.db, c.a.Org, row.Record, detail)
	return Object{"entry": row, "detail": json.RawMessage(detail), "hidden": hidden}, nil
}

func (s *Server) auditList(r *http.Request, a Actor) (any, error) {
	if a.Role == "customer" || a.Role == "supplier" {
		return nil, fail(403, "forbidden", say("Internal audit history is not shared with external contacts.", "Intern revisjonshistorikk deles ikke med eksterne kontakter."))
	}
	items, e := auditEntries(s.store.db, a.Org, r.URL.Query().Get("record"), 100)
	if e != nil {
		return nil, e
	}
	return items, nil
}
