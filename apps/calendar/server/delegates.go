package main

// E5: delegates. A person names somebody who keeps their calendar for them: the delegate may write in
// it, sees all of it, and answers invitations in the person's name (`for` on the reply routes and on
// api/occurrences). What a delegate does says so everywhere: "Cleo Berg for Bob Hansen" in the
// notifications, in the history of the event and in the audit log.
//
// The writer role comes from the ordinary sharing rule of the calendar, so every older route knows it.
// Who takes that rule away in the sharing dialog has ended the delegation too.

import (
	"database/sql"
	"encoding/json"
	"strings"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/delegates", "calendar.read", delegatesRoute},
		{kindWrite, "POST", "/api/delegates", "calendar.write", addDelegateRoute},
		{kindWrite, "DELETE", "/api/delegates/{email}", "calendar.write", removeDelegateRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

const delegateLimit = 10

// delegations joins the rows that count: the delegate still has the calendar, and both are active.
const delegations = ` FROM delegates d
JOIN calendar_acl a ON a.calendar_id=d.owner_email AND a.scope_type='user' AND a.scope_value=d.delegate_email AND a.role IN ('writer','owner')
LEFT JOIN work_employees o ON o.email=d.owner_email LEFT JOIN work_employees e ON e.email=d.delegate_email
WHERE COALESCE(o.active,1)=1 AND COALESCE(e.active,1)=1 `

func nameOfUser(tx *sql.Tx, email string) (string, error) {
	var name string
	err := tx.QueryRow("SELECT COALESCE(json_extract(record,'$.name'),'') FROM users WHERE email=?", email).Scan(&name)
	if err == sql.ErrNoRows {
		return email, nil
	}
	return first(name, email), err
}

// ownerActedFor is the owner email may act for, or nil when that person has not named them.
func ownerActedFor(tx *sql.Tx, email, owner string) (*principal, error) {
	var n int
	if err := tx.QueryRow("SELECT COUNT(*)"+delegations+"AND d.owner_email=? AND d.delegate_email=?", owner, email).Scan(&n); err != nil || n == 0 {
		return nil, err
	}
	name, err := nameOfUser(tx, owner)
	return &principal{Email: owner, Name: name}, err
}

// person is who the request is about: the owner a delegate acts for, otherwise the caller.
func (c *Ctx) person() *principal {
	if c.behalf != nil {
		return c.behalf
	}
	return c.user
}

// by is how the others hear who did it. The word is the same in both languages.
func (c *Ctx) by() string {
	if c.behalf != nil {
		return c.user.Name + " for " + c.behalf.Name
	}
	return c.user.Name
}

// actFor makes the rest of the request one in the name of email. Empty is the caller.
func (c *Ctx) actFor(email string) error {
	email = strings.ToLower(strings.TrimSpace(email))
	if email == "" || email == c.user.Email {
		return nil
	}
	owner, err := ownerActedFor(c.tx, c.user.Email, email)
	if err != nil {
		return err
	}
	if owner == nil {
		return newProblem(403, "notDelegate", c.say("notDelegate"))
	}
	c.behalf = owner
	return nil
}

// actForCalendar does the same for a write in the calendar of a person the caller is a delegate of.
func (c *Ctx) actForCalendar(cal *calendar) (err error) {
	if c.behalf == nil && cal.ID != c.user.Email && personalCalendar(cal.ID) {
		c.behalf, err = ownerActedFor(c.tx, c.user.Email, cal.ID)
	}
	return err
}

// actorOf is the name of an audit row, with whom it was done for.
func actorOf(name, detail string) string {
	var parsed struct {
		OnBehalfOf struct {
			Name string `json:"name"`
		} `json:"onBehalfOf"`
	}
	if json.Unmarshal([]byte(detail), &parsed) == nil && parsed.OnBehalfOf.Name != "" {
		return name + " for " + parsed.OnBehalfOf.Name
	}
	return name
}

// delegateRows lists the delegates of email, or, with owners, the people email acts for.
func delegateRows(tx *sql.Tx, email string, owners bool) ([]object, error) {
	mine, other, title := "d.owner_email", "d.delegate_email", "e.title"
	if owners {
		mine, other, title = other, mine, "o.title"
	}
	rows, err := tx.Query("SELECT "+other+",COALESCE((SELECT json_extract(u.record,'$.name') FROM users u WHERE u.email="+other+"),"+other+"),COALESCE("+title+",''),d.created_utc"+
		delegations+"AND "+mine+"=? ORDER BY 2 COLLATE NOCASE,"+other, email)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []object{}
	for rows.Next() {
		var address, name, title string
		var since int64
		if err = rows.Scan(&address, &name, &title, &since); err != nil {
			return nil, err
		}
		items = append(items, object{"email": address, "name": name, "title": title, "sinceMs": since * 1000})
	}
	return items, rows.Err()
}

func delegatesView(c *Ctx) (any, error) {
	mine, err := delegateRows(c.tx, c.user.Email, false)
	if err != nil {
		return nil, err
	}
	acts, err := delegateRows(c.tx, c.user.Email, true)
	return object{"items": mine, "actsFor": acts}, err
}

func delegatesRoute(c *Ctx) (any, error) { return delegatesView(c) }

// userRole is the role a calendar's own rules give one person, without the rules for everybody.
func userRole(cal *calendar, email string) string {
	for _, r := range cal.ACL {
		if scope := obj(r["scope"]); str(scope["type"]) == "user" && str(scope["value"]) == email {
			return str(r["role"])
		}
	}
	return ""
}

// setUserRole writes that rule; an empty role takes it away.
func setUserRole(tx *sql.Tx, cal *calendar, email, role string) error {
	rules := []object{}
	for _, r := range cal.ACL {
		if scope := obj(r["scope"]); str(scope["type"]) != "user" || str(scope["value"]) != email {
			rules = append(rules, r)
		}
	}
	if role != "" {
		rules = append(rules, object{"id": "user:" + email, "role": role, "scope": object{"type": "user", "value": email}})
	}
	cal.ACL, cal.Etag = rules, etag()
	return putCalendarRow(tx, cal, "personal")
}

func addDelegateRoute(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	email, me := strings.ToLower(strings.TrimSpace(in.Email)), c.user.Email
	refuse := func(key string, args ...any) (any, error) {
		return nil, fieldProblem(c, map[string]string{"email": c.say(key, args...)})
	}
	if email == "" {
		return refuse("fieldRequired")
	}
	if email == me {
		return refuse("delegateSelf")
	}
	var role, raw string
	var active int
	err := c.tx.QueryRow("SELECT e.role,e.active,u.record FROM work_employees e JOIN users u ON u.email=e.email WHERE e.email=?", email).Scan(&role, &active, &raw)
	if err == sql.ErrNoRows || (err == nil && active == 0) {
		return refuse("delegateNoAccount")
	}
	if err != nil {
		return nil, err
	}
	if !roleHolds(role, "calendar.write") {
		return refuse("delegateMayNotWrite")
	}
	now, err := delegateRows(c.tx, me, false)
	if err != nil {
		return nil, err
	}
	for _, d := range now {
		if d["email"] == email {
			return refuse("delegateExists")
		}
	}
	if len(now) >= delegateLimit {
		return refuse("delegateLimit", delegateLimit)
	}
	cal, err := calendarByID(c.tx, me)
	if err == sql.ErrNoRows {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	if err != nil {
		return nil, err
	}
	prior := userRole(cal, email)
	if roleRank[prior] < roleRank["writer"] {
		if err = setUserRole(c.tx, cal, email, "writer"); err != nil {
			return nil, err
		}
	}
	// A row that stopped counting keeps no older role than the one of today.
	if _, err = c.tx.Exec("INSERT OR REPLACE INTO delegates(owner_email,delegate_email,prior_role,created_utc) VALUES(?,?,?,?)", me, email, prior, c.now().Unix()); err != nil {
		return nil, err
	}
	name, err := nameOfUser(c.tx, email)
	if err != nil {
		return nil, err
	}
	if err = c.audit("delegate.add", "calendar", me, "Named "+name+" as delegate", object{"changes": []object{{"field": "delegate", "from": "", "to": email}}}); err != nil {
		return nil, err
	}
	if err = notifyCode(c, email, "delegate.added", "", 0, object{"by": c.user.Name, "title": ""}); err != nil {
		return nil, err
	}
	c.status = 201
	return delegatesView(c)
}

// removeDelegateRoute ends a delegation: the calendar is shared again as it was before. The owner ends
// it with the delegate's address, and a delegate steps down with the owner's.
func removeDelegateRoute(c *Ctx) (any, error) {
	other := strings.ToLower(c.params["email"])
	pairs := [][2]string{{c.user.Email, other}, {other, c.user.Email}} // owner, delegate
	// Two people may be each other's delegates: side says which of the two ends.
	switch c.r.URL.Query().Get("side") {
	case "own":
		pairs = pairs[:1]
	case "others":
		pairs = pairs[1:]
	}
	for _, pair := range pairs {
		var prior string
		err := c.tx.QueryRow("SELECT d.prior_role"+delegations+"AND d.owner_email=? AND d.delegate_email=?", pair[0], pair[1]).Scan(&prior)
		if err == sql.ErrNoRows {
			continue
		}
		if err != nil {
			return nil, err
		}
		cal, err := calendarByID(c.tx, pair[0])
		if err != nil {
			return nil, err
		}
		if userRole(cal, pair[1]) != prior {
			if err = setUserRole(c.tx, cal, pair[1], prior); err != nil {
				return nil, err
			}
		}
		if _, err = c.tx.Exec("DELETE FROM delegates WHERE owner_email=? AND delegate_email=?", pair[0], pair[1]); err != nil {
			return nil, err
		}
		name, err := nameOfUser(c.tx, pair[1])
		if err != nil {
			return nil, err
		}
		if err = c.audit("delegate.remove", "calendar", pair[0], "Ended the delegation of "+name, object{"changes": []object{{"field": "delegate", "from": pair[1], "to": ""}}}); err != nil {
			return nil, err
		}
		return delegatesView(c)
	}
	return nil, newProblem(404, "notFound", c.say("notFound"))
}

// delegates is the seed (gate delegates-v1): Frida keeps Dana's calendar.
func (m *meetingSeeder) delegates(seedSpec) error {
	dana, found, err := m.personaOf("dana@example.com")
	if err != nil || !found {
		return err
	}
	frida, found, err := m.personaOf("frida@example.com")
	if err != nil || !found {
		return err
	}
	cal, err := calendarByID(m.tx, dana.email)
	if err != nil {
		return err
	}
	prior := userRole(cal, frida.email)
	if err = setUserRole(m.tx, cal, frida.email, "writer"); err != nil {
		return err
	}
	_, err = m.tx.Exec("INSERT INTO delegates(owner_email,delegate_email,prior_role,created_utc) VALUES(?,?,?,?)", dana.email, frida.email, prior, m.now.AddDate(0, -1, 0).Unix())
	return err
}
