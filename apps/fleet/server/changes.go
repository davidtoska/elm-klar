package main

import "strconv"

// changes is GET /api/changes?since=<audit id> (COMMON 1.17): the newest audit id, the entities
// that changed after `since`, the server's clock, and how many of the caller's notifications are
// unread and which is the newest. The client asks every ten seconds, refreshes the pages that show a
// named entity, and asks for the inbox when it shows anything else than these two numbers.
func (s *Server) changes(c *Ctx) (any, error) {
	var latest int64
	if err := c.db.QueryRow("SELECT COALESCE(MAX(id),0) FROM klar_audit").Scan(&latest); err != nil {
		return nil, err
	}
	unread, newest, err := c.Unread()
	if err != nil {
		return nil, err
	}
	out := map[string]any{"latest": latest, "now": c.now().UnixMilli(), "unread": unread, "newestNotification": newest}
	entities := []string{}
	out["entities"] = entities
	raw := c.Param("since")
	if raw == "" {
		return out, nil
	}
	since, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || since < 0 {
		return nil, fieldProblem("since", "Since must be an audit id.", "Since må være en revisjons-id.")
	}
	if since >= latest {
		return out, nil
	}
	rows, err := c.db.Query("SELECT DISTINCT entity FROM klar_audit WHERE id>? AND entity<>'' ORDER BY entity", since)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var e string
		if err := rows.Scan(&e); err != nil {
			return nil, err
		}
		entities = append(entities, e)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	out["entities"] = entities
	return out, nil
}
