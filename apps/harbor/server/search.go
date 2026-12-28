package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"unicode/utf8"
)

// The search over every record kind a person may read (SPEC, screen 32), and the saved views of the
// lists. A search answers up to eight hits a kind; a hit is counted by the kind's own list, so scope
// and area permissions are the ones of the list pages.

// searchKinds are the kinds in the order the palette shows them.
var searchKinds = []string{"customers", "requests", "quotations", "orders", "purchases", "suppliers", "products", "shipments", "invoices", "returns"}

const searchHits = 8

type searchHit struct {
	Kind   string `json:"kind"`
	ID     string `json:"id"`
	Number string `json:"number"`
	Title  string `json:"title"`
	Status string `json:"status"`
}

type searchGroup struct {
	Kind  string      `json:"kind"`
	Total int         `json:"total"`
	Items []searchHit `json:"items"`
}

func (c *Ctx) mayRead(kind string) bool {
	permission := readPermission(kind)
	return permission == "" || can(c.a, permission)
}

// search answers GET P/search?q=: at least two characters. With `kind` and `id` it answers the one
// record, for the palette's list of recent ones.
func (c *Ctx) search() (any, error) {
	v := c.kc.R.URL.Query()
	groups := []searchGroup{}
	if id := v.Get("id"); id != "" {
		kind := v.Get("kind")
		if !contains(resourceKinds, kind) {
			return nil, invalid("kind", say("Choose a supported resource family.", "Velg en type som støttes."))
		}
		if !c.mayRead(kind) {
			return Object{"query": "", "groups": groups}, nil
		}
		l := recordList(c.a, kind)
		l.Where("id=?", id)
		g, e := c.hits(kind, l, "")
		if e == nil && g.Total > 0 {
			groups = append(groups, g)
		}
		return Object{"query": "", "groups": groups}, e
	}
	q := strings.TrimSpace(v.Get("q"))
	if utf8.RuneCountInString(q) > 100 {
		return nil, invalid("q", say("Search for at most 100 characters.", "Søk med høyst 100 tegn."))
	}
	if utf8.RuneCountInString(q) >= 2 {
		for _, kind := range searchKinds {
			if !c.mayRead(kind) {
				continue
			}
			l := recordList(c.a, kind)
			l.Search(q, recordSearch...)
			g, e := c.hits(kind, l, q)
			if e != nil {
				return nil, e
			}
			if g.Total > 0 {
				groups = append(groups, g)
			}
		}
	}
	return Object{"query": q, "groups": groups}, nil
}

// hits are the first rows of a list: an exact number first, then a title that begins with the
// text, then the newest.
func (c *Ctx) hits(kind string, l *List, q string) (searchGroup, error) {
	g := searchGroup{Kind: kind, Items: []searchHit{}}
	args := append(append([]any{}, l.args...), q, strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)+"%", searchHits)
	rows, e := c.s.store.db.Query(`SELECT kind,id,number,title,status,count(*) OVER () FROM `+l.From+l.whereSQL()+` ORDER BY number=? COLLATE NOCASE DESC, title LIKE ? ESCAPE '\' DESC, created DESC, id LIMIT ?`, args...)
	if e != nil {
		return g, e
	}
	defer rows.Close()
	for rows.Next() {
		var h searchHit
		if e = rows.Scan(&h.Kind, &h.ID, &h.Number, &h.Title, &h.Status, &g.Total); e != nil {
			return g, e
		}
		g.Items = append(g.Items, h)
	}
	return g, rows.Err()
}

// ---- saved views ---------------------------------------------------------------------------------

// viewLists are the lists that keep saved views, with the read permission of each.
var viewLists = map[string]string{"quotations": "sales.read", "orders": "sales.read", "invoices": "finance.read", "stock-levels": "stock.read"}

// sharedView is a view the whole organisation has: its name in both languages and the list
// parameters it sets. The seed writes them; nobody can change one in the application.
type sharedView struct {
	Key    string            `json:"key"`
	EN     string            `json:"en"`
	NB     string            `json:"nb"`
	Params map[string]string `json:"params"`
}

var seededViews = map[string][]sharedView{
	"quotations": {
		{"mine-draft", "My drafts", "Mine utkast", map[string]string{"quick": "mine-draft"}},
		{"in-review", "Waiting for approval", "Venter på godkjenning", map[string]string{"quick": "review"}},
		{"expiring", "Expiring this week", "Utløper denne uken", map[string]string{"quick": "expiring"}},
		{"lost", "Lost", "Tapte tilbud", map[string]string{"quick": "lost"}},
	},
	"orders": {
		{"at-risk", "Orders at risk", "Ordrer i fare", map[string]string{"quick": "at-risk"}},
		{"late", "Late orders", "Forsinkede ordrer", map[string]string{"quick": "late"}},
		{"shortage", "Shortages", "Mangler", map[string]string{"quick": "shortage"}},
	},
	"invoices": {
		{"overdue", "Overdue from customers", "Forfalt hos kunder", map[string]string{"direction": "customer", "overdue": "true"}},
		{"to-match", "Supplier invoices to match", "Leverandørfakturaer å avstemme", map[string]string{"direction": "supplier", "status": "issued"}},
	},
	"stock-levels": {
		{"below", "Below reorder point", "Under bestillingspunkt", map[string]string{"below": "true"}},
		{"held", "On quality hold", "På kvalitetssperre", map[string]string{"held": "true"}},
	},
}

// storedViews is what one person keeps for a list: the views as the client encodes them, and the
// name of the default view, which can be a shared one.
type storedViews struct {
	Views   []json.RawMessage `json:"views"`
	Default string            `json:"default"`
}

func (c *Ctx) viewList() (string, error) {
	list := c.kc.R.PathValue("list")
	permission, ok := viewLists[list]
	if !ok {
		return "", fail(404, "notFound", say("This list keeps no saved views.", "Denne listen har ingen lagrede visninger."))
	}
	if !can(c.a, permission) {
		return "", forbidden(permission)
	}
	return list, nil
}

// getViews answers GET P/views/{list}: the shared views and the person's own.
func (c *Ctx) getViews() (any, error) {
	list, e := c.viewList()
	if e != nil {
		return nil, e
	}
	return readViews(c.s.store.db, c.a, list)
}

func readViews(db DB, a Actor, list string) (any, error) {
	shared, own := []sharedView{}, storedViews{Views: []json.RawMessage{}}
	for actor, into := range map[string]any{"": &shared, a.ID: &own} {
		var text string
		e := db.QueryRow(`SELECT json FROM saved_views WHERE org=? AND actor=? AND list=?`, a.Org, actor, list).Scan(&text)
		if e == sql.ErrNoRows {
			continue
		}
		if e == nil {
			e = json.Unmarshal([]byte(text), into)
		}
		if e != nil {
			return nil, e
		}
	}
	return Object{"shared": shared, "views": own.Views, "default": own.Default}, nil
}

// putViews answers PUT P/views/{list}: it replaces the person's own views.
func (c *Ctx) putViews() (any, error) {
	list, e := c.viewList()
	if e != nil {
		return nil, e
	}
	var input storedViews
	if e = c.decode(&input); e != nil {
		return nil, e
	}
	if len(input.Views) > 50 {
		return nil, invalid("views", say("Keep at most 50 views of a list.", "Behold høyst 50 visninger av en liste."))
	}
	names := map[string]bool{}
	for _, raw := range input.Views {
		var view struct {
			Name string `json:"name"`
		}
		if json.Unmarshal(raw, &view) != nil || strings.TrimSpace(view.Name) == "" || utf8.RuneCountInString(view.Name) > 80 {
			return nil, invalid("views", say("A view needs a name of at most 80 characters.", "En visning trenger et navn på høyst 80 tegn."))
		}
		if names[strings.ToLower(view.Name)] {
			return nil, invalid("views", say("Two views have the same name.", "To visninger har samme navn."))
		}
		names[strings.ToLower(view.Name)] = true
	}
	if input.Views == nil {
		input.Views = []json.RawMessage{}
	}
	text := encoded(input)
	if len(text) > 64*1024 {
		return nil, invalid("views", say("The views are too large to keep.", "Visningene er for store til å lagres."))
	}
	if e = c.quietWhenKept(`SELECT count(*) FROM saved_views WHERE org=? AND actor=? AND list=? AND json=?`, c.a.Org, c.a.ID, list, text); e != nil {
		return nil, e
	}
	if _, e = c.db.Exec(`INSERT INTO saved_views(org,actor,list,json) VALUES(?,?,?,?) ON CONFLICT(org,actor,list) DO UPDATE SET json=excluded.json`, c.a.Org, c.a.ID, list, text); e != nil {
		return nil, e
	}
	return readViews(c.db, c.a, list)
}

// views writes the organisation's shared views.
func (g *gen) views() {
	for _, list := range []string{"quotations", "orders", "invoices", "stock-levels"} {
		g.exec(`INSERT INTO saved_views(org,actor,list,json) VALUES(?,'',?,?)`, g.org, list, encoded(seededViews[list]))
	}
}
