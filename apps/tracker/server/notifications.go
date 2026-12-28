package main

import (
	"database/sql"
	"regexp"
	"strings"
)

// Notifications of the signed-in person only (plan sections 3 and 6): one item per issue with the
// latest sentence, the count of unread rows and up to three actor names. Marking read or dismissing
// takes issue ids (or all) and covers every row of those issues.

// notificationKinds are the kinds a person can switch off; a missing row means switched on.
var notificationKinds = []string{"assigned", "mention", "comment", "change", "blocker", "sprint"}

// NotificationItem is one issue's worth of rows.
type NotificationItem struct {
	ID       int64    `json:"id"` // the newest row of the group
	Issue    *int64   `json:"issue"`
	Key      string   `json:"key"`
	Kind     string   `json:"kind"`
	Title    string   `json:"title"`
	To       string   `json:"to"` // where a "change" moved the issue: the status's name, or the sprint's
	At       Moment   `json:"at"`
	Unread   int      `json:"unread"` // rows not read in the group
	Count    int      `json:"count"`  // rows in the group
	Actors   []string `json:"actors"` // up to three names, newest first
	Mentions bool     `json:"mentions"`
}

// unreadItems counts the groups with an unread row: the number the bell and the Inbox entry show.
func unreadItems(db DB, user int64) int {
	var n int
	shown, args := shownNotifications(db, user, "n")
	_ = db.QueryRow(`SELECT count(*) FROM (SELECT 1 FROM notifications n WHERE n.user=? AND n.read_at='' AND n.dismissed_at='' AND `+shown+` GROUP BY COALESCE(n.issue,-n.id))`, append([]any{user}, args...)...).Scan(&n)
	return n
}

func (s *Server) listNotifications(c *Ctx) (any, error) {
	onlyUnread := c.Param("unread") == "1"
	shown, args := shownNotifications(c.DB, c.User.ID, "n")
	// A row of before the names were written has the status key in its title: the name is looked up.
	rows, err := c.DB.Query(`SELECT n.id,n.issue,n.kind,n.title,n.body,n.at,n.read_at,COALESCE(a.name,''),
 COALESCE((SELECT w.name FROM issues i JOIN workflow_statuses w ON w.project=i.project WHERE i.id=n.issue AND n.kind='change' AND w.key=substr(n.title,instr(n.title,?)+length(?))),'')
 FROM notifications n LEFT JOIN users a ON a.id=n.actor
 WHERE n.user=? AND n.dismissed_at='' AND `+shown+` ORDER BY n.id DESC LIMIT 600`, append([]any{movedTo, movedTo, c.User.ID}, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []*NotificationItem{}
	byGroup := map[int64]*NotificationItem{}
	for rows.Next() {
		var id int64
		var issue sql.NullInt64
		var kind, title, body, at, readAt, actor, status string
		if err = rows.Scan(&id, &issue, &kind, &title, &body, &at, &readAt, &actor, &status); err != nil {
			return nil, err
		}
		group := -id
		if issue.Valid {
			group = issue.Int64
		}
		it := byGroup[group]
		if it == nil {
			it = &NotificationItem{ID: id, Kind: kind, Title: title, Key: body, At: Moment(at), Actors: []string{}}
			if key, to, moved := strings.Cut(title, movedTo); moved && kind == "change" {
				if status != "" {
					to = status
				}
				it.Title, it.To = key+movedTo+to, to
			}
			if issue.Valid {
				v := issue.Int64
				it.Issue = &v
			}
			byGroup[group] = it
			items = append(items, it)
		}
		it.Count++
		if readAt == "" {
			it.Unread++
		}
		if kind == "mention" {
			it.Mentions = true
		}
		if actor != "" && len(it.Actors) < 3 && !hasString(it.Actors, actor) {
			it.Actors = append(it.Actors, actor)
		}
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	out := []*NotificationItem{}
	for _, it := range items {
		if !onlyUnread || it.Unread > 0 {
			out = append(out, it)
		}
		if len(out) == 50 {
			break
		}
	}
	return map[string]any{"items": out, "total": len(out), "unread": unreadItems(c.DB, c.User.ID)}, nil
}

func hasString(list []string, v string) bool {
	for _, s := range list {
		if s == v {
			return true
		}
	}
	return false
}

type notificationTarget struct {
	Issues []int64 `json:"issues"`
	IDs    []int64 `json:"ids"` // rows that belong to no issue
	All    bool    `json:"all"`
}

// markNotifications sets one of the two stamp columns (read_at, dismissed_at) on the caller's rows.
func (s *Server) markNotifications(c *Ctx, column, summary string) (any, error) {
	var in notificationTarget
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if !in.All && len(in.Issues) == 0 && len(in.IDs) == 0 {
		return nil, c.Invalid("issues", "Name the issues, or send all.", "Oppgi sakene, eller send all.")
	}
	at := stamp(c.Now())
	q := `UPDATE notifications SET ` + column + `=? WHERE user=? AND ` + column + `=''`
	args := []any{at, c.User.ID}
	if !in.All {
		q += ` AND (issue IN (` + placeholders(len(in.Issues)) + `) OR id IN (` + placeholders(len(in.IDs)) + `))`
		for _, id := range in.Issues {
			args = append(args, id)
		}
		for _, id := range in.IDs {
			args = append(args, id)
		}
	}
	res, err := c.DB.Exec(q, args...)
	if err != nil {
		return nil, err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return asItIs(c, map[string]any{"changed": 0, "unread": unreadItems(c.DB, c.User.ID)}, nil)
	}
	if err = c.Audit("notification."+strings.TrimSuffix(column, "_at"), "notification", c.User.ID, summary, request(c)); err != nil {
		return nil, err
	}
	return map[string]any{"changed": n, "unread": unreadItems(c.DB, c.User.ID)}, nil
}

func (s *Server) readNotifications(c *Ctx) (any, error) {
	return s.markNotifications(c, "read_at", "Marked notifications read")
}

func (s *Server) dismissNotifications(c *Ctx) (any, error) {
	return s.markNotifications(c, "dismissed_at", "Dismissed notifications")
}

// ---- notification settings ----------------------------------------------------------------

func notificationSettings(db DB, user int64) (map[string]bool, error) {
	out := map[string]bool{}
	for _, k := range notificationKinds {
		out[k] = true
	}
	rows, err := db.Query(`SELECT kind,enabled FROM notification_settings WHERE user=?`, user)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var k string
		var on int
		if err = rows.Scan(&k, &on); err != nil {
			return nil, err
		}
		if _, known := out[k]; known {
			out[k] = on != 0
		}
	}
	return out, rows.Err()
}

func (s *Server) getNotificationSettings(c *Ctx) (any, error) {
	return notificationSettings(c.DB, c.User.ID)
}

func (s *Server) putNotificationSettings(c *Ctx) (any, error) {
	var in map[string]bool
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	bad := map[string]string{}
	for k := range in {
		if !hasString(notificationKinds, k) {
			bad[k] = c.Say("Not a kind of notification.", "Ikke en type varsel.")
		}
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	now, err := notificationSettings(c.DB, c.User.ID)
	if err != nil {
		return nil, err
	}
	same := true
	for k, on := range in {
		same = same && now[k] == on
	}
	if same {
		return asItIs(c, now, nil)
	}
	for k, on := range in {
		v := 0
		if on {
			v = 1
		}
		if _, err := c.DB.Exec(`INSERT INTO notification_settings(user,kind,enabled) VALUES(?,?,?) ON CONFLICT(user,kind) DO UPDATE SET enabled=excluded.enabled`, c.User.ID, k, v); err != nil {
			return nil, err
		}
	}
	if err := c.Audit("update", "notification-settings", c.User.ID, "Changed notification settings", request(c)); err != nil {
		return nil, err
	}
	return notificationSettings(c.DB, c.User.ID)
}

// ---- profile ------------------------------------------------------------------------------

// Profile is what a person may change about themselves.
type Profile struct {
	Name    string `json:"name"`
	Title   string `json:"title"`
	Color   string `json:"color"`
	Version int    `json:"version"`
}

var colorRe = regexp.MustCompile(`^#[0-9a-fA-F]{6}$`)

func readProfile(db DB, user int64) (Profile, error) {
	var p Profile
	err := db.QueryRow(`SELECT name,title,color,version FROM users WHERE id=?`, user).Scan(&p.Name, &p.Title, &p.Color, &p.Version)
	return p, err
}

func (s *Server) getProfile(c *Ctx) (any, error) { return readProfile(c.DB, c.User.ID) }

func (s *Server) putProfile(c *Ctx) (any, error) {
	var in struct {
		Name    string `json:"name"`
		Title   string `json:"title"`
		Color   string `json:"color"`
		Version int    `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Name, in.Title = strings.TrimSpace(in.Name), strings.TrimSpace(in.Title)
	f := c.Fields()
	if n := len([]rune(in.Name)); n < 1 || n > 80 {
		f.Add("name", "Enter a name of 1 to 80 characters.", "Skriv et navn på 1 til 80 tegn.")
	}
	if len([]rune(in.Title)) > 80 {
		f.Add("title", "A title has at most 80 characters.", "En tittel har høyst 80 tegn.")
	}
	if in.Color != "" && !colorRe.MatchString(in.Color) {
		f.Add("color", "Use a colour like #2f6fdd.", "Bruk en farge som #2f6fdd.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE users SET name=?,title=?,color=?,version=version+1 WHERE id=? AND version=?`, in.Name, in.Title, in.Color, c.User.ID, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		cur, _ := readProfile(c.DB, c.User.ID)
		p := c.Fail(409, "conflict", "Your profile changed after you opened it.", "Profilen din ble endret etter at du åpnet den.")
		p.Current = cur
		return nil, p
	}
	if err = c.Audit("update", "user", c.User.ID, "Changed own profile", request(c)); err != nil {
		return nil, err
	}
	return readProfile(c.DB, c.User.ID)
}
