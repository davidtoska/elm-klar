package main

import (
	"database/sql"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// ---- session ----

type credentials struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

func signIn(c *Ctx) (any, error) {
	var in credentials
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	f := map[string]string{}
	if email == "" {
		f["email"] = "Enter your email address."
	}
	if in.Password == "" {
		f["password"] = "Enter your password."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	var recent int
	_ = c.db.QueryRow(`SELECT COUNT(*) FROM audit WHERE action='session.failed' AND detail=? AND at>?`, email, c.now.Add(-10*time.Minute).Format(timeLayout)).Scan(&recent)
	if recent >= 5 {
		return nil, fail(429, "tooManyAttempts", "Too many failed sign-ins. Wait ten minutes and try again.")
	}
	var u User
	var hash string
	var active int
	err := c.db.QueryRow(`SELECT id,email,name,role,active,language,theme,password_hash FROM users WHERE email=?`, email).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Language, &u.Theme, &hash)
	if errors.Is(err, sql.ErrNoRows) {
		hash = "pbkdf2-sha256$1$00$00" // keep the time of a failure alike
	} else if err != nil {
		return nil, err
	}
	if !checkPassword(hash, in.Password) || active != 1 || u.ID == 0 {
		// The transaction rolls back on an error, so the failure is recorded on its own.
		_, _ = c.s.db.Exec(`INSERT INTO audit(at,actor_id,actor_name,action,entity,entity_id,detail) VALUES(?,?,?,?,?,?,?)`,
			c.now.Format(timeLayout), nil, "anonymous", "session.failed", "session", 0, email)
		return nil, fail(401, "invalidCredentials", "The email or password is not right.")
	}
	u.Active = true
	token := newToken()
	if _, err = c.db.Exec(`INSERT INTO sessions(token,user_id,created_at,expires) VALUES(?,?,?,?)`, token, u.ID, c.now.Format(timeLayout), c.now.Add(12*time.Hour).Format(timeLayout)); err != nil {
		return nil, err
	}
	c.user = &u
	if err = c.audit("session.create", "session", u.ID, ""); err != nil {
		return nil, err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode, MaxAge: 12 * 3600})
	return map[string]any{"user": u}, nil
}

func currentSession(c *Ctx) (any, error) { return map[string]any{"user": c.user}, nil }

func signOut(c *Ctx) (any, error) {
	if ck, err := c.r.Cookie(sessionCookie); err == nil {
		if _, err = c.db.Exec(`DELETE FROM sessions WHERE token=?`, ck.Value); err != nil {
			return nil, err
		}
	}
	if err := c.audit("session.delete", "session", c.user.ID, ""); err != nil {
		return nil, err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, MaxAge: -1})
	return empty{}, nil
}

type meInput struct {
	Name     string `json:"name"`
	Language string `json:"language"`
	Theme    string `json:"theme"`
}

func updateMe(c *Ctx) (any, error) {
	var in meInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	in.Name = strings.TrimSpace(in.Name)
	if n := length(in.Name); n < 2 || n > 80 {
		f["name"] = "The name must be 2 to 80 characters."
	}
	if in.Language != "en" && in.Language != "nb" {
		f["language"] = "Choose en or nb."
	}
	if !contains([]string{"system", "light", "dark"}, in.Theme) {
		f["theme"] = "Choose system, light or dark."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	if _, err := c.db.Exec(`UPDATE users SET name=?,language=?,theme=? WHERE id=?`, in.Name, in.Language, in.Theme, c.user.ID); err != nil {
		return nil, err
	}
	c.user.Name, c.user.Language, c.user.Theme = in.Name, in.Language, in.Theme
	if err := c.audit("user.settings", "user", c.user.ID, in.Language+" "+in.Theme); err != nil {
		return nil, err
	}
	return map[string]any{"user": c.user}, nil
}

// ---- users ----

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

// ---- macros ----

type Macro struct {
	ID          int64  `json:"id"`
	Name        string `json:"name"`
	Body        string `json:"body"`
	SetStatus   string `json:"setStatus"`
	SetPriority string `json:"setPriority"`
	AddTagID    *int64 `json:"addTagId"`
	AssignToMe  bool   `json:"assignToMe"`
	Internal    bool   `json:"internal"`
	UpdatedAt   string `json:"updatedAt"`
}

const macroColumns = `SELECT id,name,body,set_status,set_priority,add_tag_id,assign_to_me,internal,updated_at FROM macros `

func scanMacro(row scanner) (Macro, error) {
	var m Macro
	var tag sql.NullInt64
	var me, internal int
	err := row.Scan(&m.ID, &m.Name, &m.Body, &m.SetStatus, &m.SetPriority, &tag, &me, &internal, &m.UpdatedAt)
	if tag.Valid {
		m.AddTagID = &tag.Int64
	}
	m.AssignToMe, m.Internal = me == 1, internal == 1
	return m, err
}

func getMacro(db DB, id int64) (Macro, error) {
	m, err := scanMacro(db.QueryRow(macroColumns+`WHERE id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return m, fail(404, "notFound", "That macro does not exist.")
	}
	return m, err
}

func listMacros(c *Ctx) (any, error) {
	rows, err := c.db.Query(macroColumns + `ORDER BY name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Macro{}
	for rows.Next() {
		m, err := scanMacro(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, m)
	}
	return map[string]any{"items": items}, rows.Err()
}

func (c *Ctx) validateMacro(m *Macro, id int64) error {
	f := map[string]string{}
	m.Name = strings.TrimSpace(m.Name)
	if n := length(m.Name); n < 2 || n > 60 {
		f["name"] = "The name must be 2 to 60 characters."
	} else if exists(c.db, `SELECT COUNT(*) FROM macros WHERE name=? AND id<>?`, m.Name, id) {
		f["name"] = "Another macro has this name."
	}
	if n := length(m.Body); n < 1 || n > 5000 {
		f["body"] = "The reply must be 1 to 5 000 characters."
	}
	if m.SetStatus != "" && !contains(allStatuses, m.SetStatus) {
		f["setStatus"] = "Choose a status or leave it empty."
	}
	if m.SetPriority != "" && !contains(allPriorities, m.SetPriority) {
		f["setPriority"] = "Choose a priority or leave it empty."
	}
	if m.AddTagID != nil && !exists(c.db, `SELECT COUNT(*) FROM tags WHERE id=?`, *m.AddTagID) {
		f["addTagId"] = "Unknown tag."
	}
	if len(f) > 0 {
		return invalid(f)
	}
	return nil
}

func saveMacro(c *Ctx) (any, error) {
	var id int64
	creating := c.r.Method == http.MethodPost
	if !creating {
		var err error
		if id, err = c.pathID("id"); err != nil {
			return nil, err
		}
		if _, err = getMacro(c.db, id); err != nil {
			return nil, err
		}
	}
	var in Macro
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateMacro(&in, id); err != nil {
		return nil, err
	}
	now := c.now.Format(timeLayout)
	if creating {
		res, err := c.db.Exec(`INSERT INTO macros(name,body,set_status,set_priority,add_tag_id,assign_to_me,internal,updated_at) VALUES(?,?,?,?,?,?,?,?)`,
			in.Name, in.Body, in.SetStatus, in.SetPriority, in.AddTagID, boolInt(in.AssignToMe), boolInt(in.Internal), now)
		if err != nil {
			return nil, err
		}
		id, _ = res.LastInsertId()
	} else if _, err := c.db.Exec(`UPDATE macros SET name=?,body=?,set_status=?,set_priority=?,add_tag_id=?,assign_to_me=?,internal=?,updated_at=? WHERE id=?`,
		in.Name, in.Body, in.SetStatus, in.SetPriority, in.AddTagID, boolInt(in.AssignToMe), boolInt(in.Internal), now, id); err != nil {
		return nil, err
	}
	action := "macro.update"
	if creating {
		action = "macro.create"
	}
	if err := c.audit(action, "macro", id, in.Name); err != nil {
		return nil, err
	}
	m, err := getMacro(c.db, id)
	if err != nil {
		return nil, err
	}
	if creating {
		return created{m}, nil
	}
	return m, nil
}

func deleteMacro(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	m, err := getMacro(c.db, id)
	if err != nil {
		return nil, err
	}
	if _, err = c.db.Exec(`DELETE FROM macros WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.audit("macro.delete", "macro", id, m.Name); err != nil {
		return nil, err
	}
	return empty{}, nil
}

// ---- SLA policies ----

type Policy struct {
	Priority             string `json:"priority"`
	FirstResponseMinutes int    `json:"firstResponseMinutes"`
	ResolutionMinutes    int    `json:"resolutionMinutes"`
}

func listPolicies(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT priority,first_response_minutes,resolution_minutes FROM sla_policies ORDER BY resolution_minutes DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Policy{}
	for rows.Next() {
		var p Policy
		if err = rows.Scan(&p.Priority, &p.FirstResponseMinutes, &p.ResolutionMinutes); err != nil {
			return nil, err
		}
		items = append(items, p)
	}
	return map[string]any{"items": items}, rows.Err()
}

// savePolicies replaces the four policies. Existing tickets keep the due times they
// were given: a policy change applies to tickets created or re-prioritised afterwards.
func savePolicies(c *Ctx) (any, error) {
	var in struct {
		Items []Policy `json:"items"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	seen := map[string]bool{}
	for _, p := range in.Items {
		key := p.Priority
		if !contains(allPriorities, p.Priority) || seen[key] {
			f["items"] = "Send each of low, normal, high and urgent once."
			continue
		}
		seen[key] = true
		if p.FirstResponseMinutes < 1 || p.FirstResponseMinutes > 43200 {
			f[key+".firstResponseMinutes"] = "Between 1 and 43 200 minutes."
		}
		if p.ResolutionMinutes < 1 || p.ResolutionMinutes > 129600 {
			f[key+".resolutionMinutes"] = "Between 1 and 129 600 minutes."
		} else if p.ResolutionMinutes <= p.FirstResponseMinutes {
			f[key+".resolutionMinutes"] = "Resolution must be later than the first response."
		}
	}
	if len(seen) != len(allPriorities) {
		f["items"] = "Send each of low, normal, high and urgent once."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	for _, p := range in.Items {
		if _, err := c.db.Exec(`UPDATE sla_policies SET first_response_minutes=?,resolution_minutes=? WHERE priority=?`, p.FirstResponseMinutes, p.ResolutionMinutes, p.Priority); err != nil {
			return nil, err
		}
	}
	if err := c.audit("sla.update", "sla", 0, "policies replaced"); err != nil {
		return nil, err
	}
	return listPolicies(c)
}

// ---- saved views ----

type View struct {
	ID      int64  `json:"id"`
	OwnerID int64  `json:"ownerId"`
	Name    string `json:"name"`
	Query   string `json:"query"`
	Shared  bool   `json:"shared"`
}

func listViews(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,owner_id,name,query,shared FROM saved_views WHERE owner_id=? OR shared=1 ORDER BY shared DESC, name COLLATE NOCASE`, c.user.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []View{}
	for rows.Next() {
		var v View
		var shared int
		if err = rows.Scan(&v.ID, &v.OwnerID, &v.Name, &v.Query, &shared); err != nil {
			return nil, err
		}
		v.Shared = shared == 1
		items = append(items, v)
	}
	return map[string]any{"items": items}, rows.Err()
}

func createView(c *Ctx) (any, error) {
	var in View
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Name, in.Query = strings.TrimSpace(in.Name), strings.TrimSpace(in.Query)
	f := map[string]string{}
	if n := length(in.Name); n < 2 || n > 60 {
		f["name"] = "The name must be 2 to 60 characters."
	}
	if len(in.Query) > 500 {
		f["query"] = "The filter is too long."
	}
	if in.Shared && rank(c.user.Role) < rank("lead") {
		f["shared"] = "Only a team lead can share a view."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	res, err := c.db.Exec(`INSERT INTO saved_views(owner_id,name,query,shared,created_at) VALUES(?,?,?,?,?)`, c.user.ID, in.Name, in.Query, boolInt(in.Shared), c.now.Format(timeLayout))
	if err != nil {
		return nil, err
	}
	in.ID, _ = res.LastInsertId()
	in.OwnerID = c.user.ID
	if err = c.audit("view.create", "view", in.ID, in.Name); err != nil {
		return nil, err
	}
	return created{in}, nil
}

func deleteView(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var owner int64
	var name string
	err = c.db.QueryRow(`SELECT owner_id,name FROM saved_views WHERE id=?`, id).Scan(&owner, &name)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(404, "notFound", "That view does not exist.")
	}
	if err != nil {
		return nil, err
	}
	if owner != c.user.ID && rank(c.user.Role) < rank("lead") {
		return nil, fail(403, "forbidden", "Only the owner or a team lead can delete this view.")
	}
	if _, err = c.db.Exec(`DELETE FROM saved_views WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.audit("view.delete", "view", id, name); err != nil {
		return nil, err
	}
	return empty{}, nil
}

// ---- customers and organisations ----

type Customer struct {
	ID        int64  `json:"id"`
	OrgID     int64  `json:"orgId"`
	Org       string `json:"org"`
	Name      string `json:"name"`
	Email     string `json:"email"`
	Phone     string `json:"phone"`
	Language  string `json:"language"`
	CreatedAt string `json:"createdAt"`
	Tickets   int    `json:"tickets"`
	Open      int    `json:"open"`
}

const customerColumns = `SELECT cu.id,cu.org_id,o.name,cu.name,cu.email,cu.phone,cu.language,cu.created_at,
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id),
 (SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id AND t.status IN ('new','open','pending')) FROM customers cu JOIN organisations o ON o.id=cu.org_id `

func scanCustomer(row scanner) (Customer, error) {
	var cu Customer
	err := row.Scan(&cu.ID, &cu.OrgID, &cu.Org, &cu.Name, &cu.Email, &cu.Phone, &cu.Language, &cu.CreatedAt, &cu.Tickets, &cu.Open)
	return cu, err
}

func getCustomer(db DB, id int64) (Customer, error) {
	cu, err := scanCustomer(db.QueryRow(customerColumns+`WHERE cu.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return cu, fail(404, "notFound", "That customer does not exist.")
	}
	return cu, err
}

func showCustomer(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return getCustomer(c.db, id)
}

var customerSorts = map[string]string{"id": "cu.id", "name": "cu.name COLLATE NOCASE", "email": "cu.email", "org": "o.name", "created": "cu.created_at",
	"tickets": "(SELECT COUNT(*) FROM tickets t WHERE t.customer_id=cu.id)"}

func listCustomers(c *Ctx) (any, error) {
	var where []string
	var args []any
	if v := c.query("q"); v != "" {
		where = append(where, `(cu.name LIKE ? ESCAPE '\' OR cu.email LIKE ? ESCAPE '\')`)
		args = append(args, likePattern(v), likePattern(v))
	}
	if v := c.query("org"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return nil, oneInvalid("org", "Organisation must be a number.")
		}
		where = append(where, "cu.org_id=?")
		args = append(args, n)
	}
	page, size, order, err := c.paging(customerSorts, "name", "asc")
	if err != nil {
		return nil, err
	}
	clause := ""
	if len(where) > 0 {
		clause = " WHERE " + strings.Join(where, " AND ")
	}
	var total int
	if err = c.db.QueryRow(`SELECT COUNT(*) FROM customers cu JOIN organisations o ON o.id=cu.org_id`+clause, args...).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(customerColumns+clause+order+" LIMIT ? OFFSET ?", append(args, size, (page-1)*size)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Customer{}
	for rows.Next() {
		cu, err := scanCustomer(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, cu)
	}
	return Page[Customer]{Items: items, Total: total, Page: page, Size: size}, rows.Err()
}

type Organisation struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Plan      string `json:"plan"`
	Domain    string `json:"domain"`
	Customers int    `json:"customers"`
	Tickets   int    `json:"tickets"`
	Open      int    `json:"open"`
}

const orgColumns = `SELECT o.id,o.name,o.plan,o.domain,
 (SELECT COUNT(*) FROM customers cu WHERE cu.org_id=o.id),
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id),
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND t.status IN ('new','open','pending')) FROM organisations o `

var orgSorts = map[string]string{"id": "o.id", "name": "o.name COLLATE NOCASE", "plan": "o.plan", "customers": "(SELECT COUNT(*) FROM customers cu WHERE cu.org_id=o.id)"}

func scanOrg(row scanner) (Organisation, error) {
	var o Organisation
	err := row.Scan(&o.ID, &o.Name, &o.Plan, &o.Domain, &o.Customers, &o.Tickets, &o.Open)
	return o, err
}

func listOrganisations(c *Ctx) (any, error) {
	var where []string
	var args []any
	if v := c.query("q"); v != "" {
		where = append(where, `(o.name LIKE ? ESCAPE '\' OR o.domain LIKE ? ESCAPE '\')`)
		args = append(args, likePattern(v), likePattern(v))
	}
	if v := c.query("plan"); v != "" {
		where = append(where, "o.plan=?")
		args = append(args, v)
	}
	page, size, order, err := c.paging(orgSorts, "name", "asc")
	if err != nil {
		return nil, err
	}
	clause := ""
	if len(where) > 0 {
		clause = " WHERE " + strings.Join(where, " AND ")
	}
	var total int
	if err = c.db.QueryRow(`SELECT COUNT(*) FROM organisations o`+clause, args...).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(orgColumns+clause+order+" LIMIT ? OFFSET ?", append(args, size, (page-1)*size)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Organisation{}
	for rows.Next() {
		o, err := scanOrg(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, o)
	}
	return Page[Organisation]{Items: items, Total: total, Page: page, Size: size}, rows.Err()
}

func showOrganisation(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	o, err := scanOrg(c.db.QueryRow(orgColumns+`WHERE o.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(404, "notFound", "That organisation does not exist.")
	}
	return o, err
}

// ---- audit log ----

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

// ---- search (command palette) ----

type searchHit struct {
	Kind  string `json:"kind"`
	ID    int64  `json:"id"`
	Title string `json:"title"`
	Hint  string `json:"hint"`
}

func search(c *Ctx) (any, error) {
	q := c.query("q")
	hits := []searchHit{}
	if length(q) < 2 {
		return map[string]any{"items": hits}, nil
	}
	p := likePattern(q)
	collect := func(kind, sql string, args ...any) error {
		rows, err := c.db.Query(sql, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			h := searchHit{Kind: kind}
			if err = rows.Scan(&h.ID, &h.Title, &h.Hint); err != nil {
				return err
			}
			hits = append(hits, h)
		}
		return rows.Err()
	}
	if strings.HasPrefix(q, "#") {
		if n, err := strconv.ParseInt(q[1:], 10, 64); err == nil {
			if err = collect("ticket", `SELECT id,subject,status FROM tickets WHERE id=?`, n); err != nil {
				return nil, err
			}
		}
	}
	if err := collect("ticket", `SELECT id,subject,status FROM tickets WHERE subject LIKE ? ESCAPE '\' ORDER BY id DESC LIMIT 6`, p); err != nil {
		return nil, err
	}
	if err := collect("customer", `SELECT cu.id,cu.name,cu.email FROM customers cu WHERE cu.name LIKE ? ESCAPE '\' OR cu.email LIKE ? ESCAPE '\' ORDER BY cu.name LIMIT 5`, p, p); err != nil {
		return nil, err
	}
	if err := collect("organisation", `SELECT id,name,plan FROM organisations WHERE name LIKE ? ESCAPE '\' ORDER BY name LIMIT 4`, p); err != nil {
		return nil, err
	}
	return map[string]any{"items": hits}, nil
}
