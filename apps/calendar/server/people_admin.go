package main

// N13b: the directory as an administrator changes it: a new person, a role, a manager, and leaving
// the company. Rule R13: somebody who still organises coming meetings is not deactivated before
// the meetings are given to the manager or cancelled. Nobody changes their own role or account.

import (
	"database/sql"
	"strings"
	"unicode/utf8"
)

func init() {
	routes := []route{
		{kindWrite, "POST", "/api/people", "people.manage", createPersonRoute},
		{kindWrite, "PATCH", "/api/people/{email}", "people.manage", patchPersonRoute},
		{kindRead, "GET", "/api/people/{email}/offboard", "people.manage", offboardPlanRoute},
		{kindWrite, "POST", "/api/people/{email}/offboard", "people.manage", offboardRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

const nameLimit = 100

func validName(name string) bool {
	return name != "" && utf8.RuneCountInString(name) <= nameLimit
}

// managerField checks a manager: nobody, or an active person who is not the one they lead.
func managerField(c *Ctx, manager, email string) (string, error) {
	if manager == "" {
		return "", nil
	}
	if manager == email {
		return c.say("ownManager"), nil
	}
	var active int
	err := c.tx.QueryRow("SELECT active FROM work_employees WHERE email=?", manager).Scan(&active)
	if err != nil && err != sql.ErrNoRows {
		return "", err
	}
	if active == 0 {
		return c.say("unknownPerson"), nil
	}
	return "", nil
}

func createPersonRoute(c *Ctx) (any, error) {
	var in struct {
		Name       string `json:"name"`
		Email      string `json:"email"`
		Title      string `json:"title"`
		Department string `json:"department"`
		Site       string `json:"site"`
		Role       string `json:"role"`
		Manager    string `json:"manager"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	for _, text := range []*string{&in.Name, &in.Title, &in.Department, &in.Site} {
		*text = strings.TrimSpace(*text)
	}
	in.Email, in.Manager = strings.ToLower(strings.TrimSpace(in.Email)), strings.ToLower(strings.TrimSpace(in.Manager))
	fields := map[string]string{}
	if !validName(in.Name) {
		fields["name"] = c.say("nameLength", nameLimit)
	}
	if utf8.RuneCountInString(in.Title) > nameLimit {
		fields["title"] = c.say("nameLength", nameLimit)
	}
	if !validName(in.Department) {
		fields["department"] = c.say("fieldRequired")
	}
	if !oneOf(in.Role, organisationRoles) {
		fields["role"] = c.say("fieldInvalid")
	}
	zone := ""
	if err := c.tx.QueryRow("SELECT zone FROM sites WHERE id=?", in.Site).Scan(&zone); err == sql.ErrNoRows {
		fields["site"] = c.say("fieldInvalid")
	} else if err != nil {
		return nil, err
	}
	if !emailPattern.MatchString(in.Email) || len(in.Email) > 200 {
		fields["email"] = c.say("emailInvalid")
	} else {
		var taken int
		if err := c.tx.QueryRow("SELECT (SELECT COUNT(*) FROM work_employees WHERE email=?)+(SELECT COUNT(*) FROM users WHERE email=?)", in.Email, in.Email).Scan(&taken); err != nil {
			return nil, err
		}
		if taken > 0 {
			fields["email"] = c.say("personExists")
		}
	}
	problem, err := managerField(c, in.Manager, in.Email)
	if err != nil {
		return nil, err
	}
	if problem != "" {
		fields["manager"] = problem
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if _, err = c.tx.Exec("INSERT INTO work_employees(email,name,role,department,title,site_id,zone,manager_email) VALUES(?,?,?,?,?,?,?,?)",
		in.Email, in.Name, in.Role, in.Department, in.Title, in.Site, zone, in.Manager); err != nil {
		return nil, err
	}
	changes := []object{}
	for _, field := range [][2]string{{"name", in.Name}, {"title", in.Title}, {"department", in.Department}, {"site", in.Site}, {"role", in.Role}, {"manager", in.Manager}} {
		if field[1] != "" {
			changes = append(changes, object{"field": field[0], "from": "", "to": field[1]})
		}
	}
	if err = c.audit("person.create", "person", in.Email, "Added "+in.Name, object{"changes": changes}); err != nil {
		return nil, err
	}
	p, err := personByEmail(c, in.Email)
	if err != nil {
		return nil, err
	}
	c.status = 201
	return object{"item": p.detail(c)}, nil
}

// otherPerson is the person a write is about; the caller's own account is refused.
func otherPerson(c *Ctx) (*person, error) {
	p, err := personByEmail(c, c.params["email"])
	if err != nil {
		return nil, err
	}
	if strings.EqualFold(p.Email, c.user.Email) {
		return nil, newProblem(403, "ownRole", c.say("ownRole"))
	}
	return p, nil
}

func personVersion(c *Ctx, p *person, version *int) error {
	if version == nil {
		return fieldProblem(c, map[string]string{"version": c.say("versionRequired")})
	}
	if *version != p.Version {
		conflict := newProblem(409, "conflict", c.say("conflict"))
		conflict.Current = p.detail(c)
		return conflict
	}
	return nil
}

func patchPersonRoute(c *Ctx) (any, error) {
	var in struct {
		Role    *string `json:"role"`
		Manager *string `json:"manager"`
		Active  *bool   `json:"active"`
		Version *int    `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := otherPerson(c)
	if err != nil {
		return nil, err
	}
	fields, changes := map[string]string{}, []object{}
	role, manager, active := p.Role, p.Manager, p.Active
	if in.Role != nil {
		if !oneOf(*in.Role, organisationRoles) {
			fields["role"] = c.say("fieldInvalid")
		}
		if role = *in.Role; role != p.Role {
			changes = append(changes, object{"field": "role", "from": p.Role, "to": role})
		}
	}
	if in.Manager != nil {
		manager = strings.ToLower(strings.TrimSpace(*in.Manager))
		if manager != p.Manager {
			problem, err := managerField(c, manager, p.Email)
			if err != nil {
				return nil, err
			}
			if problem != "" {
				fields["manager"] = problem
			}
			changes = append(changes, object{"field": "manager", "from": p.Manager, "to": manager})
		}
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if err = personVersion(c, p, in.Version); err != nil {
		return nil, err
	}
	if in.Active != nil && *in.Active != p.Active {
		active = *in.Active
		changes = append(changes, object{"field": "active", "from": p.Active, "to": active})
		if !active {
			held, err := heldBy(c, p.Email)
			if err != nil {
				return nil, err
			}
			if len(held.meetings) > 0 {
				problem := newProblem(409, "holdsMeetings", c.sayCount("holdsMeetings", len(held.meetings), p.Name, len(held.meetings)))
				problem.Current = p.detail(c)
				return nil, problem
			}
		}
	}
	if len(changes) == 0 {
		return object{"item": p.detail(c)}, nil
	}
	if err = setPerson(c, p, role, manager, active); err != nil {
		return nil, err
	}
	if err = c.audit("person.update", "person", p.Email, "Changed "+p.Name, object{"changes": changes}); err != nil {
		return nil, err
	}
	if p, err = personByEmail(c, p.Email); err != nil {
		return nil, err
	}
	return object{"item": p.detail(c)}, nil
}

// setPerson stores the changed columns. Who is no longer active is signed out everywhere.
func setPerson(c *Ctx, p *person, role, manager string, active bool) error {
	if _, err := c.tx.Exec("UPDATE work_employees SET role=?,manager_email=?,active=?,version=version+1 WHERE email=?", role, manager, boolInt(active), p.Email); err != nil {
		return err
	}
	if active {
		return nil
	}
	_, err := c.tx.Exec("DELETE FROM sessions WHERE email=?", p.Email)
	return err
}
