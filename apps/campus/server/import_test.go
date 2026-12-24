package main

import (
	"fmt"
	"os"
	"strings"
	"testing"
)

func (a *testApp) intakeYear() int64 {
	return a.one(`SELECT max(academic_year_id) FROM intakes`)
}

func problemsOf(row any) string {
	out := []string{}
	for _, p := range row.(map[string]any)["problems"].([]any) {
		out = append(out, p.(map[string]any)["column"].(string))
	}
	return strings.Join(out, ",")
}

// TestImportPreviewFlagsDuplicates reads the sample file of the README and files a registrar could make.
func TestImportPreviewFlagsDuplicates(t *testing.T) {
	a := newApp(t, true)
	reg, year := a.registrar(), a.intakeYear()
	sample, err := os.ReadFile("../public/sample-applicants.csv")
	if err != nil {
		t.Fatal(err)
	}
	preview := func(body map[string]any) reply {
		body["intakeYearId"] = year
		return a.do("POST", "/api/applications/import/preview", body, opts{cookie: reg})
	}
	before := a.one(`SELECT count(*) FROM applications`)
	r := preview(map[string]any{"csv": string(sample)})
	if r.status != 200 || r.json()["problemCount"].(float64) != 2 {
		t.Fatalf("the sample file: %d %s", r.status, r.body)
	}
	rows := r.json()["rows"].([]any)
	if got := []string{problemsOf(rows[0]), problemsOf(rows[1]), problemsOf(rows[2]), problemsOf(rows[3]), problemsOf(rows[4])}; strings.Join(got, ";") != ";;dateOfBirth;yearLevel;" {
		t.Errorf("problems per row: %v", got)
	}
	if a.one(`SELECT count(*) FROM applications`) != before {
		t.Error("the preview wrote")
	}

	var first, last, birth, number string
	if err = a.store.db.QueryRow(`SELECT first_name,last_name,date_of_birth,number FROM applications WHERE intake_year_id=? AND date_of_birth IS NOT NULL LIMIT 1`, year).Scan(&first, &last, &birth, &number); err != nil {
		t.Fatal(err)
	}
	// semicolons, Norwegian headings in another order, a byte order mark, an existing applicant and one twice
	file := "\ufeffEtternavn;Fornavn;Fødselsdato;Trinn;Foresatt;E-post;Kilde\r\n" +
		strings.ToUpper(last) + ";" + first + ";" + birth + ";8;Kari;kari@example.test;\r\n" +
		"Dal;Ida;2014-02-03;8;Per Dal;per@example.test;fair\r\nDal;Ida;2014-02-03;8;Per Dal;per@example.test;fair\r\n" +
		"Lie;Bo;03.02.2014;8;Mor Lie;ikke-epost;søsken\r\nLie;Ada;2014-02-03;8;;;sibling\r\n"
	r = preview(map[string]any{"csv": file})
	if r.status != 200 {
		t.Fatalf("semicolons: %d %s", r.status, r.body)
	}
	rows = r.json()["rows"].([]any)
	for i, want := range []string{"firstName", "", "firstName", "dateOfBirth,guardianEmail,source", "guardianName,guardianEmail,source"} {
		if got := problemsOf(rows[i]); got != want {
			t.Errorf("row %d: %q, want %q", i, got, want)
		}
	}
	if !strings.Contains(string(r.body), number) {
		t.Error("the existing application is named")
	}

	for name, text := range map[string]string{
		"empty": "", "no rows": "firstName,lastName,dateOfBirth,yearLevel,guardianName\n", "unknown column": "firstName,shoe\nA,1\n", "missing column": "firstName,lastName\nA,B\n",
		"twice": "firstName,firstName\nA,B\n", "ragged": "firstName,lastName,dateOfBirth,yearLevel,guardianName\nA,B\n",
		"too large": strings.Repeat("x", importMaxBytes+1),
		"too many":  "firstName,lastName,dateOfBirth,yearLevel,guardianName\n" + strings.Repeat("A,B,2014-02-03,8,C\n", importMaxRows+1),
	} {
		if r = preview(map[string]any{"csv": text}); r.status != 422 || !strings.Contains(string(r.body), `"csv"`) {
			t.Errorf("%s: %d %.200s", name, r.status, r.body)
		}
	}
	if r = a.do("POST", "/api/applications/import/preview", map[string]any{"intakeYearId": 999, "csv": string(sample)}, opts{cookie: reg}); r.status != 422 {
		t.Errorf("a year without an intake: %d", r.status)
	}
}

// TestImportAllOrNothing sends one wrong row with good ones, then the same rows corrected.
func TestImportAllOrNothing(t *testing.T) {
	a := newApp(t, true)
	reg, year := a.registrar(), a.intakeYear()
	row := func(line int, first, birth string) map[string]any {
		return map[string]any{"line": line, "firstName": first, "lastName": "Ny", "dateOfBirth": birth, "yearLevel": "8", "guardianName": "Mor Ny", "guardianPhone": "40000000", "source": "fair"}
	}
	send := func(cookie string, rows ...map[string]any) reply {
		return a.do("POST", "/api/applications/import", map[string]any{"intakeYearId": year, "rows": rows}, opts{cookie: cookie})
	}
	before := a.one(`SELECT count(*) FROM applications`)
	r := send(reg, row(2, "Ane", "2014-01-01"), row(3, "Bo", ""))
	if f, _ := r.json()["fields"].(map[string]any); r.status != 422 || f["rows.1.dateOfBirth"] == nil {
		t.Fatalf("a wrong row: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM applications`) != before {
		t.Fatal("a wrong row stops all of them")
	}
	if r = send(reg); r.status != 422 {
		t.Errorf("no rows: %d", r.status)
	}
	for who, cookie := range map[string]string{"teacher": a.ingrid(), "guardian": a.kari(), "bursar": a.bursar()} {
		if r = send(cookie, row(2, "Ane", "2014-01-01")); r.status != 403 {
			t.Errorf("%s: %d", who, r.status)
		}
		if r = a.do("POST", "/api/applications/import/preview", map[string]any{"intakeYearId": year, "csv": "x"}, opts{cookie: cookie}); r.status != 403 {
			t.Errorf("%s previews: %d", who, r.status)
		}
	}
	if r = send(reg, row(2, "Ane", "2014-01-01"), row(3, "Bo", "2014-01-02")); r.status != 200 || fmt.Sprint(r.json()["created"]) != "2" {
		t.Fatalf("import: %d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM applications a WHERE last_name='Ny' AND stage='applied' AND guardian_phone='40000000' AND (SELECT count(*) FROM application_events e WHERE e.application_id=a.id)=1`); n != 2 {
		t.Errorf("applied with an event: %d", n)
	}
	if n := a.one(`SELECT count(DISTINCT position) FROM applications WHERE stage='applied' AND year_level=8 AND intake_year_id=?`, year); n != a.one(`SELECT count(*) FROM applications WHERE stage='applied' AND year_level=8 AND intake_year_id=?`, year) {
		t.Error("two cards share a place")
	}
	if r = send(a.admin(), row(2, "Ane", "2014-01-01")); r.status != 422 {
		t.Errorf("the same file again: %d", r.status)
	}
}
