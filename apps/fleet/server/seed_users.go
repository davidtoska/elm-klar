package main

import (
	"database/sql"
	"time"
)

// seedUser is one seeded person. Only the eight demo users have a password; System (the
// ticker's actor) and the deactivated former employee have none and cannot sign in.
type seedUser struct {
	email, name, role, password string
	driver                      int64
	depots                      []string // depot codes a dispatcher dispatches for
	inactive                    bool
}

// Demo users (plan section 2). The passwords are synthetic and listed in README.md.
var demoUsers = []seedUser{
	{email: "admin@fleet.test", name: "Ada Admin", role: "admin", password: "fleet-admin-1"},
	{email: "manager@fleet.test", name: "Mats Manager", role: "manager", password: "fleet-manager-1"},
	{email: "dana@fleet.test", name: "Dana Dispatcher", role: "dispatcher", password: "fleet-dispatcher-1", depots: []string{"OSL", "KRS"}},
	{email: "bjorn@fleet.test", name: "Bjørn Berg", role: "dispatcher", password: "fleet-dispatcher-2", depots: []string{"BGO", "SVG"}},
	{email: "mona@fleet.test", name: "Mona Mechanic", role: "mechanic", password: "fleet-mechanic-1"},
	{email: "ola@fleet.test", name: "Ola Hansen", role: "driver", password: "fleet-driver-1", driver: 1},
	{email: "kari@fleet.test", name: "Kari Olsen", role: "driver", password: "fleet-driver-2", driver: 2},
	{email: "viewer@fleet.test", name: "Vera Viewer", role: "viewer", password: "fleet-viewer-1"},
}

var otherUsers = []seedUser{
	{email: "system@fleet.test", name: "System", role: "admin"},
	{email: "former@fleet.test", name: "Frida Former", role: "dispatcher", inactive: true},
}

func demoUserByEmail(email string) (seedUser, bool) {
	for _, u := range demoUsers {
		if u.email == email {
			return u, true
		}
	}
	return seedUser{}, false
}

// ensureUsers inserts every seeded user that is not there yet (by email), with its depots.
// The seed calls it on an empty database; opening an older database under --demo calls it
// too, so users added after the database was seeded appear without a reseed.
func ensureUsers(db querier, created string) error {
	for _, u := range append(append([]seedUser{}, demoUsers...), otherUsers...) {
		var exists int
		if err := db.QueryRow("SELECT COUNT(*) FROM users WHERE email=?", u.email).Scan(&exists); err != nil {
			return err
		}
		if exists > 0 {
			continue
		}
		password := ""
		if u.password != "" {
			password = hashPassword(u.password)
		}
		var driver any
		if u.driver > 0 {
			driver = u.driver
		}
		active := 1
		if u.inactive {
			active = 0
		}
		res, err := db.Exec("INSERT INTO users(email,name,role,password,active,driver_id,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?)",
			u.email, u.name, u.role, password, active, driver, created, created)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		for _, code := range u.depots {
			var depot int64
			err := db.QueryRow("SELECT id FROM depots WHERE code=?", code).Scan(&depot)
			if err == sql.ErrNoRows { // the small seed has two depots only
				continue
			}
			if err != nil {
				return err
			}
			if _, err := db.Exec("INSERT INTO user_depots(user_id,depot_id) VALUES(?,?)", id, depot); err != nil {
				return err
			}
		}
	}
	return nil
}

// seedExistingUsers is called under --demo on a database that already has users.
func (s *Store) seedExistingUsers(now time.Time) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := ensureUsers(tx, now.UTC().Format(time.RFC3339)); err != nil {
		return err
	}
	return tx.Commit()
}
