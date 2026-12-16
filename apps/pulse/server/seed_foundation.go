package main

import (
	"database/sql"
	"encoding/json"
	"math/rand/v2"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type seedTeam struct{ key, name, color string }

var seedTeams = []seedTeam{
	{"storefront", "Storefront", "#2563eb"}, {"checkout", "Checkout", "#0d9488"}, {"payments", "Payments", "#7c3aed"},
	{"fulfilment", "Fulfilment", "#d97706"}, {"platform", "Platform", "#475569"}, {"data", "Data", "#db2777"},
}

type seedUser struct {
	name, role, title string
	teams             []string // team keys; a "*" suffix marks the lead
	password          string   // only the six demo users have one
	inactive          bool
	zone              string
}

// The first 16 are the small seed; all 18 start the full one. Order is id order.
var seedUsers = []seedUser{
	{name: "System", role: roleViewer, title: "Automation", inactive: true},
	{name: "Ingrid Solberg", role: roleAdmin, title: "Head of Platform", teams: []string{"platform*"}, password: "pulse-admin-1"},
	{name: "Marcus Lindqvist", role: roleLead, title: "Payments engineering lead", teams: []string{"payments*"}, password: "pulse-lead-1"},
	{name: "Aisha Rahman", role: roleEngineer, title: "Senior engineer", teams: []string{"payments"}, password: "pulse-engineer-1"},
	{name: "Jonas Økland", role: roleEngineer, title: "Site reliability engineer", teams: []string{"payments", "platform"}, password: "pulse-engineer-1"},
	{name: "Emma Nygård", role: roleComms, title: "Support", password: "pulse-comms-1"},
	{name: "Thomas Berg", role: roleViewer, title: "Finance", password: "pulse-viewer-1"},
	{name: "Siobhán O'Neill", role: roleEngineer, title: "Engineer", teams: []string{"checkout"}, zone: "Europe/London"},
	{name: "Henrik Dahl", role: roleEngineer, title: "Engineer", teams: []string{"storefront"}, inactive: true},
	{name: "Kristin Aas", role: roleAdmin, title: "Platform administrator", teams: []string{"platform"}},
	{name: "Lars Haugen", role: roleLead, title: "Storefront engineering lead", teams: []string{"storefront*"}},
	{name: "Nina Bakken", role: roleLead, title: "Checkout engineering lead", teams: []string{"checkout*"}},
	{name: "Camilla Roth", role: roleComms, title: "Customer communications"},
	{name: "", role: roleViewer, title: "Product analyst"},                 // the 120-character name, built in longName
	{name: "Mari Eide", role: roleEngineer, teams: []string{"fulfilment"}}, // every optional field empty
	{name: "Pernille Vik", role: roleLead, title: "Fulfilment engineering lead", teams: []string{"fulfilment*"}},
	{name: "Yusuf Demir", role: roleLead, title: "Data engineering lead", teams: []string{"data*"}},
	{name: "Sander Moe", role: roleEngineer, title: "Data engineer", teams: []string{"data"}},
}

var firstNames = []string{"Anders", "Astrid", "Bjørn", "Camilla", "Daniel", "Eirik", "Elin", "Fredrik", "Greta", "Håkon", "Ida", "Jakob", "Karoline", "Leif", "Mina", "Nora", "Oskar", "Petter", "Ragnhild", "Silje", "Tobias", "Ulrik", "Vilde", "Amir", "Chloé", "Diego", "Fatima", "Hannah", "Ivan", "Julia", "Kenji", "Lucia", "Mateo", "Nadia", "Priya", "Rafael", "Sven", "Tariq", "Wei", "Zofia"}
var lastNames = []string{"Andersen", "Bakke", "Berge", "Dahl", "Eriksen", "Fjeld", "Gran", "Halvorsen", "Isaksen", "Jensen", "Knutsen", "Larsen", "Moen", "Nilsen", "Olsen", "Pettersen", "Rønning", "Strand", "Thorsen", "Ulriksen", "Vold", "Wang", "Aydin", "Costa", "Ferreira", "Kowalski", "Mehta", "Nakamura", "Okafor", "Silva"}

// longName is the edge case of a 120-character name.
func longName() string {
	s := "Olav "
	for len([]rune(s)) < 120 {
		s += "Fjeld-Andersen-"
	}
	return string([]rune(s)[:120])
}

func asciiFold(s string) string {
	return strings.NewReplacer("æ", "ae", "ø", "o", "å", "a", "Æ", "ae", "Ø", "o", "Å", "a", "é", "e", "á", "a", "ó", "o", "'", "", " ", ".", "ö", "o").Replace(strings.ToLower(s))
}

func seedFoundation(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	teamIDs := map[string]int64{}
	for i, t := range seedTeams {
		if _, err := tx.Exec(`INSERT INTO teams(id,key,name,color_hex) VALUES(?,?,?,?)`, i+1, t.key, t.name, t.color); err != nil {
			return err
		}
		teamIDs[t.key] = int64(i + 1)
	}
	users := append([]seedUser{}, seedUsers...)
	users[13].name = longName()
	if size.users < len(users) {
		users = users[:size.users]
	}
	used := map[string]bool{}
	for len(users) < size.users {
		var u seedUser
		for {
			u.name = firstNames[rng.IntN(len(firstNames))] + " " + lastNames[rng.IntN(len(lastNames))]
			if !used[u.name] {
				break
			}
		}
		used[u.name] = true
		switch r := rng.IntN(100); {
		case r < 8:
			u.role, u.title = roleViewer, "Analyst"
		case r < 14:
			u.role, u.title = roleComms, "Support"
		default:
			u.role, u.title = roleEngineer, "Engineer"
			u.teams = []string{seedTeams[rng.IntN(len(seedTeams))].key}
		}
		if rng.IntN(10) == 0 {
			u.zone = "Europe/Stockholm"
		}
		users = append(users, u)
	}
	for i, u := range users {
		id := int64(i + 1)
		email := asciiFold(u.name) + "@brygga.example"
		if i == 0 {
			email = "system@brygga.example"
		}
		if u.role == roleViewer && u.title == "Product analyst" {
			email = "olav.fjeld@brygga.example"
		}
		zone := u.zone
		if zone == "" {
			zone = "Europe/Oslo"
		}
		hash := ""
		if u.password != "" {
			rng.Uint64() // the salt is klar's now; the stream stays what it was, so no other seed row changes
			rng.Uint64()
			hash = klar.HashPassword(u.password)
		}
		created := now.AddDate(0, 0, -(30 + rng.IntN(700)))
		if _, err := tx.Exec(`INSERT INTO users(id,email,name,role,title,time_zone,active,password_hash,created_at) VALUES(?,?,?,?,?,?,?,?,?)`,
			id, email, u.name, u.role, u.title, zone, !u.inactive, hash, stamp(created)); err != nil {
			return err
		}
		for _, t := range u.teams {
			key, lead := strings.TrimSuffix(t, "*"), strings.HasSuffix(t, "*")
			if _, err := tx.Exec(`INSERT INTO team_members(team_id,user_id,is_lead) VALUES(?,?,?)`, teamIDs[key], id, lead); err != nil {
				return err
			}
		}
		if u.password != "" {
			if _, err := tx.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?)`, id, `{"locale":"en","mode":"light","density":"compact"}`); err != nil {
				return err
			}
		}
	}
	return seedSharedViews(tx, now)
}

func cond(field, operator string, values ...string) map[string]any {
	return map[string]any{"type": "condition", "field": field, "operator": operator, "values": values}
}

func allOf(conds ...map[string]any) map[string]any {
	children := make([]any, len(conds))
	for i, c := range conds {
		children[i] = c
	}
	return map[string]any{"type": "group", "combinator": "all", "not": false, "children": children}
}

func sharedView(key, name, note string, rule map[string]any) map[string]any {
	return map[string]any{"v": 1, "key": key, "name": name, "note": note, "rule": rule, "isShared": true, "isLocked": true, "isDefault": false}
}

// seedSharedViews writes the two locked views of each list; every person sees them first.
func seedSharedViews(tx *sql.Tx, now time.Time) error {
	lists := map[string][]map[string]any{
		"incidents": {
			sharedView("shared-open", "Open incidents", "Not resolved yet.", allOf(cond("status", "anyOf", "triggered", "acknowledged", "mitigated"))),
			sharedView("shared-severe", "Severe (SEV1-2)", "The incidents that wake people.", allOf(cond("severity", "anyOf", "sev1", "sev2"))),
		},
		"logs": {
			sharedView("shared-errors", "Errors and fatal", "Levels error and fatal.", allOf(cond("level", "anyOf", "error", "fatal"))),
			sharedView("shared-payments", "Payments warnings", "Warnings and worse from payments.", allOf(cond("service", "is", "payments"), cond("level", "anyOf", "warn", "error", "fatal"))),
		},
		"deploys": {
			sharedView("shared-rolled-back", "Rolled back", "Deploys that were reverted.", allOf(cond("status", "is", "rolled_back"))),
			sharedView("shared-payments", "Payments deploys", "Everything shipped to payments.", allOf(cond("service", "is", "payments"))),
		},
	}
	for list, views := range lists {
		raw, err := json.Marshal(views)
		if err != nil {
			return err
		}
		if _, err = tx.Exec(`INSERT INTO saved_views(user_id,list,json,updated_at) VALUES(NULL,?,?,?)`, list, string(raw), stamp(now)); err != nil {
			return err
		}
	}
	return nil
}
