package main

import (
	"database/sql"
	"strconv"
	"strings"
)

// searchHit is one result. For a message, ID is the message and TicketID the ticket it
// belongs to; Title is the ticket's subject and Hint the matching passage.
type searchHit struct {
	Kind     string `json:"kind"`
	ID       int64  `json:"id"`
	TicketID int64  `json:"ticketId,omitempty"`
	Title    string `json:"title"`
	Hint     string `json:"hint"`
}

const (
	paletteLimit = 10
	searchPage   = 20
)

var searchKinds = []string{"ticket", "message", "customer", "organisation", "article"}

// ftsQuery passes the text to FTS5 as one quoted string, with every quote doubled, so
// operators and column filters in the text are only words.
func ftsQuery(q string) string {
	return `"` + strings.ReplaceAll(q, `"`, `""`) + `"`
}

// searchSource says how one kind is found: the FROM and WHERE of both the page and its
// count, the columns, and the order.
type searchSource struct {
	from, cols, order string
	args              []any
}

func searchSources(c *Ctx, q string) map[string]searchSource {
	vis := c.visibleTickets()
	p := likePattern(q)
	ticketWhere := `t.subject LIKE ? ESCAPE '\'`
	ticketArgs := []any{p}
	if strings.HasPrefix(q, "#") {
		if n, err := strconv.ParseInt(strings.TrimPrefix(q, "#"), 10, 64); err == nil {
			ticketWhere, ticketArgs = `t.id=?`, []any{n}
		}
	}
	return map[string]searchSource{
		"ticket": {
			from: `tickets t WHERE ` + ticketWhere + ` AND ` + vis,
			cols: `t.id, 0, t.subject, t.status`, order: `t.id DESC`, args: ticketArgs,
		},
		"message": {
			from: `messages_fts f JOIN messages m ON m.id=f.rowid JOIN tickets t ON t.id=m.ticket_id WHERE messages_fts MATCH ? AND ` + vis,
			cols: `m.id, m.ticket_id, t.subject, snippet(messages_fts, 0, '', '', '...', 14)`, order: `rank, m.id DESC`, args: []any{ftsQuery(q)},
		},
		"customer": {
			from: `customers cu WHERE (cu.name LIKE ? ESCAPE '\' OR cu.email LIKE ? ESCAPE '\')`,
			cols: `cu.id, 0, cu.name, cu.email`, order: `cu.name, cu.id`, args: []any{p, p},
		},
		"article": {
			from: `kb_articles ka WHERE (ka.title LIKE ? ESCAPE '\' OR ka.keywords LIKE ? ESCAPE '\' OR ka.body LIKE ? ESCAPE '\') AND ` + c.visibleArticles("ka"),
			cols: `ka.id, 0, ka.title, ` + excerptSQL("ka.body", 120), order: `ka.title COLLATE NOCASE, ka.id`, args: []any{p, p, p},
		},
		"organisation": {
			from: `organisations o WHERE o.name LIKE ? ESCAPE '\'`,
			cols: `o.id, 0, o.name, o.plan`, order: `o.name, o.id`, args: []any{p},
		},
	}
}

func (s searchSource) run(db DB, kind string, limit, offset int) ([]searchHit, error) {
	rows, err := db.Query(`SELECT `+s.cols+` FROM `+s.from+` ORDER BY `+s.order+` LIMIT ? OFFSET ?`, append(append([]any{}, s.args...), limit, offset)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	hits := []searchHit{}
	for rows.Next() {
		h := searchHit{Kind: kind}
		if err = rows.Scan(&h.ID, &h.TicketID, &h.Title, &h.Hint); err != nil {
			return nil, err
		}
		if kind == "article" {
			h.Hint = excerpt(h.Hint, 120)
		}
		hits = append(hits, h)
	}
	return hits, rows.Err()
}

// search answers the palette (no kind: up to ten hits of each kind, tickets by number or
// subject, messages through FTS5) and the results page (one kind, paged, with a total).
func search(c *Ctx) (any, error) {
	q := c.Param("q")
	kind := c.Param("kind")
	if kind != "" && !contains(searchKinds, kind) {
		return nil, c.Invalid("kind", "Use ticket, message, customer or organisation.", "Bruk ticket, message, customer eller organisation.")
	}
	page := 1
	if v := c.Param("page"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 {
			return nil, c.Invalid("page", "Use a number from 1.", "Bruk et tall fra 1.")
		}
		page = n
	}
	if length(q) < 2 {
		return map[string]any{"items": []searchHit{}, "total": 0, "page": page, "pageSize": searchPage}, nil
	}
	sources := searchSources(c, q)
	if kind != "" {
		src := sources[kind]
		var total int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM `+src.from, src.args...).Scan(&total); err != nil && err != sql.ErrNoRows {
			return nil, err
		}
		hits, err := src.run(c.DB, kind, searchPage, (page-1)*searchPage)
		if err != nil {
			return nil, err
		}
		return map[string]any{"items": hits, "total": total, "page": page, "pageSize": searchPage}, nil
	}
	all := []searchHit{}
	for _, k := range searchKinds {
		hits, err := sources[k].run(c.DB, k, paletteLimit, 0)
		if err != nil {
			return nil, err
		}
		all = append(all, hits...)
	}
	return map[string]any{"items": all, "total": len(all), "page": 1, "pageSize": paletteLimit}, nil
}
