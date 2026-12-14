package main

import (
	"database/sql"
	"errors"
	"strings"
)

func listUsers(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,email,name,role,active,language,theme FROM users ORDER BY name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []User{}
	for rows.Next() {
		var u User
		var active int
		if err = rows.Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Language, &u.Theme); err != nil {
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
		f["email"] = "Enter a valid email address."
	} else if exists(c.db, `SELECT COUNT(*) FROM users WHERE email=?`, in.Email) {
		f["email"] = "A user with this email already exists."
	}
	if n := length(in.Name); n < 2 || n > 80 {
		f["name"] = "The name must be 2 to 80 characters."
	}
	if rank(in.Role) == 0 {
		f["role"] = "Choose agent, lead or admin."
	}
	if len(in.Password) < 10 {
		f["password"] = "Use at least 10 characters."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	hash, err := hashPassword(in.Password)
	if err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO users(email,name,role,password_hash,created_at) VALUES(?,?,?,?,?)`, in.Email, in.Name, in.Role, hash, c.now.Format(timeLayout))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.audit("user.create", "user", id, in.Email+" "+in.Role); err != nil {
		return nil, err
	}
	return created{User{ID: id, Email: in.Email, Name: in.Name, Role: in.Role, Active: true, Language: "en", Theme: "system"}}, nil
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
	err = c.db.QueryRow(`SELECT id,email,name,role,active,language,theme FROM users WHERE id=?`, id).Scan(&cur.ID, &cur.Email, &cur.Name, &cur.Role, &active, &cur.Language, &cur.Theme)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(404, "notFound", "That user does not exist.")
	}
	if err != nil {
		return nil, err
	}
	f := map[string]string{}
	in.Name = strings.TrimSpace(in.Name)
	if n := length(in.Name); n < 2 || n > 80 {
		f["name"] = "The name must be 2 to 80 characters."
	}
	if rank(in.Role) == 0 {
		f["role"] = "Choose agent, lead or admin."
	}
	want := active == 1
	if in.Active != nil {
		want = *in.Active
	}
	if id == c.user.ID && (!want || in.Role != cur.Role) {
		f["role"] = "You cannot change your own role or deactivate yourself."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	if _, err = c.db.Exec(`UPDATE users SET name=?,role=?,active=? WHERE id=?`, in.Name, in.Role, boolInt(want), id); err != nil {
		return nil, err
	}
	if !want {
		// A deactivated user loses the session and the open work goes back to the queue.
		if _, err = c.db.Exec(`DELETE FROM sessions WHERE user_id=?`, id); err != nil {
			return nil, err
		}
		if _, err = c.db.Exec(`UPDATE tickets SET assignee_id=NULL,revision=revision+1 WHERE assignee_id=? AND status IN ('new','open','pending')`, id); err != nil {
			return nil, err
		}
	}
	if err = c.audit("user.update", "user", id, in.Role); err != nil {
		return nil, err
	}
	cur.Name, cur.Role, cur.Active = in.Name, in.Role, want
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
	rows, err := c.db.Query(`SELECT q.id,q.name,q.description,(SELECT COUNT(*) FROM tickets t WHERE t.queue_id=q.id AND t.status IN ('new','open','pending')) FROM queues q ORDER BY q.id`)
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
		f["name"] = "Use 2 to 30 characters, no spaces or commas."
	} else if exists(c.db, `SELECT COUNT(*) FROM tags WHERE name=?`, in.Name) {
		f["name"] = "This tag already exists."
	}
	if in.Color == "" {
		in.Color = "neutral"
	}
	if !contains([]string{"neutral", "info", "success", "warning", "danger"}, in.Color) {
		f["color"] = "Choose neutral, info, success, warning or danger."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	res, err := c.db.Exec(`INSERT INTO tags(name,color) VALUES(?,?)`, in.Name, in.Color)
	if err != nil {
		return nil, err
	}
	in.ID, _ = res.LastInsertId()
	if err = c.audit("tag.create", "tag", in.ID, in.Name); err != nil {
		return nil, err
	}
	return created{in}, nil
}
