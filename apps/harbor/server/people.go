package main

import (
	"database/sql"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

// People and roles (H25, screen 34). A person is a membership row (sign-in, role, scope, limit,
// warehouses) and a record of the kind `memberships` beside it, which carries the revision, the
// history and the audit trail. The commands below keep the two alike.

// memberRoles are the twelve roles a person can have. `system` (the ticker) is not one of them.
var memberRoles = roles("sales commercial procurement warehouse planner quality finance manager auditor admin customer supplier")

// approvingRoles are the roles with a seat in an approval, so the ones a limit means anything for.
var approvingRoles = roles("commercial finance manager")

// noLimit is the wire word for "approves any amount"; 0 is "may not approve".
const noLimit = "none"

var emailShape = regexp.MustCompile(`^[^\s@]+@[^\s@]+\.[^\s@]+$`)

func validEmail(v string) bool { return emailShape.MatchString(v) && len(v) <= 200 }

func membershipActions() []Action {
	role := field("role", say("Role", "Rolle"), say("What the person may see and do.", "Hva personen kan se og gjøre.")).is("choice")
	scope := optional("scope", say("Customer or supplier", "Kunde eller leverandør"), say("Only for an external contact.", "Bare for en ekstern kontakt.")).is("text")
	return []Action{
		entry("change-role", text("Change role", "Endre rolle"), text("Applies to the person's next request. An approving role starts without the right to approve: set its limit afterwards.", "Gjelder fra personens neste forespørsel. En godkjennende rolle starter uten rett til å godkjenne: sett grensen etterpå."), "admin", "active", role, scope, reasonField),
		entry("set-limit", text("Set approval limit", "Sett godkjenningsgrense"), text("The largest total in NOK the person may approve.", "Den største summen i NOK personen kan godkjenne."), "admin", "active", field("limit", say("Limit", "Grense"), say("Whole minor units, 0 for no approvals, or none for no limit.", "Hele øre, 0 for ingen godkjenninger, eller none for ingen grense.")).is("text"), reasonField),
		entry("set-warehouses", text("Set warehouses", "Velg lagre"), text("Where a warehouse worker may post stock. An empty list is every warehouse.", "Hvor en lagermedarbeider kan føre lager. En tom liste er alle lagre."), "admin", "active", optional("warehouses", say("Warehouses", "Lagre"), say("Warehouse ids with commas between.", "Lager-id-er med komma mellom.")).is("text"), reasonField),
		entry("revoke", text("Deactivate", "Deaktiver"), text("Ends all the person's sessions in this organisation and refuses pending writes.", "Avslutter alle øktene personen har i denne organisasjonen og avviser ventende endringer."), "admin", "active", reasonField),
		entry("restore", text("Reactivate", "Aktiver igjen"), text("Gives back the recorded role and scope. The person must sign in again.", "Gir tilbake den registrerte rollen og tilknytningen. Personen må logge inn på nytt."), "admin", "revoked", reasonField),
	}
}

// inviteAction is the create action of a person. No email is sent: the administrator hands over
// the first password.
func inviteAction() Action {
	return entry("create", text("Add person", "Legg til person"), text("The person can sign in at once with the first password.", "Personen kan logge inn med en gang med det første passordet."), "admin", "",
		field("name", say("Name", "Navn"), "").is("text"), field("email", say("Email", "E-post"), say("The sign-in address; unique in the organisation.", "Adressen personen logger inn med; unik i organisasjonen.")).is("text"), field("password", say("First password", "Første passord"), say("At least 12 characters.", "Minst 12 tegn.")).is("text"),
		field("role", say("Role", "Rolle"), "").is("choice"), optional("scope", say("Customer or supplier", "Kunde eller leverandør"), "").is("text"), optional("limit", say("Approval limit", "Godkjenningsgrense"), "").is("text"), optional("warehouses", say("Warehouses", "Lagre"), "").is("text"))
}

// checkRole gives the scope the role is stored with: an external contact must name a customer or
// supplier of the organisation, and anyone else has none.
func (o Operation) checkRole(role, scope string) (string, error) {
	if !contains(memberRoles, role) {
		return "", invalid("role", say("Choose a supported role.", "Velg en rolle som finnes."))
	}
	kind := map[string]string{"customer": "customers", "supplier": "suppliers"}[role]
	if kind == "" {
		return "", nil
	}
	if strings.TrimSpace(scope) == "" {
		return "", invalid("scope", say("Choose who the person works for.", "Velg hvem personen arbeider for."))
	}
	r, e := getRecord(o.db, o.actor.Org, scope)
	if e != nil || r.Kind != kind {
		return "", invalid("scope", map[string]string{"customers": say("Choose a customer of this organisation.", "Velg en av organisasjonens kunder."), "suppliers": say("Choose a supplier of this organisation.", "Velg en av organisasjonens leverandører.")}[kind])
	}
	return r.ID, nil
}

// checkLimit reads a limit in the wire form; NULL in the table is "no limit".
func checkLimit(role, raw string) (sql.NullInt64, error) {
	raw = strings.TrimSpace(raw)
	if !contains(approvingRoles, role) {
		if raw != "" {
			return sql.NullInt64{}, invalid("limit", say("Only a role that approves has a limit.", "Bare en rolle som godkjenner, har en grense."))
		}
		return sql.NullInt64{}, nil
	}
	switch raw {
	case noLimit:
		return sql.NullInt64{}, nil
	case "":
		return sql.NullInt64{Valid: true}, nil // approves nothing until a limit is set
	}
	n, e := strconv.ParseInt(raw, 10, 64)
	if e != nil || n < 0 || n > 1_000_000_000_000 {
		return sql.NullInt64{}, invalid("limit", say("Enter an amount from 0 to 10 000 000 000 kroner, or choose no limit.", "Skriv et beløp fra 0 til 10 000 000 000 kroner, eller velg ingen grense."))
	}
	return sql.NullInt64{Int64: n, Valid: true}, nil
}

// checkWarehouses reads the ids of a warehouse worker's warehouses.
func (o Operation) checkWarehouses(role, raw string) ([]string, error) {
	ids := []string{}
	for _, id := range splitValues(raw) {
		r, e := getRecord(o.db, o.actor.Org, id)
		if e != nil || r.Kind != "warehouses" {
			return nil, invalid("warehouses", say("Choose warehouses of this organisation.", "Velg blant organisasjonens lagre."))
		}
		if !contains(ids, id) {
			ids = append(ids, id)
		}
	}
	if len(ids) > 0 && role != "warehouse" {
		return nil, invalid("warehouses", say("Only a warehouse worker has a list of warehouses.", "Bare en lagermedarbeider har en liste over lagre."))
	}
	return ids, nil
}

// limitText is a limit as the record and its history hold it.
func limitText(role string, limit sql.NullInt64) any {
	switch {
	case !contains(approvingRoles, role):
		return ""
	case !limit.Valid:
		return noLimit
	}
	return limit.Int64
}

// memberData is the document of a membership record.
func memberData(actor, email, role, scope string, limit sql.NullInt64, warehouses []string) Object {
	return Object{"actor": actor, "email": email, "role": role, "scope": scope, "approvalLimit": limitText(role, limit), "warehouses": warehouses}
}

var notIDLetter = regexp.MustCompile(`[^a-z0-9]+`)

// newActorID makes the id of a person from the first name: "kari", then "kari-2".
func newActorID(db DB, org, name string) (string, error) {
	first := strings.NewReplacer("æ", "ae", "ø", "o", "å", "a").Replace(strings.ToLower(strings.Fields(name)[0]))
	base := strings.Trim(notIDLetter.ReplaceAllString(first, "-"), "-")
	if base == "" {
		base = "person"
	}
	for n := 1; ; n++ {
		id := base
		if n > 1 {
			id += "-" + strconv.Itoa(n)
		}
		var taken int
		if e := db.QueryRow(`SELECT count(*) FROM memberships WHERE org=? AND actor=?`, org, id).Scan(&taken); e != nil {
			return "", e
		}
		if taken == 0 && id != systemActor {
			return id, nil
		}
	}
}

// invite adds a person who can sign in at once. The password is stored as a hash only: it is in no
// record, no history and no answer.
func (o Operation) invite() (Record, error) {
	f := o.command.Fields
	name, email := strings.Join(strings.Fields(f["name"]), " "), strings.ToLower(strings.TrimSpace(f["email"]))
	problems := map[string]string{}
	note := func(e error) {
		if p, ok := e.(*Problem); ok {
			for k, m := range p.Fields {
				problems[k] = m
			}
		}
	}
	if len(name) > 80 {
		problems["name"] = say("Use at most 80 characters.", "Bruk høyst 80 tegn.")
	}
	if !validEmail(email) {
		problems["email"] = say("Enter an email address.", "Skriv en e-postadresse.")
	} else {
		var taken int
		if e := o.db.QueryRow(`SELECT count(*) FROM memberships WHERE org=? AND email=?`, o.actor.Org, email).Scan(&taken); e != nil {
			return Record{}, e
		}
		if taken > 0 {
			problems["email"] = say("A person in this organisation already has this address.", "En person i organisasjonen har alt denne adressen.")
		}
	}
	if n := len([]rune(f["password"])); n < 12 || n > 200 {
		problems["password"] = say("Use 12 to 200 characters.", "Bruk 12 til 200 tegn.")
	}
	scope, e := o.checkRole(f["role"], f["scope"])
	note(e)
	limit, e := checkLimit(f["role"], f["limit"])
	note(e)
	warehouses, e := o.checkWarehouses(f["role"], f["warehouses"])
	note(e)
	if len(problems) > 0 {
		return Record{}, &Problem{Status: 422, Code: "validation", Message: say("Correct the fields marked below.", "Rett feltene som er merket nedenfor."), Fields: problems}
	}
	id, e := newActorID(o.db, o.actor.Org, name)
	if e != nil {
		return Record{}, e
	}
	if _, e = o.db.Exec(`INSERT INTO memberships(org,actor,name,role,scope,email,title,warehouses,approval_limit,password_hash,active) VALUES(?,?,?,?,?,?,'',?,?,?,1)`,
		o.actor.Org, id, name, f["role"], scope, email, strings.Join(warehouses, ","), limit, hashPassword(f["password"])); e != nil {
		return Record{}, e
	}
	return o.add("memberships", name+" · "+f["role"], "active", "", "", "", memberData(id, email, f["role"], scope, limit, warehouses))
}

func (o Operation) membership(r Record) (Record, error) {
	id := str(r.Data, "actor")
	f := o.command.Fields
	if id == o.actor.ID {
		return r, invalid("actor", say("Use a second administrator to change your own authority.", "En annen administrator må endre dine egne rettigheter."))
	}
	var name, email, role, scope, list string
	var limit sql.NullInt64
	if e := o.db.QueryRow(`SELECT name,email,role,scope,warehouses,approval_limit FROM memberships WHERE org=? AND actor=?`, r.Org, id).Scan(&name, &email, &role, &scope, &list, &limit); e != nil {
		return r, e
	}
	warehouses := append([]string{}, splitValues(list)...)
	active := 1
	switch o.command.Action {
	case "change-role":
		var e error
		if scope, e = o.checkRole(f["role"], f["scope"]); e != nil {
			return r, e
		}
		if f["role"] != role {
			// The limit and the warehouses belonged to the work the person leaves.
			role, warehouses = f["role"], []string{}
			limit, _ = checkLimit(role, "")
		}
	case "set-limit":
		if !contains(approvingRoles, role) {
			return r, invalid("limit", say("Only a role that approves has a limit.", "Bare en rolle som godkjenner, har en grense."))
		}
		var e error
		if limit, e = checkLimit(role, f["limit"]); e != nil {
			return r, e
		}
	case "set-warehouses":
		if role != "warehouse" {
			return r, invalid("warehouses", say("Only a warehouse worker has a list of warehouses.", "Bare en lagermedarbeider har en liste over lagre."))
		}
		var e error
		if warehouses, e = o.checkWarehouses(role, f["warehouses"]); e != nil {
			return r, e
		}
	case "revoke":
		active, r.Status = 0, "revoked"
		if _, e := o.db.Exec(`DELETE FROM klar_sessions WHERE user_id IN (SELECT rowid FROM memberships WHERE org=? AND actor=?)`, r.Org, id); e != nil {
			return r, e
		}
	case "restore":
		r.Status = "active"
	}
	if _, e := o.db.Exec(`UPDATE memberships SET role=?,scope=?,warehouses=?,approval_limit=?,active=? WHERE org=? AND actor=?`, role, scope, strings.Join(warehouses, ","), limit, active, r.Org, id); e != nil {
		return r, e
	}
	r.Title = name + " · " + role
	for k, v := range memberData(id, email, role, scope, limit, warehouses) {
		r.Data[k] = v
	}
	return r, o.save(&r)
}

// ---- reading ----------------------------------------------------------------------------------

type personRow struct {
	Row
	Actor      string   `json:"actor"`
	Name       string   `json:"name"`
	Email      string   `json:"email"`
	JobTitle   string   `json:"jobTitle"`
	Role       string   `json:"role"`
	Scope      string   `json:"scope"`
	ScopeTitle string   `json:"scopeTitle"`
	Approves   bool     `json:"approves"`
	Limit      *int64   `json:"limit"` // null: no limit (when the role approves)
	Warehouses []Option `json:"warehouses"`
	LastSeen   string   `json:"lastSeen"` // the last sign-in, or ""
}

// personRows adds what the membership table knows to the rows of the list.
func personRows(db DB, org string, items any) (any, error) {
	rows, _ := items.([]any)
	out := make([]any, 0, len(rows))
	for _, item := range rows {
		row, ok := item.(Row)
		if !ok {
			return items, nil
		}
		p := personRow{Row: row, Warehouses: []Option{}}
		var limit sql.NullInt64
		var list string
		e := db.QueryRow(`SELECT m.actor,m.name,m.email,m.title,m.role,m.scope,coalesce(s.title,''),m.approval_limit,m.warehouses,
coalesce((SELECT max(k.at) FROM klar_audit k WHERE k.user_id=m.rowid AND k.action='auth.login'),'')
FROM records r JOIN memberships m ON m.org=r.org AND m.actor=json_extract(r.data,'$.actor') LEFT JOIN records s ON s.id=m.scope AND s.org=m.org WHERE r.org=? AND r.id=?`, org, row.ID).
			Scan(&p.Actor, &p.Name, &p.Email, &p.JobTitle, &p.Role, &p.Scope, &p.ScopeTitle, &limit, &list, &p.LastSeen)
		if e != nil {
			return nil, e
		}
		p.Approves = contains(approvingRoles, p.Role)
		if limit.Valid && p.Approves {
			p.Limit = &limit.Int64
		}
		for _, id := range splitValues(list) {
			w := Option{Value: id, Label: id}
			_ = db.QueryRow(`SELECT title FROM records WHERE org=? AND id=?`, org, id).Scan(&w.Label)
			p.Warehouses = append(p.Warehouses, w)
		}
		out = append(out, p)
	}
	return out, nil
}

// peopleOptions answers P/people/options: what the forms choose from. An administrator reads the
// names of customers, suppliers and warehouses here and nothing else about them.
func (c *Ctx) peopleOptions() (any, error) {
	out := Object{"roles": memberRoles, "approving": approvingRoles}
	for _, kind := range []string{"customers", "suppliers", "warehouses"} {
		rows, e := c.db.Query(`SELECT id,title FROM records WHERE org=? AND kind=? ORDER BY title,id`, c.a.Org, kind)
		if e != nil {
			return nil, e
		}
		options, e := scanAll(rows, func(rows *sql.Rows) (any, error) {
			var o Option
			e := rows.Scan(&o.Value, &o.Label)
			return o, e
		})
		if e != nil {
			return nil, e
		}
		out[kind] = options
	}
	return out, nil
}

type permissionRow struct {
	Name  string   `json:"name"`
	Label string   `json:"label"`
	Kind  string   `json:"kind"` // the kind of record an action is for; "" for a right to a whole area
	Roles []string `json:"roles"`
}

// areaRights names the permissions that are not actions, in the order the matrix shows them.
var areaRights = []struct {
	name string
	text Text
}{
	{"sales.read", text("See customers, quotations and orders", "Se kunder, tilbud og ordrer")},
	{"supply.read", text("See suppliers, and purchases with their prices", "Se leverandører, og innkjøp med prisene")},
	{"replenishment.read", text("See replenishment and all offers", "Se etterfylling og alle tilbud")},
	{"stock.read", text("See stock and its ledger", "Se lager og lagerbevegelser")},
	{"delivery.read", text("See deliveries, projects and work", "Se leveringer, prosjekter og arbeid")},
	{"finance.read", text("See invoices, credits and payments", "Se fakturaer, kreditnotaer og betalinger")},
	{"quality.read", text("See returns and incidents", "Se returer og avvik")},
	{"margin.read", text("See the cost of products, and margins", "Se kost på produkter, og marginer")},
	{"reports.read", text("See reports", "Se rapporter")},
	{"export.csv", text("Export lists as CSV", "Eksportere lister som CSV")},
	{"workflow.edit", text("Edit workflows", "Redigere prosesser")},
	{"comments.write", text("Write in discussions", "Skrive i diskusjoner")},
	{"audit.read", text("See the audit log", "Se revisjonsloggen")},
	{"admin.people", text("Administer people", "Administrere personer")},
	{"admin.policies", text("Administer approval policies", "Administrere godkjenningsregler")},
	{"admin.integrations", text("Administer integrations and imports", "Administrere integrasjoner og import")},
}

// permissionMatrix answers P/permissions: every role and permission as the server enforces them.
// It is built from the same tables as `can`, so it cannot say anything else.
func (c *Ctx) permissionMatrix() (any, error) {
	language := c.s.languageOf(c.r, c.a)
	pick := func(t Text) string {
		if language == "nb" {
			return t.Nb
		}
		return t.En
	}
	list := []permissionRow{}
	add := func(name, label, kind string, held []string) {
		own := []string{}
		for _, role := range memberRoles {
			if contains(held, role) {
				own = append(own, role)
			}
		}
		list = append(list, permissionRow{name, label, kind, own})
	}
	for _, right := range areaRights {
		add(right.name, pick(right.text), "", handWritten[right.name])
	}
	seen := map[string]bool{}
	for _, kind := range resourceKinds {
		actions := []Action{}
		if create, ok := createAction(kind); ok {
			actions = append(actions, create)
		}
		for _, a := range append(actions, actionCatalog(kind)...) {
			name := kind + "." + a.ID
			if held, known := permissions[name]; known && !seen[name] {
				seen[name] = true
				add(name, a.inLanguage(language).Label, kind, held)
			}
		}
	}
	// What is left is a command of a page and not of the catalogue (purchases.create).
	rest := []string{}
	for name := range permissions {
		if !seen[name] {
			rest = append(rest, name)
		}
	}
	sort.Strings(rest)
	for _, name := range rest {
		kind, _, _ := strings.Cut(name, ".")
		add(name, pick(text("Create from replenishment", "Opprette fra etterfylling")), kind, permissions[name])
	}
	return Object{"roles": memberRoles, "permissions": list}, nil
}
