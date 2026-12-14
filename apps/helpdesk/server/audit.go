package main

import (
	"database/sql"
	"strconv"
	"strings"
)

// audit records a write. Every handler that changes data calls it in the same transaction.
func (c *Ctx) audit(action, entity string, id int64, detail string) error {
	var actor sql.NullInt64
	name := "system"
	if c.user != nil {
		actor, name = sql.NullInt64{Int64: c.user.ID, Valid: true}, c.user.Name
	}
	_, err := c.db.Exec(`INSERT INTO audit(at,actor_id,actor_name,action,entity,entity_id,detail) VALUES(?,?,?,?,?,?,?)`,
		c.now.Format(timeLayout), actor, name, action, entity, id, detail)
	return err
}

type AuditEntry struct {
	ID       int64  `json:"id"`
	At       string `json:"at"`
	ActorID  *int64 `json:"actorId"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	Entity   string `json:"entity"`
	EntityID int64  `json:"entityId"`
	Detail   string `json:"detail"`
}

var auditSorts = map[string]string{"id": "a.id", "at": "a.at", "actor": "a.actor_name COLLATE NOCASE", "action": "a.action", "entity": "a.entity"}

func listAudit(c *Ctx) (any, error) {
	var where []string
	var args []any
	if v := c.query("q"); v != "" {
		where = append(where, `(a.detail LIKE ? ESCAPE '\' OR a.actor_name LIKE ? ESCAPE '\' OR a.action LIKE ? ESCAPE '\')`)
		args = append(args, likePattern(v), likePattern(v), likePattern(v))
	}
	if v := c.query("entity"); v != "" {
		where = append(where, "a.entity=?")
		args = append(args, v)
	}
	if v := c.query("action"); v != "" {
		where = append(where, "a.action=?")
		args = append(args, v)
	}
	if v := c.query("actor"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return nil, oneInvalid("actor", "Actor must be a user id.")
		}
		where = append(where, "a.actor_id=?")
		args = append(args, n)
	}
	page, size, order, err := c.paging(auditSorts, "at", "desc")
	if err != nil {
		return nil, err
	}
	clause := ""
	if len(where) > 0 {
		clause = " WHERE " + strings.Join(where, " AND ")
	}
	var total int
	if err = c.db.QueryRow(`SELECT COUNT(*) FROM audit a`+clause, args...).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT a.id,a.at,a.actor_id,a.actor_name,a.action,a.entity,a.entity_id,a.detail FROM audit a`+clause+order+" LIMIT ? OFFSET ?", append(args, size, (page-1)*size)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []AuditEntry{}
	for rows.Next() {
		var e AuditEntry
		var actor sql.NullInt64
		if err = rows.Scan(&e.ID, &e.At, &actor, &e.Actor, &e.Action, &e.Entity, &e.EntityID, &e.Detail); err != nil {
			return nil, err
		}
		if actor.Valid {
			e.ActorID = &actor.Int64
		}
		items = append(items, e)
	}
	return Page[AuditEntry]{Items: items, Total: total, Page: page, Size: size}, rows.Err()
}
