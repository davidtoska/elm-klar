package main

// GET api/notifications and POST api/notifications/read: the caller's own notifications, newest
// first, as a code with its data (the client writes the sentence in the person's language).

import (
	"database/sql"
	"encoding/json"
	"time"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/notifications", permSignedIn, notificationsRoute},
		{kindWrite, "POST", "/api/notifications/read", permSignedIn, readNotificationsRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

func notificationsRoute(c *Ctx) (any, error) {
	l := &listSpec{columns: "n.id,n.code,n.message,n.created,n.seen,n.entity,n.entity_id,n.occurrence_start,n.data,n.share_id", from: "notifications n", pk: "n.id",
		sorts: map[string]string{"created": "n.created"}, defaultSort: "created", defaultDir: "desc",
		filters: map[string]filterSpec{"code": {column: "n.code"}, "seen": {column: "n.seen", allowed: []string{"0", "1"}}}}
	l.and("n.recipient=?", c.user.Email)
	page, err := c.paged(l, func(rows *sql.Rows) (any, error) {
		var id, code, message, created, entity, entityID, data, share string
		var seen, start int64
		if err := rows.Scan(&id, &code, &message, &created, &seen, &entity, &entityID, &start, &data, &share); err != nil {
			return nil, err
		}
		at, _ := time.Parse(time.RFC3339, created)
		details := object{}
		_ = json.Unmarshal([]byte(data), &details)
		return object{"id": id, "code": code, "message": legacyText(c.lang, message), "atMs": max(0, at.UnixMilli()), "unread": seen == 0,
			"entity": entity, "entityId": entityID, "startMs": start * 1000, "data": details, "shareId": share}, nil
	})
	if err != nil {
		return nil, err
	}
	unread := 0
	err = c.tx.QueryRow("SELECT COUNT(*) FROM notifications WHERE recipient=? AND seen=0", c.user.Email).Scan(&unread)
	return object{"items": page.Items, "total": page.Total, "page": page.Page, "pageSize": page.PageSize, "unread": unread}, err
}

func readNotificationsRoute(c *Ctx) (any, error) {
	var in struct {
		IDs []string `json:"ids"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if len(in.IDs) == 0 || len(in.IDs) > 200 {
		return nil, fieldProblem(c, map[string]string{"ids": c.say("fieldInvalid")})
	}
	args := []any{c.user.Email}
	for _, id := range in.IDs {
		args = append(args, id)
	}
	// Somebody else's id changes nothing and is not told apart from one already read.
	done, err := c.tx.Exec("UPDATE notifications SET seen=1 WHERE recipient=? AND seen=0 AND id IN ("+placeholders(len(in.IDs))+")", args...)
	if err != nil {
		return nil, err
	}
	if n, err := done.RowsAffected(); err != nil {
		return nil, err
	} else if n == 0 {
		c.unchanged()
	}
	unread := 0
	err = c.tx.QueryRow("SELECT COUNT(*) FROM notifications WHERE recipient=? AND seen=0", c.user.Email).Scan(&unread)
	return object{"unread": unread}, err
}
