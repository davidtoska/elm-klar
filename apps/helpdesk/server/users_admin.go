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

// userChanges are the changes of a user for the audit row.
func userChanges(before, after UserRow) []klar.Change {
	queues := func(u UserRow) string {
		ids := []int64{}
		for _, q := range u.Queues {
			ids = append(ids, q.ID)
		}
		return idsText(ids)
	}
	return changesOf([][3]string{
		{"name", before.Name, after.Name},
		{"role", before.Role, after.Role},
		{"active", boolText(before.Active), boolText(after.Active)},
		{"availability", before.Availability, after.Availability},
		{"capacity", strconv.Itoa(before.Capacity), strconv.Itoa(after.Capacity)},
		{"queues", queues(before), queues(after)},
	})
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
