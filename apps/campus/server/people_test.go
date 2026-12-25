package main

import (
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"strings"
	"testing"
)

func TestStudentsListYearAndSort(t *testing.T) {
	a := newApp(t, true)
	r := a.get("/api/students?yearLevel=10&sort=name", a.registrar())
	if r.status != 200 || len(r.items()) != 12 || r.json()["total"].(float64) != 12 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	prev := ""
	for _, it := range r.items() {
		m := it.(map[string]any)
		key := strings.ToLower(m["lastName"].(string) + " " + m["firstName"].(string))
		if key < prev {
			t.Fatalf("not sorted by name: %q after %q", key, prev)
		}
		prev = key
	}
	if r = a.get("/api/students?sort=nonsense", a.registrar()); r.status != 422 || r.json()["fields"].(map[string]any)["sort"] == nil {
		t.Fatalf("unknown sort: %d %s", r.status, r.body)
	}
}

func TestStudentsListFiltersAndPaging(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	if r := a.get("/api/students?yearLevel=10,11&group="+fmt.Sprint(a.one(`SELECT id FROM groups WHERE name='10B'`)), c); r.json()["total"].(float64) != 6 {
		t.Fatalf("%s", r.body)
	}
	if r := a.get("/api/students?status=leave", c); r.json()["total"].(float64) != 1 {
		t.Fatalf("%s", r.body)
	}
	farahs := a.one(`SELECT count(*) FROM students WHERE sort_name LIKE '%farah%' OR number LIKE '%farah%' `)
	if r := a.get("/api/students?q=farah", c); farahs == 0 || r.json()["total"].(float64) != float64(farahs) {
		t.Fatalf("%s", r.body)
	}
	p1 := a.get("/api/students?pageSize=5&page=1", c).items()
	p2 := a.get("/api/students?pageSize=5&page=2", c).items()
	if len(p1) != 5 || len(p2) != 5 || p1[0].(map[string]any)["id"] == p2[0].(map[string]any)["id"] {
		t.Fatal("paging")
	}
	for _, bad := range []string{"pageSize=201", "page=0", "dir=sideways", "from=yesterday", "group=tenb", "yearLevel=ten", "status=gone"} {
		if r := a.get("/api/students?"+bad, c); r.status != 422 {
			t.Errorf("%s: %d", bad, r.status)
		}
	}
}

func TestStudentsListInjectionIsHarmless(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	before := a.count("students")
	if r := a.get("/api/students?sort=id%3BDROP%20TABLE%20users", c); r.status != 422 {
		t.Errorf("sort: %d", r.status)
	}
	if r := a.get("/api/students?q=%25'%20OR%201%3D1%20--", c); r.status != 200 || r.json()["total"].(float64) != 0 {
		t.Errorf("q: %d %s", r.status, r.body)
	}
	if r := a.get("/api/students?status=a'%20OR%20'1'%3D'1", c); r.status != 422 {
		t.Errorf("status: %d", r.status)
	}
	if r := a.get("/api/students?q=%25", c); r.json()["total"].(float64) != 0 {
		t.Errorf("a percent sign is literal: %s", r.body)
	}
	if a.count("students") != before || a.count("users") == 0 {
		t.Fatal("tables changed")
	}
}

func TestTeacherSeesLimitedStudentsOutsideTheirGroups(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	var limited, full int
	for _, it := range a.get("/api/students?pageSize=100", c).items() {
		m := it.(map[string]any)
		_, hasEmail := m["email"]
		if m["view"] == "limited" {
			limited++
			if hasEmail || m["phone"] != nil {
				t.Fatalf("limited row has contact data: %v", m)
			}
		} else {
			full++
			if !hasEmail {
				t.Fatalf("full row lacks email: %v", m)
			}
		}
	}
	if limited == 0 || full == 0 {
		t.Fatalf("limited %d full %d", limited, full)
	}
}

// campus-f3-3: the role has the permission, so the refusal of one record says why in the words of the reader
// and never names a permission.
func TestRefusalOfOneRecordSaysWhy(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	staff := a.one(`SELECT staff_id FROM users WHERE name='Ingrid Solberg'`)
	groups := `(SELECT s.group_id FROM sections s JOIN section_teachers t ON t.section_id=s.id WHERE t.staff_id=? AND s.group_id IS NOT NULL UNION SELECT id FROM groups WHERE homeroom_teacher_id=?)`
	student := a.one(`SELECT id FROM students WHERE group_id NOT IN `+groups+` ORDER BY id LIMIT 1`, staff, staff)
	guardian := a.one(`SELECT g.id FROM guardians g WHERE NOT EXISTS (SELECT 1 FROM student_guardians sg JOIN students st ON st.id=sg.student_id WHERE sg.guardian_id=g.id AND st.group_id IN `+groups+`) ORDER BY g.id LIMIT 1`, staff, staff)
	section := a.one(`SELECT id FROM sections WHERE id NOT IN (SELECT section_id FROM section_teachers WHERE staff_id=?) ORDER BY id LIMIT 1`, staff)
	for path, want := range map[string][2]string{
		fmt.Sprintf("/api/guardians/%d", guardian):          {"You do not teach a child of this guardian.", "Du underviser ingen av barna til denne foresatte."},
		fmt.Sprintf("/api/guardians/%d/messages", guardian): {"You do not teach a child of this guardian.", "Du underviser ingen av barna til denne foresatte."},
		fmt.Sprintf("/api/students/%d/messages", student):   {"You do not teach this student.", "Du underviser ikke denne eleven."},
		fmt.Sprintf("/api/students/%d/attendance", student): {"You do not teach this student.", "Du underviser ikke denne eleven."},
		fmt.Sprintf("/api/students/%d/transcript", student): {"This is not your own homeroom group.", "Dette er ikke din kontaktlærerklasse."},
		fmt.Sprintf("/api/sections/%d/gradebook", section):  {"You do not teach this section.", "Du underviser ikke denne gruppen."},
	} {
		for i, lang := range []string{"en", "nb"} {
			r := a.do("GET", path, nil, opts{cookie: c, lang: lang})
			said, _ := r.json()["message"].(string)
			if r.status != 403 || r.json()["code"] != "forbidden" || !strings.HasPrefix(said, want[i]) || strings.Contains(said, ".read") {
				t.Errorf("%s in %s: %d %s", path, lang, r.status, r.body)
			}
		}
	}
}

func TestStudentRecordViews(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	// 10B is Ingrid's homeroom group; 12B is nobody's of hers
	own := a.one(`SELECT id FROM students WHERE group_id=(SELECT id FROM groups WHERE name='10B') ORDER BY id LIMIT 1`)
	other := a.one(`SELECT id FROM students WHERE group_id=(SELECT id FROM groups WHERE name='12B') ORDER BY id LIMIT 1`)
	m := a.get(fmt.Sprintf("/api/students/%d", own), c).json()
	if m["view"] != "full" || m["email"] == nil || m["guardians"] == nil || m["trail"] == nil || m["dateOfBirth"] == nil {
		t.Fatalf("own student: %v", m)
	}
	r := a.get(fmt.Sprintf("/api/students/%d", other), c)
	lm := r.json()
	if r.status != 200 || lm["view"] != "limited" {
		t.Fatalf("%d %s", r.status, r.body)
	}
	for _, k := range []string{"email", "phone", "guardians", "notes", "medicalNote", "address", "dateOfBirth"} {
		if _, ok := lm[k]; ok {
			t.Errorf("limited record has %s", k)
		}
	}
	if r = a.get("/api/students/999999", c); r.status != 404 || r.json()["code"] != "notFound" {
		t.Fatalf("%d", r.status)
	}
	if r = a.get("/api/students/abc", c); r.status != 404 {
		t.Fatalf("%d", r.status)
	}
}

func TestMedicalNoteNeedsPermissionAndFullView(t *testing.T) {
	a := newApp(t, true)
	id := a.one(`SELECT id FROM students WHERE group_id=(SELECT id FROM groups WHERE name='10B') ORDER BY id LIMIT 1`)
	a.store.db.Exec(`UPDATE students SET medical_note='Asthma' WHERE id=?`, id)
	path := fmt.Sprintf("/api/students/%d", id)
	if m := a.get(path, a.registrar()).json(); m["medicalNote"] != "Asthma" {
		t.Fatalf("registrar: %v", m)
	}
	if m := a.get(path, a.ingrid()).json(); m["medicalNote"] != "Asthma" {
		t.Fatalf("homeroom teacher: %v", m)
	}
	jonas := a.login("Jonas Berg", roleTeacher, 2)
	if m := a.get(path, jonas).json(); m["view"] != "limited" || m["medicalNote"] != nil {
		t.Fatalf("a teacher who does not teach the group: %v", m)
	}
}

func TestGuardianHasNoStaffRoutes(t *testing.T) {
	a := newApp(t, true)
	c := a.kari()
	for _, p := range []string{"/api/students", "/api/students/1", "/api/courses", "/api/rooms", "/api/terms", "/api/groups", "/api/periods", "/api/departments", "/api/dashboard/students"} {
		if r := a.get(p, c); r.status != 403 {
			t.Errorf("%s: %d", p, r.status)
		}
	}
	if a.get("/api/session", c).status != 200 || a.get("/api/changes", c).status != 200 {
		t.Error("session and changes stay open to a guardian")
	}
}

func TestAccessHelpers(t *testing.T) {
	a := newApp(t, true)
	ctxFor := func(email string) *Ctx {
		var id int64
		a.store.db.QueryRow(`SELECT id FROM users WHERE email=?`, email).Scan(&id)
		u, err := loadUserByID(a.store.db, id)
		if err != nil {
			t.Fatal(err)
		}
		return &Ctx{&klar.Ctx[*User]{DB: a.store.db, User: u}}
	}
	ingrid, jonas, kari := ctxFor(demoEmail("Ingrid Solberg")), ctxFor(demoEmail("Jonas Berg")), ctxFor(demoEmail("Kari Haugen"))
	math := a.one(`SELECT id FROM sections WHERE name='Mathematics 10-2' LIMIT 1`)
	if !ingrid.teachesSection(math) || jonas.teachesSection(math) || kari.teachesSection(math) {
		t.Error("teachesSection")
	}
	s10b := a.one(`SELECT id FROM students WHERE group_id=(SELECT id FROM groups WHERE name='10B') LIMIT 1`)
	if !ingrid.homeroomOf(s10b) || jonas.homeroomOf(s10b) {
		t.Error("homeroomOf")
	}
	emma := a.one(`SELECT id FROM students WHERE first_name='Emma' AND last_name='Haugen'`)
	if !kari.guardianOf(emma) || kari.guardianOf(s10b) || ingrid.guardianOf(emma) {
		t.Error("guardianOf")
	}
	a.store.db.Exec(`UPDATE student_guardians SET portal_access=0`)
	if kari.guardianOf(emma) {
		t.Error("guardianOf needs portal_access")
	}
}

func TestPermissionTable(t *testing.T) {
	if n := len(permissions); n < 30 {
		t.Fatalf("%d permissions, want 30 or more", n)
	}
	if len(permissionsOf(roleGuardian)) != 2 || !(&User{Role: roleAdministrator}).Can("audit.read") || (&User{Role: roleRegistrar}).Can("audit.read") {
		t.Fatal("role sets")
	}
}

func TestDashboardTiles(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	r := a.get("/api/dashboard/students", c)
	if r.status != 200 || r.json()["value"].(float64) != 47 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	for _, tile := range []string{"sections", "sectionsFull"} {
		if r := a.get("/api/dashboard/"+tile, c); r.status != 200 || r.json()["value"] == nil {
			t.Errorf("%s: %s", tile, r.body)
		}
	}
	if r := a.get("/api/dashboard/nothing", c); r.status != 404 {
		t.Errorf("unknown tile: %d", r.status)
	}
}

func TestReferenceLists(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	for path, min := range map[string]int{"/api/terms": 3, "/api/groups": 8, "/api/departments": 7, "/api/periods": 7, "/api/rooms": 10} {
		r := a.get(path, c)
		var list []any
		if r.status != 200 || !strings.HasPrefix(string(r.body), "[") {
			t.Fatalf("%s: %d %s", path, r.status, r.body)
		}
		_ = list
		if n := strings.Count(string(r.body), "\"id\""); n < min {
			t.Errorf("%s has %d rows, want %d", path, n, min)
		}
	}
	r := a.get("/api/courses?kind=core&yearLevel=10", c)
	if r.status != 200 || r.json()["total"].(float64) != 4 {
		t.Fatalf("courses: %s", r.body)
	}
}
