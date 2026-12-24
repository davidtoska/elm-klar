package main

import (
	"fmt"
	"strings"
	"testing"
)

// TestMessagesAreNorwegian sends one failing request per area, once with English and once with
// Norwegian in Accept-Language, and wants a different sentence back for the second, with no
// English left in it (S23).
func TestMessagesAreNorwegian(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	ingrid := a.ingrid()
	kari := a.kari()
	areas := []struct {
		area, method, path string
		body               any
		cookie             string
		status             int
	}{
		{"session", "POST", "/api/session", map[string]string{"email": "", "password": ""}, "", 422},
		{"students", "POST", "/api/students", map[string]string{}, admin, 422},
		{"guardians", "POST", "/api/guardians", map[string]string{}, admin, 422},
		{"staff", "POST", "/api/staff", map[string]string{}, admin, 422},
		{"courses", "POST", "/api/courses", map[string]string{}, admin, 422},
		{"administration", "POST", "/api/users", map[string]string{}, admin, 422},
		{"admissions", "POST", "/api/applications", map[string]string{}, admin, 422},
		{"timetable", "GET", "/api/timetable?date=nonsense", nil, admin, 422},
		{"attendance", "GET", "/api/attendance/log?from=nonsense", nil, admin, 422},
		{"gradebook", "PUT", "/api/sections/1/scores", map[string]string{}, ingrid, 0},
		{"portal", "POST", "/api/portal/children/999999/absence", map[string]string{}, kari, 0},
	}
	for _, c := range areas {
		en := a.do(c.method, c.path, c.body, opts{cookie: c.cookie, lang: "en"})
		nb := a.do(c.method, c.path, c.body, opts{cookie: c.cookie, lang: "nb"})
		if en.status < 400 || en.status != nb.status || (c.status != 0 && en.status != c.status) {
			t.Errorf("%s: statuses en %d nb %d: %s", c.area, en.status, nb.status, nb.body)
			continue
		}
		if en.json()["message"] == nb.json()["message"] {
			t.Errorf("%s: the message is the same in both languages: %s", c.area, nb.body)
		}
		if strings.TrimSpace(fmt.Sprint(nb.json()["message"])) == "" {
			t.Errorf("%s: no message: %s", c.area, nb.body)
		}
		if ef, ok := en.json()["fields"].(map[string]any); ok {
			nf, _ := nb.json()["fields"].(map[string]any)
			for k, v := range ef {
				if nf[k] == v {
					t.Errorf("%s: field %s reads the same in both languages: %v", c.area, k, v)
				}
			}
		}
	}
}
