package main

import "strconv"

// GET /api/changes?since=<audit id> (COMMON 1.17): the newest audit id, the entities written since
// that id (the caller's own writes left out: the client knows them), the caller's unread count (one per issue) and how many issues wait for triage in their projects. One indexed query on klar_audit(at, id)'s
// primary key, so the client can ask every ten seconds.
func (s *Server) changes(c *Ctx) (any, error) {
	since := int64(0)
	if v := c.Param("since"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n < 0 {
			return nil, c.Invalid("since", "since is an audit id.", "since er en revisjons-id.")
		}
		since = n
	}
	var latest int64
	if err := c.DB.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&latest); err != nil {
		return nil, err
	}
	entities := []string{}
	if latest > since {
		rows, err := c.DB.Query(`SELECT DISTINCT entity FROM klar_audit WHERE id>? AND entity<>'' AND user_id IS NOT ? ORDER BY entity`, since, c.User.ID)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var e string
			if err = rows.Scan(&e); err != nil {
				return nil, err
			}
			entities = append(entities, e)
		}
		if err = rows.Err(); err != nil {
			return nil, err
		}
	}
	untriaged, err := untriagedCount(c)
	if err != nil {
		return nil, err
	}
	return map[string]any{"untriaged": untriaged, "latest": latest, "entities": entities, "unread": unreadItems(c.DB, c.User.ID)}, nil
}
