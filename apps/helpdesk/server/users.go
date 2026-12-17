package main

import (
	"database/sql"
	"errors"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/http"
	"strings"
)

func listUsers(c *Ctx) (any, error) {
	if c.User.Can("user.manage") && c.Param("page") != "" {
		return pagedUsers(c)
	}
	rows, err := c.DB.Query(`SELECT id,email,name,role_name,active,version FROM users ORDER BY name COLLATE NOCASE`)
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

	Availability *string  `json:"availability"`
	Capacity     *int     `json:"capacity"`
	Queues       *[]int64 `json:"queues"`
}

func createUser(c *Ctx) (any, error) {
	var in userInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	in.Email = strings.ToLower(strings.TrimSpace(in.Email))
	in.Name = strings.TrimSpace(in.Name)
	if !strings.Contains(in.Email, "@") || len(in.Email) > 120 || strings.ContainsAny(in.Email, " ,;") {
		f.Add("email", "Enter a valid email address.", "Skriv inn en gyldig e-postadresse.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM users WHERE email=?`, in.Email) {
		f.Add("email", "A user with this email already exists.", "Det finnes allerede en bruker med denne e-postadressen.")
	}
	if n := length(in.Name); n < 2 || n > 80 {
		f.Add("name", "The name must be 2 to 80 characters.", "Navnet må være 2 til 80 tegn.")
	}
	if !validRole(in.Role) {
		f.Add("role", "Choose observer, agent, editor, lead or admin.", "Velg observer, agent, editor, lead eller admin.")
	}
	if len(in.Password) < 10 {
		f.Add("password", "Use at least 10 characters.", "Bruk minst 10 tegn.")
	}
	if in.Capacity != nil && (*in.Capacity < 1 || *in.Capacity > 200) {
		f.Add("capacity", "Use 1 to 200 tickets.", "Bruk 1 til 200 saker.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	hash := klar.HashPassword(in.Password)
	res, err := c.DB.Exec(`INSERT INTO users(email,name,role,role_name,password_hash,created_at) VALUES(?,?,'agent',?,?,?)`, in.Email, in.Name, in.Role, hash, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if in.Capacity != nil {
		if _, err = c.DB.Exec(`UPDATE users SET capacity=? WHERE id=?`, *in.Capacity, id); err != nil {
			return nil, err
		}
	}
	if in.Queues != nil {
		if err = setQueues(c, f, id, *in.Queues); err != nil {
			return nil, err
		}
		if err = f.Err(); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("user.create", "user", id, in.Email+" "+in.Role, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return scanUserRow(c.DB.QueryRow(`SELECT `+userColumns+` FROM users u WHERE u.id=?`, id))
}

func updateUser(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in userInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	var cur User
	var active int
	err = c.DB.QueryRow(`SELECT id,email,name,role_name,active,version FROM users WHERE id=?`, id).Scan(&cur.ID, &cur.Email, &cur.Name, &cur.Role, &active, &cur.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That user does not exist.", "Brukeren finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		cur.Active = active == 1
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this user. Review the current version.", "Noen andre har endret brukeren. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
	}
	f := c.Fields()
	in.Name = strings.TrimSpace(in.Name)
	if n := length(in.Name); n < 2 || n > 80 {
		f.Add("name", "The name must be 2 to 80 characters.", "Navnet må være 2 til 80 tegn.")
	}
	if !validRole(in.Role) {
		f.Add("role", "Choose observer, agent, editor, lead or admin.", "Velg observer, agent, editor, lead eller admin.")
	}
	want := active == 1
	if in.Active != nil {
		want = *in.Active
	}
	if id == c.User.ID && (!want || in.Role != cur.Role) {
		f.Add("role", "You cannot change your own role or deactivate yourself.", "Du kan ikke endre din egen rolle eller deaktivere deg selv.")
	}
	var availability string
	var capacity int
	if in.Availability != nil && !contains([]string{"online", "away", "offline"}, *in.Availability) {
		f.Add("availability", "Choose online, away or offline.", "Velg online, away eller offline.")
	}
	if in.Capacity != nil && (*in.Capacity < 1 || *in.Capacity > 200) {
		f.Add("capacity", "Use 1 to 200 tickets.", "Bruk 1 til 200 saker.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE users SET name=?,role_name=?,active=?,version=version+1 WHERE id=?`, in.Name, in.Role, boolInt(want), id); err != nil {
		return nil, err
	}
	if in.Availability != nil {
		availability = *in.Availability
		if _, err = c.DB.Exec(`UPDATE users SET availability=? WHERE id=?`, availability, id); err != nil {
			return nil, err
		}
	}
	if in.Capacity != nil {
		capacity = *in.Capacity
		if _, err = c.DB.Exec(`UPDATE users SET capacity=? WHERE id=?`, capacity, id); err != nil {
			return nil, err
		}
	}
	if in.Queues != nil {
		if err = setQueues(c, f, id, *in.Queues); err != nil {
			return nil, err
		}
		if err = f.Err(); err != nil {
			return nil, err
		}
	}
	unassigned := 0
	if !want && active == 1 {
		// A deactivated user loses the session and the open work goes back to the queue.
		if unassigned, err = deactivateUser(c, id, cur.Name); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("user.update", "user", id, in.Role, nil); err != nil {
		return nil, err
	}
	cur.Name, cur.Role, cur.Active, cur.Version = in.Name, in.Role, want, cur.Version+1
	row, err := scanUserRow(c.DB.QueryRow(`SELECT `+userColumns+` FROM users u WHERE u.id=?`, id))
	if err != nil {
		return nil, err
	}
	return struct {
		UserRow
		Unassigned int `json:"unassigned"`
	}{row, unassigned}, nil
}

// ---- queues and tags ----

type QueueInfo struct {
	ID          int64  `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
	Open        int    `json:"open"`
}

func listQueues(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT q.id,q.name,q.description,(SELECT COUNT(*) FROM tickets t WHERE t.queue_id=q.id AND t.status IN ('new','open','pending')) FROM queues q WHERE ` + c.visibleQueues() + ` ORDER BY q.id`)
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
	rows, err := c.DB.Query(`SELECT id,name,color FROM tags ORDER BY name`)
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
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Name = strings.ToLower(strings.TrimSpace(in.Name))
	f := c.Fields()
	if n := length(in.Name); n < 2 || n > 30 || strings.ContainsAny(in.Name, " ,") {
		f.Add("name", "Use 2 to 30 characters, no spaces or commas.", "Bruk 2 til 30 tegn, uten mellomrom og komma.")
	} else if exists(c.DB, `SELECT COUNT(*) FROM tags WHERE name=?`, in.Name) {
		f.Add("name", "This tag already exists.", "Dette merket finnes allerede.")
	}
	if in.Color == "" {
		in.Color = "neutral"
	}
	if !contains([]string{"neutral", "info", "success", "warning", "danger"}, in.Color) {
		f.Add("color", "Choose neutral, info, success, warning or danger.", "Velg neutral, info, success, warning eller danger.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO tags(name,color) VALUES(?,?)`, in.Name, in.Color)
	if err != nil {
		return nil, err
	}
	in.ID, _ = res.LastInsertId()
	if err = c.Audit("tag.create", "tag", in.ID, in.Name, nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return in, nil
}
