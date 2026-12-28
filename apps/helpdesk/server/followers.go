package main

import (
	"slices"
	"strconv"
	"strings"
)

// Follower is a colleague who wants to hear about a ticket.
type Follower struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

func followersOf(db DB, ticket int64) ([]Follower, error) {
	rows, err := db.Query(`SELECT u.id,u.name FROM ticket_followers f JOIN users u ON u.id=f.user_id WHERE f.ticket_id=? ORDER BY u.name COLLATE NOCASE`, ticket)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Follower{}
	for rows.Next() {
		var f Follower
		if err = rows.Scan(&f.ID, &f.Name); err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, rows.Err()
}

// orgRelated lists the newest five tickets of the ticket's organisation that belong to
// other customers, as far as the caller may see them.
func orgRelated(c *Ctx, t Ticket) ([]Brief, error) {
	rows, err := c.DB.Query(`SELECT t.id,t.subject,t.status,t.created_at FROM tickets t JOIN customers cu ON cu.id=t.customer_id
	 WHERE cu.org_id=? AND t.customer_id<>? AND t.id<>? AND `+c.visibleTickets()+` ORDER BY t.id DESC LIMIT 5`, t.OrgID, t.CustomerID, t.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Brief{}
	for rows.Next() {
		var b Brief
		if err = rows.Scan(&b.ID, &b.Subject, &b.Status, &b.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

type followersInput struct {
	UserIDs []int64 `json:"userIds"`
	// From is the list the person changed. Only what differs from it is written, so a follower
	// that a colleague added meanwhile stays. Without it the list is the whole set.
	From *[]int64 `json:"from"`
}

// wanted is the list to write on top of the followers as they are now.
func (in followersInput) wanted(now []Follower) []int64 {
	if in.From == nil {
		return in.UserIDs
	}
	seen, asked := map[int64]bool{}, map[int64]bool{}
	for _, u := range *in.From {
		seen[u] = true
	}
	for _, u := range in.UserIDs {
		asked[u] = true
	}
	out := []int64{}
	for _, f := range now {
		if asked[f.ID] || !seen[f.ID] {
			out = append(out, f.ID)
		}
	}
	for _, u := range in.UserIDs {
		if !seen[u] {
			out = append(out, u)
		}
	}
	return out
}

// setFollowers makes the listed active users the ticket's followers (a repeat is harmless).
// It does not change the ticket's version.
func setFollowers(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in followersInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	t, err := c.changeable(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	before, err := followersOf(c.DB, id)
	if err != nil {
		return nil, err
	}
	seen := map[int64]bool{}
	var keep []int64
	for _, u := range in.wanted(before) {
		if seen[u] {
			continue
		}
		seen[u] = true
		if !exists(c.DB, `SELECT 1 FROM users WHERE id=? AND active=1`, u) {
			return nil, c.Invalid("userIds", "Choose active colleagues.", "Velg aktive kolleger.")
		}
		if !maySee(c.DB, u, id) {
			return nil, c.Invalid("userIds", "Choose colleagues who may see the ticket.", "Velg kolleger som kan se saken.")
		}
		keep = append(keep, u)
	}
	if len(keep) == len(before) && !slices.ContainsFunc(before, func(f Follower) bool { return !seen[f.ID] }) {
		return c.asItIs(getDetail(c, id))
	}
	if _, err = c.DB.Exec(`DELETE FROM ticket_followers WHERE ticket_id=?`, id); err != nil {
		return nil, err
	}
	for _, u := range keep {
		if _, err = c.DB.Exec(`INSERT INTO ticket_followers(ticket_id,user_id) VALUES(?,?)`, id, u); err != nil {
			return nil, err
		}
	}
	after, err := followersOf(c.DB, id)
	if err != nil {
		return nil, err
	}
	names := func(l []Follower) string {
		var n []string
		for _, f := range l {
			n = append(n, f.Name)
		}
		return strings.Join(n, ", ")
	}
	if err = c.event(id, "followers", names(before), names(after)); err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.followers", "ticket", id, "Followers: "+strconv.Itoa(len(after)), nil); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}
