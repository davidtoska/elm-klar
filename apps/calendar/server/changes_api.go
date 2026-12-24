package main

// GET api/changes?since=<audit id>: what kinds of records changed after that point, for the pages
// that refresh themselves (COMMON 1.17). It tells names of kinds, never what changed, and the
// caller's own number of unread notifications.

import "strconv"

// changesSpan is how far back the answer looks; who asks from longer ago refreshes everything.
const changesSpan = 5000

func init() {
	r := route{kindRead, "GET", "/api/changes", permSignedIn, changesRoute}
	if err := validateRoute(r); err != nil {
		panic(err)
	}
	baseRoutes = append(baseRoutes, r)
}

func changesRoute(c *Ctx) (any, error) {
	since := int64(-1)
	if raw := c.r.URL.Query().Get("since"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 0 {
			return nil, fieldProblem(c, map[string]string{"since": c.say("fieldInvalid")})
		}
		since = n
	}
	var latest int64
	if err := c.tx.QueryRow("SELECT COALESCE(MAX(id),0) FROM audit_log").Scan(&latest); err != nil {
		return nil, err
	}
	entities := []string{}
	if since >= 0 && since < latest {
		rows, err := c.tx.Query("SELECT DISTINCT entity FROM audit_log WHERE id>? ORDER BY entity", max(since, latest-changesSpan))
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var entity string
			if err = rows.Scan(&entity); err != nil {
				return nil, err
			}
			// The Google-shaped routes write their rows as "calendar": an event of it changed.
			if entity == "calendar" {
				entity = "event"
			}
			if entity != "" && !contains(entities, entity) {
				entities = append(entities, entity)
			}
		}
		if err = rows.Err(); err != nil {
			return nil, err
		}
	}
	unread := 0
	err := c.tx.QueryRow("SELECT COUNT(*) FROM notifications WHERE recipient=? AND seen=0", c.user.Email).Scan(&unread)
	return object{"latest": latest, "entities": entities, "unread": unread}, err
}
