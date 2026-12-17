package main

import (
	"database/sql"
	"errors"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"strconv"
	"strings"
)

// Users administration (plan S26): the paged list, one user with the numbers the page
// shows, and the helpers the write handlers share.

// Member is a queue a user belongs to.
type Member struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

// UserRow is a user as the administration screens read it.
type UserRow struct {
	User
	Availability  string   `json:"availability"`
	Capacity      int      `json:"capacity"`
	ActiveTickets int      `json:"activeTickets"`
	Queues        []Member `json:"queues"`
}

var userSorts = map[string]string{"name": "u.name COLLATE NOCASE", "email": "u.email", "role": "u.role_name", "tickets": "tickets", "id": "u.id"}

const userColumns = `u.id,u.email,u.name,u.role_name,u.active,u.version,u.availability,u.capacity,
	(SELECT COUNT(*) FROM tickets t WHERE t.assignee_id=u.id AND t.status IN ('new','open','pending')) AS tickets,
	COALESCE((SELECT group_concat(q.id||':'||q.name,'|') FROM queue_members m JOIN queues q ON q.id=m.queue_id WHERE m.user_id=u.id),'')`

func scanUserRow(rows interface{ Scan(...any) error }) (UserRow, error) {
	var u UserRow
	var active int
	var queues string
	if err := rows.Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Version, &u.Availability, &u.Capacity, &u.ActiveTickets, &queues); err != nil {
		return u, err
	}
	u.Active = active == 1
	u.Queues = []Member{}
	for _, part := range strings.Split(queues, "|") {
		if id, name, ok := strings.Cut(part, ":"); ok {
			n, _ := strconv.ParseInt(id, 10, 64)
			u.Queues = append(u.Queues, Member{ID: n, Name: name})
		}
	}
	return u, nil
}

// pagedUsers is GET /users with a page parameter, for user.manage.
func pagedUsers(c *Ctx) (any, error) {
	l := &klar.List{Columns: userColumns, From: `users u`, Sorts: userSorts, Sort: "name", Key: "u.id"}
	l.Search(c.Param("q"), "u.name", "u.email")
	if v := c.Param("role"); v != "" {
		klar.In(l, "u.role_name", csv(v))
	}
	switch c.Param("active") {
	case "yes":
		l.Where("u.active=1")
	case "no":
		l.Where("u.active=0")
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanUserRow(rows) })
}

// getUser is GET /users/{id}.
func getUser(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	u, err := scanUserRow(c.DB.QueryRow(`SELECT `+userColumns+` FROM users u WHERE u.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That user does not exist.", "Brukeren finnes ikke.")
	}
	return u, err
}

// setQueues replaces the queues a user belongs to; an unknown queue is a field problem.
func setQueues(c *Ctx, f *klar.Fields, user int64, queues []int64) error {
	for _, q := range queues {
		if !exists(c.DB, `SELECT COUNT(*) FROM queues WHERE id=?`, q) {
			f.Add("queues", "One of the queues does not exist.", "Én av køene finnes ikke.")
			return nil
		}
	}
	if _, err := c.DB.Exec(`DELETE FROM queue_members WHERE user_id=?`, user); err != nil {
		return err
	}
	for _, q := range queues {
		if _, err := c.DB.Exec(`INSERT OR IGNORE INTO queue_members(queue_id,user_id) VALUES(?,?)`, q, user); err != nil {
			return err
		}
	}
	return nil
}

// deactivateUser ends the sessions of a user and returns their open tickets to the
// queues unassigned, each with an event, and tells the leads of the queues. It answers how
// many tickets were returned. The caller runs it inside the request's transaction.
func deactivateUser(c *Ctx, id int64, name string) (int, error) {
	if _, err := c.DB.Exec(`DELETE FROM klar_sessions WHERE user_id=?`, id); err != nil {
		return 0, err
	}
	type freed struct {
		id, queue int64
		subject   string
	}
	var returned []freed
	rows, err := c.DB.Query(`SELECT id,queue_id,subject FROM tickets WHERE assignee_id=? AND status IN ('new','open','pending')`, id)
	if err != nil {
		return 0, err
	}
	for rows.Next() {
		var t freed
		if err = rows.Scan(&t.id, &t.queue, &t.subject); err != nil {
			rows.Close()
			return 0, err
		}
		returned = append(returned, t)
	}
	if err = rows.Close(); err != nil {
		return 0, err
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET assignee_id=NULL,version=version+1 WHERE assignee_id=? AND status IN ('new','open','pending')`, id); err != nil {
		return 0, err
	}
	leads := map[int64][]int64{}
	for _, t := range returned {
		if err = c.event(t.id, "assignee", strconv.FormatInt(id, 10), "none"); err != nil {
			return 0, err
		}
		if _, seen := leads[t.queue]; !seen {
			ids, err := leadsOf(c, t.queue, id)
			if err != nil {
				return 0, err
			}
			leads[t.queue] = ids
		}
		for _, lead := range leads[t.queue] {
			lead := lead
			if err = notify(c.DB, c.Now(), &lead, "unassigned", t.id, t.subject, name); err != nil {
				return 0, err
			}
		}
	}
	return len(returned), nil
}

func leadsOf(c *Ctx, queue, except int64) ([]int64, error) {
	rows, err := c.DB.Query(`SELECT u.id FROM queue_members m JOIN users u ON u.id=m.user_id WHERE m.queue_id=? AND u.active=1 AND u.id<>? AND u.role_name IN ('lead','admin')`, queue, except)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}
