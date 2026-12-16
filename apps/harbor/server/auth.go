package main

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// hashPassword and verifyPassword are klar-go's (same pbkdf2 text format, so stored hashes
// keep working); test files lower klar.PasswordRounds (COMMON 1.5).
func hashPassword(password string) string { return klar.HashPassword(password) }

func verifyPassword(password, stored string) bool { return klar.CheckPassword(password, stored) }

// A sign-in for an unknown address costs one hash too, so timing does not show which accounts
// exist. Made on first use, after a test has lowered the rounds.
var unknownAccountHash = sync.OnceValue(func() string { return hashPassword("no such account") })

// throttle allows five failed sign-ins per address inside a minute. It lives on the Server, so
// each test has its own.
type throttle struct {
	mu     sync.Mutex
	failed map[string][]time.Time
}

func (t *throttle) blocked(key string) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	recent := []time.Time{}
	for _, at := range t.failed[key] {
		if clock().Sub(at) < time.Minute {
			recent = append(recent, at)
		}
	}
	t.failed[key] = recent
	return len(recent) >= 5
}

func (t *throttle) fail(key string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.failed[key] = append(t.failed[key], clock())
}

func (t *throttle) clear(key string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.failed, key)
}

// signOut answers DELETE /api/v1/session.
// It ends every klar-go session of the membership (klar.EndSessions): the package ends one
// session only on its own DELETE /api/session.
// KLAR-GO GAP: no exported way to end just the request's session from an application route.
func (c *Ctx) signOut() {
	if a, e := c.s.authenticate(c.r); e == nil {
		if e = klar.EndSessions(c.s.store.db, a.UID); e != nil {
			respondError(c.w, e)
			return
		}
	}
	http.SetCookie(c.w, &http.Cookie{Name: "harbor_session", Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	respond(c.w, 200, Object{"signedOut": true})
}

// isDemoUser reports whether the person is listed by GET /api/v1/demo-users.
func isDemoUser(org, id string) bool {
	for _, u := range demoUsers() {
		if u.Org == org && u.ID == id {
			return true
		}
	}
	return false
}

type demoUser struct {
	ID    string `json:"-"`
	Name  string `json:"name"`
	Email string `json:"email"`
	Role  string `json:"role"`
	Title string `json:"title"`
	Org   string `json:"organisation"`
}

// demoUsers lists the people the sign-in page offers: names, addresses and roles, no passwords.
func demoUsers() []demoUser {
	out := []demoUser{}
	for _, org := range []string{"harbor", "cove"} {
		for _, a := range personas {
			if demoPassword(org, a) != "" {
				out = append(out, demoUser{a.ID, a.Name, demoEmail(org, a), a.Role, personaTitles[a.ID], org})
			}
		}
	}
	return out
}

func (c *Ctx) demoUsers() {
	if !c.s.store.demo {
		respondError(c.w, fail(404, "notFound", "No such API route."))
		return
	}
	respond(c.w, 200, Object{"users": demoUsers(), "organizations": []Option{{"harbor", "Harbor Supply"}, {"cove", "Cove Equipment"}}, "demo": true})
}

// sessionView is the answer of GET /api/v1/session (and of sign-in and the demo switch): the
// actor's fields, flat, then what the client needs to draw itself.
type sessionView struct {
	Actor
	Email         string          `json:"email"`
	Title         string          `json:"title"`
	Warehouses    []string        `json:"warehouses"`
	ApprovalLimit *int64          `json:"approvalLimit"`
	Permissions   []string        `json:"permissions"`
	Preferences   json.RawMessage `json:"preferences"`
	Zone          Object          `json:"zone"`
	Demo          bool            `json:"demo"`
	Organizations []Option        `json:"organizations"`
}

func (s *Server) sessionAnswer(w http.ResponseWriter, a Actor) {
	view, e := s.store.sessionFor(a)
	if e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, view)
}

func (s *Store) sessionFor(a Actor) (sessionView, error) {
	v := sessionView{Actor: a, Demo: s.demo, Warehouses: []string{}, Permissions: permissionsOf(a), Organizations: []Option{}}
	var warehouses, zone string
	var limit sql.NullInt64
	if e := s.db.QueryRow(`SELECT m.email,m.title,m.warehouses,m.approval_limit,o.zone FROM memberships m JOIN organizations o ON o.id=m.org WHERE m.org=? AND m.actor=?`, a.Org, a.ID).Scan(&v.Email, &v.Title, &warehouses, &limit, &zone); e != nil {
		return v, e
	}
	for _, w := range strings.Split(warehouses, ",") {
		if w = strings.TrimSpace(w); w != "" {
			v.Warehouses = append(v.Warehouses, w)
		}
	}
	if limit.Valid {
		v.ApprovalLimit = &limit.Int64
	}
	prefs, e := s.preferencesOf(a)
	if e != nil {
		return v, e
	}
	v.Preferences = prefs
	v.Zone = zoneAnswer(zone, clock())
	rows, e := s.db.Query(`SELECT o.id,o.name FROM memberships m JOIN organizations o ON o.id=m.org WHERE m.email=? AND m.active=1 ORDER BY o.name`, v.Email)
	if e != nil {
		return v, e
	}
	defer rows.Close()
	for rows.Next() {
		var o Option
		if e = rows.Scan(&o.Value, &o.Label); e != nil {
			return v, e
		}
		v.Organizations = append(v.Organizations, o)
	}
	return v, rows.Err()
}

// zoneAnswer gives the client what Time.customZone needs: the zone's name, its offset now and the
// changes of offset (UTC minutes since the epoch, offset in minutes) from two years back to three
// years ahead, newest first.
func zoneAnswer(name string, at time.Time) Object {
	location, e := time.LoadLocation(name)
	if e != nil {
		location = time.UTC
		name = "UTC"
	}
	_, now := at.In(location).Zone()
	type era struct {
		Start  int64 `json:"start"`
		Offset int   `json:"offset"`
	}
	eras := []era{}
	from := at.AddDate(-2, 0, 0).Truncate(time.Hour)
	to := at.AddDate(3, 0, 0)
	_, previous := from.In(location).Zone()
	for t := from; t.Before(to); t = t.Add(time.Hour) {
		if _, offset := t.In(location).Zone(); offset != previous {
			eras = append(eras, era{t.Unix() / 60, offset / 60})
			previous = offset
		}
	}
	sort.Slice(eras, func(i, j int) bool { return eras[i].Start > eras[j].Start })
	_, base := from.In(location).Zone()
	return Object{"name": name, "offset": now / 60, "default": base / 60, "offsets": eras}
}
