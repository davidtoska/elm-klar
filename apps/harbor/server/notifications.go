package main

import (
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Notifications (H21) are records of the kind `notifications`: one per event for the person who owns
// the record it is about, or who has to decide on it. Reading one is the ordinary command `read`, for the recipient only.

// ownerOf is the person a record belongs to: its own owner, else that of the record it belongs to,
// else the customer's account manager.
func ownerOf(db DB, r Record) string {
	owner := firstNonEmpty(str(r.Data, "owner"), str(r.Data, "requestedBy"), str(r.Data, "preparer"))
	if owner == "" && r.Parent != "" {
		if parent, e := getRecord(db, r.Org, r.Parent); e == nil {
			owner = firstNonEmpty(str(parent.Data, "owner"), str(parent.Data, "requestedBy"))
		}
	}
	if owner == "" && r.Customer != "" {
		if customer, e := getRecord(db, r.Org, r.Customer); e == nil {
			owner = str(customer.Data, "accountManager")
		}
	}
	return owner
}

// notifyOwner tells the owner of a record what happened to it.
func notifyOwner(db DB, command string, r Record, title Text) error {
	return notifyPerson(db, command, r, ownerOf(db, r), title)
}

// notifyPerson tells one person about a record; nobody is told when the person has left.
func notifyPerson(db DB, command string, r Record, owner string, title Text) error {
	if owner == "" {
		return nil
	}
	var known int
	if e := db.QueryRow(`SELECT count(*) FROM memberships WHERE org=? AND actor=? AND active=1`, r.Org, owner).Scan(&known); e != nil || known == 0 {
		return e
	}
	o := Operation{db, Actor{ID: systemActor, Name: "System", Role: systemActor, Org: r.Org}, Command{ID: command, Action: "notify"}, map[pair]bool{}}
	_, e := o.add("notifications", title.En, "unread", r.ID, "", "", Object{"owner": owner, "titleNb": title.Nb, "targetKind": r.Kind, "at": now()})
	return e
}

type notificationRow struct {
	ID         string `json:"id"`
	Title      string `json:"title"`
	Unread     bool   `json:"unread"`
	Revision   int    `json:"revision"`
	At         string `json:"at"`
	TargetKind string `json:"targetKind"`
	Target     string `json:"target"`
}

// myNotifications answers the bell: the unread number and the newest 30, for the person alone.
func (c *Ctx) myNotifications() (any, error) {
	nb := c.s.languageOf(c.r, c.a) == "nb"
	const mine = ` FROM records n LEFT JOIN records t ON t.id=n.parent AND t.org=n.org WHERE n.org=? AND n.kind='notifications' AND n.owner=?`
	var unread int
	if e := c.db.QueryRow(`SELECT count(*)`+mine+` AND n.status='unread'`, c.a.Org, c.a.ID).Scan(&unread); e != nil {
		return nil, e
	}
	rows, e := c.db.Query(`SELECT n.id,n.title,COALESCE(json_extract(n.data,'$.titleNb'),''),n.status,n.revision,COALESCE(json_extract(n.data,'$.at'),n.updated),COALESCE(t.kind,''),n.parent`+mine+` ORDER BY COALESCE(json_extract(n.data,'$.at'),n.updated) DESC,n.id LIMIT 30`, c.a.Org, c.a.ID)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	items := []notificationRow{}
	for rows.Next() {
		var n notificationRow
		var norwegian, status string
		if e = rows.Scan(&n.ID, &n.Title, &norwegian, &status, &n.Revision, &n.At, &n.TargetKind, &n.Target); e != nil {
			return nil, e
		}
		if nb && norwegian != "" {
			n.Title = norwegian
		}
		n.Unread = status == "unread"
		items = append(items, n)
	}
	return Object{"unread": unread, "items": items}, rows.Err()
}

// readNotifications marks the listed ones read, all or nothing; another person's is refused.
func (s *Store) readNotifications(c *klar.Ctx[*Member]) (any, error) {
	var in struct {
		ID  string   `json:"id"`
		IDs []string `json:"ids"`
	}
	if e := c.Decode(&in); e != nil {
		return nil, e
	}
	if len(in.IDs) == 0 || len(in.IDs) > 100 {
		return nil, invalid("ids", say("Pick between 1 and 100 notifications.", "Velg mellom 1 og 100 varsler."))
	}
	if len(in.ID) < 8 || in.ID != c.R.Header.Get("Idempotency-Key") {
		return nil, invalid("command", say("The command id must be the request's Idempotency-Key.", "Kommandoens id må være lik forespørselens Idempotency-Key."))
	}
	done := 0
	for _, id := range in.IDs {
		n, e := getRecord(c.DB, c.User.Actor.Org, id)
		if e != nil || n.Kind != "notifications" || str(n.Data, "owner") != c.User.Actor.ID {
			return nil, fail(403, "forbidden", say("Only the recipient may mark this notification as read.", "Bare mottakeren kan merke varselet som lest."))
		}
		if n.Status != "unread" {
			continue
		}
		o := Operation{c.DB, c.User.Actor, Command{ID: in.ID, Action: "read"}, map[pair]bool{}}
		n.Status = "read"
		if e = o.save(&n); e != nil {
			return nil, e
		}
		done++
	}
	if done == 0 {
		c.NoAudit() // the same press again after a lost answer
	}
	return Object{"read": done}, nil
}

// changesSince answers the poll (COMMON 1.17): the newest audit id, and the kinds that changed after
// `since` among the records this person may see. `role` tells the client when its own access changed.
func (c *Ctx) changesSince() (any, error) {
	since, e := intParam(c.r.URL.Query(), "since", 0, 0, 1<<53)
	if e != nil {
		return nil, e
	}
	var tenant, latest int64
	if e = c.db.QueryRow(`SELECT rowid FROM organizations WHERE id=?`, c.a.Org).Scan(&tenant); e != nil {
		return nil, e
	}
	if e = c.db.QueryRow(`SELECT COALESCE(max(id),0) FROM klar_audit`).Scan(&latest); e != nil {
		return nil, e
	}
	kinds := []string{}
	if since == 0 || int64(since) >= latest {
		return Object{"latest": latest, "kinds": kinds, "role": c.a.Role + "/" + c.a.Scope}, nil
	}
	query, args := `SELECT DISTINCT k.entity FROM klar_audit k WHERE k.id>? AND k.tenant_id=? AND k.entity!='' AND `+auditOwn, []any{since, tenant}
	if a := c.a; a.Role == "customer" || a.Role == "supplier" {
		where, scoped := scopeSQL(a)
		query, args = query+` AND k.entity_id IN (SELECT id FROM records WHERE `+where+`)`, append(args, scoped...)
	}
	rows, e := c.db.Query(query, args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	for rows.Next() {
		var kind string
		if e = rows.Scan(&kind); e != nil {
			return nil, e
		}
		if permission := readPermission(kind); permission == "" || can(c.a, permission) {
			kinds = append(kinds, kind)
		}
	}
	return Object{"latest": latest, "kinds": kinds, "role": c.a.Role + "/" + c.a.Scope}, rows.Err()
}

func lastPart(title string) string {
	parts := strings.Split(title, " · ")
	return parts[len(parts)-1]
}
