package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type teamMember struct {
	UserID int64  `json:"userId"`
	Name   string `json:"name"`
	IsLead bool   `json:"isLead"`
}

type teamRow struct {
	ID       int64        `json:"id"`
	Key      string       `json:"key"`
	Name     string       `json:"name"`
	ColorHex string       `json:"colorHex"`
	Version  int          `json:"version"`
	Members  []teamMember `json:"members"`
}

// allTeams lists the teams with their active members, leads first.
func allTeams(db DB) ([]teamRow, error) {
	rows, err := db.Query(`SELECT id,key,name,color_hex,version FROM teams ORDER BY name`)
	if err != nil {
		return nil, err
	}
	out := []teamRow{}
	for rows.Next() {
		t := teamRow{Members: []teamMember{}}
		if err = rows.Scan(&t.ID, &t.Key, &t.Name, &t.ColorHex, &t.Version); err != nil {
			rows.Close()
			return nil, err
		}
		out = append(out, t)
	}
	rows.Close()
	for i := range out {
		m, err := db.Query(`SELECT u.id,u.name,tm.is_lead FROM team_members tm JOIN users u ON u.id=tm.user_id WHERE tm.team_id=? AND u.active=1 ORDER BY tm.is_lead DESC, u.name`, out[i].ID)
		if err != nil {
			return nil, err
		}
		for m.Next() {
			var x teamMember
			if err = m.Scan(&x.UserID, &x.Name, &x.IsLead); err != nil {
				m.Close()
				return nil, err
			}
			out[i].Members = append(out[i].Members, x)
		}
		m.Close()
	}
	return out, nil
}

func (s *Server) listTeams(c *Ctx) (any, error) {
	teams, err := allTeams(c.DB)
	return map[string]any{"items": teams}, err
}

type userRow struct {
	ID       int64  `json:"id"`
	Name     string `json:"name"`
	Email    string `json:"email,omitempty"`
	Role     string `json:"role"`
	Title    string `json:"title"`
	TimeZone string `json:"timeZone"`
	Active   bool   `json:"active"`
	Version  int    `json:"version"`
	// LastSignIn is the moment of the person's latest sign-in, nil when they never signed in.
	LastSignIn *int64     `json:"lastSignIn"`
	Teams      []UserTeam `json:"teams"`
	// Duties is filled for one person (GET /users/{id}): the schedules and policies that count on them.
	Duties []dutyOut `json:"duties,omitempty"`
}

// listUsers is GET /users. With active=1 it is the picker everyone who reads services may ask for
// (no email). Without it, every user with email, which needs user.admin.
func (s *Server) listUsers(c *Ctx) (any, error) {
	activeOnly := c.Param("active") == "1"
	if !activeOnly {
		if err := c.Require("user.admin"); err != nil {
			return nil, err
		}
	}
	l := &klar.List{
		Columns: `id,name,email,role,title,time_zone,active,version,` + lastSignInColumn, From: "users", Key: "id",
		Sorts: map[string]string{"name": "name COLLATE NOCASE", "role": "role", "title": "title", "email": "email", "lastSignIn": lastSignInColumn},
		Sort:  "name",
	}
	if activeOnly {
		l.Where("active=1")
	}
	roles, err := c.Values("role", roleAdmin, roleLead, roleEngineer, roleComms, roleViewer)
	if err != nil {
		return nil, err
	}
	klar.In(l, "role", roles)
	if activeOnly {
		l.Search(c.Param("q"), "name", "title")
	} else {
		l.Search(c.Param("q"), "name", "title", "email")
		if err = c.ruleList(l, userFields); err != nil {
			return nil, err
		}
	}
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) {
		var u userRow
		var last sql.NullString
		if err := rows.Scan(&u.ID, &u.Name, &u.Email, &u.Role, &u.Title, &u.TimeZone, &u.Active, &u.Version, &last); err != nil {
			return nil, err
		}
		if last.Valid {
			ms := stampMillis(last.String)
			u.LastSignIn = &ms
		}
		if activeOnly {
			u.Email = ""
		}
		return u, nil
	})
	if err != nil {
		return nil, err
	}
	items := page.Items.([]any)
	for i, it := range items {
		u := it.(userRow)
		if u.Teams, err = teamsOf(c.DB, u.ID); err != nil {
			return nil, err
		}
		items[i] = u
	}
	return page, nil
}
