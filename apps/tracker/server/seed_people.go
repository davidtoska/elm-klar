package main

import "fmt"

// Demo sign-in personas (section 2 of the plan). The passwords are documented in README.md and
// follow tracker-<role>-<n>; only these people can sign in. Liam is a seeded reporter without one.
// The first five keep their positions: the saved views belong to ids 1 and 3.
var demoUsers = []struct{ Name, Email, Role, Password, Title string }{
	{"Ada Nilsen", "ada@northwind.test", roleAdmin, "tracker-admin-1", "Workspace administrator"},
	{"Ivar Berg", "ivar@northwind.test", roleLead, "tracker-lead-1", "Engineering lead"},
	{"Mia Dahl", "mia@northwind.test", roleMember, "tracker-member-1", "Developer"},
	{"Ola Haugen", "ola@northwind.test", roleMember, "tracker-member-2", "Developer"},
	{"Vera Moen", "vera@northwind.test", roleViewer, "tracker-viewer-1", "Auditor"},
	{"Tora Lund", "tora@northwind.test", roleLead, "tracker-lead-2", "Mobile lead"},
	{"Gus Fjeld", "gus@fjordbank.test", roleGuest, "tracker-guest-1", "Customer contact, Fjordbank"},
	{"Hanne Vik", "hanne@nordkraft.test", roleGuest, "tracker-guest-2", "Customer contact, Nordkraft"},
	{"Liam Aasen", "liam@bergenmedia.test", roleGuest, "", "Customer contact, Bergen Media"},
}

// 40 first names, Norwegian and international, with æøå; 30 last names. A pair is unique for the
// first 120 people, and the demo names above are not among the pairs.
var firstNames = []string{"Anna", "Bjørn", "Camilla", "Daniel", "Elin", "Fredrik", "Greta", "Henrik", "Ingrid", "Jonas", "Kari", "Lars", "Marte", "Nils", "Oda", "Per", "Ragnhild", "Sindre", "Unni", "Vegard", "Wilma", "Yngve", "Åse", "Magnus", "Sofie", "Tobias", "Live", "Erik", "Hanna", "Øyvind", "Priya", "Mateo", "Chen", "Fatima", "Jakub", "Lucia", "Omar", "Sven", "Aiko", "Nadia"}
var lastNames = []string{"Berg", "Eide", "Foss", "Nygaard", "Olsen", "Strand", "Solberg", "Vik", "Aas", "Brekke", "Hagen", "Sørensen", "Håland", "Lærum", "Ødegård", "Kvam", "Rønning", "Bakke", "Myhre", "Tveit", "Sæther", "Kristiansen", "Patel", "Garcia", "Novak", "Lindqvist", "Okafor", "Yamada", "Haddad", "Larsen"}

var memberTitles = []string{"Developer", "Designer", "QA engineer", "Product manager", "Support engineer", "Data engineer", "Site reliability engineer"}
var avatarColors = []string{"#2f6fdd", "#6a4fc9", "#d9558c", "#e08a1e", "#1f9d6b", "#0e8aa6", "#c93c3c", "#8a6d3b", "#4b5563", "#7c9a1f"}

type seedUser struct {
	id          int64
	role        string
	name, email string
}

// people inserts the demo personas first, then the rest of the company without passwords: 90
// people in the full seed (the three guests and one deactivated developer among them), 20 in the small one.
func (s *seeder) people() {
	add := func(name, email, role, title, hash string) {
		id := s.exec(`INSERT INTO users(workspace,email,name,role,title,color,password_hash) VALUES(1,?,?,?,?,?,?)`, email, name, role, title, avatarColors[len(s.users)%len(avatarColors)], hash)
		u := &seedUser{id, role, name, email}
		s.users = append(s.users, u)
		s.byEmail[email] = u
		if role == roleMember || role == roleLead || role == roleAdmin {
			s.staff = append(s.staff, id)
		}
	}
	for _, u := range demoUsers {
		hash := ""
		if u.Password != "" {
			hash = hashPassword(u.Password)
		}
		add(u.Name, u.Email, u.Role, u.Title, hash)
	}
	for i := 0; i < s.cfg.users()-len(demoUsers); i++ {
		name := firstNames[i%len(firstNames)] + " " + lastNames[(i*7+i/len(firstNames))%len(lastNames)]
		role, title := roleMember, memberTitles[i%len(memberTitles)]
		switch {
		case i%11 == 10:
			role, title = roleViewer, "Stakeholder"
		case i == 7 || i == 23 || i == 41 || i == 60:
			role, title = roleLead, "Team lead"
		}
		add(name, fmt.Sprintf("user%02d@northwind.test", i+1), role, title, "")
	}
	// One developer is deactivated and still owns issues (user05, a member).
	s.exec(`UPDATE users SET active=0, deactivated_at=? WHERE email='user05@northwind.test'`, stamp(s.now.AddDate(0, 0, -20)))
}

// who answers a person by e-mail; the demo personas always exist.
func (s *seeder) who(email string) int64 { return s.byEmail[email].id }
