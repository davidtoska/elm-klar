package main

import (
	"database/sql"
	"errors"
	"strconv"
	"strings"
)

func listUsers(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,email,name,role_name,active,version FROM users ORDER BY name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []User{}
	for rows.Next() {
		var u User
		var active int
		if err = rows.Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Version); err != nil {
			return nil, err
		}
		u.Active = active == 1
		items = append(items, u)
	}
	return map[string]any{"items": items}, rows.Err()
}

type userInput struct {
	Email    string `json:"email"`
	Name     string `json:"name"`
	Role     string `json:"role"`
	Password string `json:"password"`
	Active   *bool  `json:"active"`
	Version  int    `json:"version"`
}

func createUser(c *Ctx) (any, error) {
	var in userInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	in.Email = strings.ToLower(strings.TrimSpace(in.Email))
	in.Name = strings.TrimSpace(in.Name)
	if !strings.Contains(in.Email, "@") || len(in.Email) > 120 || strings.ContainsAny(in.Email, " ,;") {
		f["email"] = c.say("Enter a valid email address.", "Skriv inn en gyldig e-postadresse.")
	} else if exists(c.db, `SELECT COUNT(*) FROM users WHERE email=?`, in.Email) {
		f["email"] = c.say("A user with this email already exists.", "Det finnes allerede en bruker med denne e-postadressen.")
	}
	if n := length(in.Name); n < 2 || n > 80 {
		f["name"] = c.say("The name must be 2 to 80 characters.", "Navnet må være 2 til 80 tegn.")
	}
	if !validRole(in.Role) {
		f["role"] = c.say("Choose observer, agent, editor, lead or admin.", "Velg observer, agent, editor, lead eller admin.")
	}
	if len(in.Password) < 10 {
		f["password"] = c.say("Use at least 10 characters.", "Bruk minst 10 tegn.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	hash, err := hashPassword(in.Password)
	if err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO users(email,name,role,role_name,password_hash,created_at) VALUES(?,?,'agent',?,?,?)`, in.Email, in.Name, in.Role, hash, stamp(c.now))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.audit("user.create", "user", id, in.Email+" "+in.Role, ""); err != nil {
		return nil, err
	}
	return created{User{ID: id, Email: in.Email, Name: in.Name, Role: in.Role, Active: true, Version: 1}}, nil
}

func updateUser(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in userInput
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	var cur User
	var active int
	err = c.db.QueryRow(`SELECT id,email,name,role_name,active,version FROM users WHERE id=?`, id).Scan(&cur.ID, &cur.Email, &cur.Name, &cur.Role, &active, &cur.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(404, "notFound", "That user does not exist.", "Brukeren finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		cur.Active = active == 1
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.say("Someone else changed this user. Review the current version.", "Noen andre har endret brukeren. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
	}
	f := map[string]string{}
	in.Name = strings.TrimSpace(in.Name)
	if n := length(in.Name); n < 2 || n > 80 {
		f["name"] = c.say("The name must be 2 to 80 characters.", "Navnet må være 2 til 80 tegn.")
	}
	if !validRole(in.Role) {
		f["role"] = c.say("Choose observer, agent, editor, lead or admin.", "Velg observer, agent, editor, lead eller admin.")
	}
	want := active == 1
	if in.Active != nil {
		want = *in.Active
	}
	if id == c.user.ID && (!want || in.Role != cur.Role) {
		f["role"] = c.say("You cannot change your own role or deactivate yourself.", "Du kan ikke endre din egen rolle eller deaktivere deg selv.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	if _, err = c.db.Exec(`UPDATE users SET name=?,role_name=?,active=?,version=version+1 WHERE id=?`, in.Name, in.Role, boolInt(want), id); err != nil {
		return nil, err
	}
	if !want {
		// A deactivated user loses the session and the open work goes back to the queue.
		if _, err = c.db.Exec(`DELETE FROM sessions WHERE user_id=?`, id); err != nil {
			return nil, err
		}
		freed, err := c.db.Query(`SELECT id FROM tickets WHERE assignee_id=? AND status IN ('new','open','pending')`, id)
		if err != nil {
			return nil, err
		}
		var ticketIDs []int64
		for freed.Next() {
			var tid int64
			if err = freed.Scan(&tid); err != nil {
				freed.Close()
				return nil, err
			}
			ticketIDs = append(ticketIDs, tid)
		}
		freed.Close()
		if _, err = c.db.Exec(`UPDATE tickets SET assignee_id=NULL,version=version+1 WHERE assignee_id=? AND status IN ('new','open','pending')`, id); err != nil {
			return nil, err
		}
		for _, tid := range ticketIDs {
			if err = c.event(tid, "assignee", strconv.FormatInt(id, 10), "none"); err != nil {
				return nil, err
			}
		}
	}
	if err = c.audit("user.update", "user", id, in.Role, ""); err != nil {
		return nil, err
	}
	cur.Name, cur.Role, cur.Active, cur.Version = in.Name, in.Role, want, cur.Version+1
	return cur, nil
}

// ---- queues and tags ----

type QueueInfo struct {
	ID          int64  `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
	Open        int    `json:"open"`
}

func listQueues(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT q.id,q.name,q.description,(SELECT COUNT(*) FROM tickets t WHERE t.queue_id=q.id AND t.status IN ('new','open','pending')) FROM queues q WHERE ` + c.visibleQueues() + ` ORDER BY q.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []QueueInfo{}
	for rows.Next() {
		var q QueueInfo
		if err = rows.Scan(&q.ID, &q.Name, &q.Description, &q.Open); err != nil {
			return nil, err
		}
		items = append(items, q)
	}
	return map[string]any{"items": items}, rows.Err()
}

func listTags(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,name,color FROM tags ORDER BY name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []TagRef{}
	for rows.Next() {
		var g TagRef
		if err = rows.Scan(&g.ID, &g.Name, &g.Color); err != nil {
			return nil, err
		}
		items = append(items, g)
	}
	return map[string]any{"items": items}, rows.Err()
}

func createTag(c *Ctx) (any, error) {
	var in TagRef
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Name = strings.ToLower(strings.TrimSpace(in.Name))
	f := map[string]string{}
	if n := length(in.Name); n < 2 || n > 30 || strings.ContainsAny(in.Name, " ,") {
		f["name"] = c.say("Use 2 to 30 characters, no spaces or commas.", "Bruk 2 til 30 tegn, uten mellomrom og komma.")
	} else if exists(c.db, `SELECT COUNT(*) FROM tags WHERE name=?`, in.Name) {
		f["name"] = c.say("This tag already exists.", "Dette merket finnes allerede.")
	}
	if in.Color == "" {
		in.Color = "neutral"
	}
	if !contains([]string{"neutral", "info", "success", "warning", "danger"}, in.Color) {
		f["color"] = c.say("Choose neutral, info, success, warning or danger.", "Velg neutral, info, success, warning eller danger.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	res, err := c.db.Exec(`INSERT INTO tags(name,color) VALUES(?,?)`, in.Name, in.Color)
	if err != nil {
		return nil, err
	}
	in.ID, _ = res.LastInsertId()
	if err = c.audit("tag.create", "tag", in.ID, in.Name, ""); err != nil {
		return nil, err
	}
	return created{in}, nil
}
