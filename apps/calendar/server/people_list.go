package main

// N13a: the people directory (the list contract of api/people and its CSV file), one person, and
// the person's own working hours. Everybody signed in may read the directory; nobody but the
// person changes the hours, an administrator neither.

import (
	"database/sql"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
)

const maxHourRows = 21 // three stretches a day

func init() {
	routes := []route{
		// Before {email}: the first pattern that matches answers.
		{kindRead, "GET", "/api/people/export.csv", "export.csv", peopleCSVRoute},
		{kindRead, "GET", "/api/people/{email}", "directory.read", personRoute},
		{kindWrite, "PATCH", "/api/people/{email}/working-hours", permSignedIn, workingHoursRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

const (
	personColumns = `e.email,e.name,e.title,e.department,e.team,e.role,e.site_id,COALESCE(s.name,''),COALESCE(NULLIF(e.zone,''),s.zone,'UTC'),
e.manager_email,COALESCE((SELECT m.name FROM work_employees m WHERE m.email=e.manager_email),''),e.has_calendar,e.active,
EXISTS(SELECT 1 FROM users u WHERE u.email=e.email),e.working_hours,e.version`
	personTables = "work_employees e LEFT JOIN sites s ON s.id=e.site_id"
)

func yesNoColumn(expression string) filterSpec {
	return filterSpec{column: "CASE WHEN " + expression + " THEN 'yes' ELSE 'no' END", allowed: []string{"yes", "no"}}
}

// peopleSpec is the directory as a list. The search folds letters as the guest picker does.
func peopleSpec(c *Ctx) *listSpec {
	l := &listSpec{columns: personColumns, from: personTables, defaultSort: "name", defaultDir: "asc", pk: "e.email",
		sorts: map[string]string{"name": "fold(e.name)", "title": "fold(e.title)", "department": "e.department", "site": "COALESCE(s.name,'')",
			"manager": "(SELECT fold(m.name) FROM work_employees m WHERE m.email=e.manager_email)", "role": "e.role"},
		filters: map[string]filterSpec{
			"department":  {column: "e.department"},
			"site":        {column: "e.site_id"},
			"role":        {column: "e.role", allowed: []string{rAdmin, rManager, rEmployee, rFacilities, rAuditor}},
			"active":      yesNoColumn("e.active=1"),
			"hasCalendar": yesNoColumn("e.has_calendar=1"),
			"hasAccount":  yesNoColumn("EXISTS(SELECT 1 FROM users u WHERE u.email=e.email)"),
		}}
	if q := strings.TrimSpace(c.r.URL.Query().Get("q")); q != "" {
		like := likePattern(q)
		l.and(`(fold(e.name) LIKE ? ESCAPE '\' OR fold(e.email) LIKE ? ESCAPE '\' OR fold(e.title) LIKE ? ESCAPE '\')`, like, like, like)
	}
	return l
}

type person struct {
	Email, Name, Title, Department, Team, Role string
	SiteID, Site, Zone, Manager, ManagerName   string
	HasCalendar, Active, HasAccount            bool
	Hours                                      string
	Version                                    int
}

func scanPerson(row interface{ Scan(...any) error }) (person, error) {
	var p person
	err := row.Scan(&p.Email, &p.Name, &p.Title, &p.Department, &p.Team, &p.Role, &p.SiteID, &p.Site, &p.Zone, &p.Manager, &p.ManagerName,
		&p.HasCalendar, &p.Active, &p.HasAccount, &p.Hours, &p.Version)
	return p, err
}

// view is a row of the list. offsetMinutes is the person's clock against UTC now, so that the
// client shows the time there without knowing every zone.
func (p person) view(c *Ctx) object {
	_, offset := c.now().In(location(p.Zone)).Zone()
	return object{"email": p.Email, "name": p.Name, "title": p.Title, "department": p.Department, "team": p.Team, "role": p.Role,
		"site": object{"id": p.SiteID, "name": p.Site}, "zone": p.Zone, "offsetMinutes": offset / 60,
		"manager": object{"email": p.Manager, "name": p.ManagerName}, "hasCalendar": p.HasCalendar, "hasAccount": p.HasAccount, "active": p.Active}
}

func peopleListRoute(c *Ctx) (any, error) {
	return c.paged(peopleSpec(c), func(rows *sql.Rows) (any, error) {
		p, err := scanPerson(rows)
		return p.view(c), err
	})
}

func peopleCSVRoute(c *Ctx) (any, error) {
	var out strings.Builder
	out.WriteString("\xef\xbb\xbf")
	w := csv.NewWriter(&out)
	_ = w.Write([]string{c.say("csvName"), c.say("csvEmail"), c.say("csvJobTitle"), c.say("csvDepartment"), c.say("csvSite"), c.say("csvZone"), c.say("csvManager"), c.say("csvActive")})
	// The same list, page by page: search, filters and order are those of the screen.
	query := c.r.URL.Query()
	query.Set("pageSize", "200")
	for page, got := 1, 0; ; page++ {
		query.Set("page", strconv.Itoa(page))
		c.r.URL.RawQuery = query.Encode()
		list, err := c.paged(peopleSpec(c), func(rows *sql.Rows) (any, error) { return scanPerson(rows) })
		if err != nil {
			return nil, err
		}
		for _, item := range list.Items {
			p := item.(person)
			active := c.say("csvNo")
			if p.Active {
				active = c.say("csvYes")
			}
			_ = w.Write([]string{csvGuard(p.Name), csvGuard(p.Email), csvGuard(p.Title), csvGuard(p.Department), csvGuard(p.Site), p.Zone, csvGuard(p.ManagerName), active})
		}
		if got += len(list.Items); len(list.Items) == 0 || got >= list.Total {
			break
		}
	}
	w.Flush()
	c.w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	c.w.Header().Set("Content-Disposition", `attachment; filename="people.csv"`)
	return &rawBody{data: []byte(out.String())}, nil
}

func personByEmail(c *Ctx, email string) (*person, error) {
	p, err := scanPerson(c.tx.QueryRow("SELECT "+personColumns+" FROM "+personTables+" WHERE e.email=?", strings.ToLower(strings.TrimSpace(email))))
	if err == sql.ErrNoRows {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	return &p, err
}

type hourRow struct {
	Weekday int    `json:"weekday"`
	From    string `json:"from"`
	To      string `json:"to"`
}

func minuteText(minute int) string { return fmt.Sprintf("%02d:%02d", minute/60, minute%60) }

// detail adds the hours, as rows of the week, and their version. A person who never set any works
// the company's 08:00 to 16:00, as in free/busy.
func (p person) detail(c *Ctx) object {
	hours := map[string][][2]int{}
	_ = json.Unmarshal([]byte(p.Hours), &hours)
	rows := []hourRow{}
	week := schedulePerson{Hours: hours}.week()
	for i, key := range weekdayKeys {
		for _, h := range week[key] {
			rows = append(rows, hourRow{i + 1, minuteText(h[0]), minuteText(h[1])})
		}
	}
	view := p.view(c)
	view["workingHours"], view["hoursSet"], view["version"] = rows, len(hours) > 0, p.Version
	view["me"] = strings.EqualFold(p.Email, c.user.Email)
	return view
}

func personRoute(c *Ctx) (any, error) {
	p, err := personByEmail(c, c.params["email"])
	if err != nil {
		return nil, err
	}
	return object{"item": p.detail(c)}, nil
}

// minuteOf reads "HH:MM"; an end may be 24:00.
func minuteOf(text string, end bool) (int, bool) {
	if end && text == "24:00" {
		return 1440, true
	}
	at, err := time.Parse("15:04", text)
	return at.Hour()*60 + at.Minute(), err == nil && len(text) == 5
}

// readHours checks the rows and gives them back as they are stored: every weekday is there, so
// that a week without any hours is a choice and not "never set".
func readHours(c *Ctx, in []hourRow) (map[string][][2]int, map[string]string) {
	fields := map[string]string{}
	week := map[string][][2]int{}
	for _, key := range weekdayKeys {
		week[key] = [][2]int{}
	}
	if len(in) > maxHourRows {
		fields["hours"] = c.say("tooManyHours", maxHourRows)
		return week, fields
	}
	for i, row := range in {
		path := fmt.Sprintf("hours.%d.", i)
		from, okFrom := minuteOf(row.From, false)
		to, okTo := minuteOf(row.To, true)
		switch {
		case row.Weekday < 1 || row.Weekday > 7:
			fields[path+"weekday"] = c.say("fieldInvalid")
			continue
		case !okFrom:
			fields[path+"from"] = c.say("clockRequired")
			continue
		case !okTo:
			fields[path+"to"] = c.say("clockRequired")
			continue
		case to <= from:
			fields[path+"to"] = c.say("rangeOrder")
			continue
		}
		key := weekdayKeys[row.Weekday-1]
		for _, h := range week[key] {
			if from < h[1] && h[0] < to {
				fields[path+"from"] = c.say("hoursOverlap", minuteText(h[0]), minuteText(h[1]))
			}
		}
		week[key] = append(week[key], [2]int{from, to})
	}
	for _, list := range week {
		sort.Slice(list, func(i, j int) bool { return list[i][0] < list[j][0] })
	}
	return week, fields
}

func workingHoursRoute(c *Ctx) (any, error) {
	if !strings.EqualFold(c.params["email"], c.user.Email) {
		return nil, newProblem(403, "ownOnly", c.say("ownHoursOnly"))
	}
	var in struct {
		Hours   []hourRow `json:"hours"`
		Version *int      `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := personByEmail(c, c.user.Email)
	if err != nil {
		return nil, err
	}
	week, fields := readHours(c, in.Hours)
	if in.Version == nil {
		fields["version"] = c.say("versionRequired")
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if *in.Version != p.Version {
		conflict := newProblem(409, "conflict", c.say("conflict"))
		conflict.Current = p.detail(c)
		return nil, conflict
	}
	raw, err := json.Marshal(week)
	if err != nil {
		return nil, err
	}
	if _, err = c.tx.Exec("UPDATE work_employees SET working_hours=?,version=version+1 WHERE email=?", string(raw), p.Email); err != nil {
		return nil, err
	}
	before := json.RawMessage(p.Hours)
	if err = c.audit("person.workingHours", "person", p.Email, "Changed own working hours", object{"changes": []object{{"field": "workingHours", "from": before, "to": week}}}); err != nil {
		return nil, err
	}
	p.Hours, p.Version = string(raw), p.Version+1
	return object{"item": p.detail(c)}, nil
}
