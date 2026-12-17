package main

import (
	"net/url"
	"strings"
	"testing"
)

// listQuery turns the conditions of a tile into the parameters of GET /api/issues, the way the
// client's rule becomes them (Api.Issues.ruleParams).
func listQuery(conds []Condition) string {
	q := url.Values{}
	for _, c := range conds {
		switch {
		case c.Field == "due" && c.Operator == "between":
			q.Set("dueFrom", c.Values[0])
			q.Set("dueTo", c.Values[1])
		case c.Operator == "true":
			q.Set(c.Field, "1")
		case c.Operator == "false":
			q.Set(c.Field, "0")
		default:
			q.Set(c.Field, strings.Join(c.Values, ","))
		}
	}
	q.Set("pageSize", "1")
	return q.Encode()
}

func TestDashboardTilesMatchLists(t *testing.T) {
	a := newApp(t, 1200)
	for _, role := range roles {
		token := a.as(role)
		for _, tile := range []string{"mine", "due", "blocked", "untriaged"} {
			r := a.get(token, "/api/dashboard/"+tile)
			expect(t, r, 200)
			var tl countTile
			r.into(t, &tl)
			var list issueList
			lr := a.get(token, "/api/issues?"+listQuery(tl.Conditions))
			expect(t, lr, 200)
			lr.into(t, &list)
			if list.Total != tl.Total {
				t.Errorf("%s tile %s: %d, the list it opens has %d (%v)", role, tile, tl.Total, list.Total, tl.Conditions)
			}
		}
		var mine mineTile
		a.get(token, "/api/dashboard/mine").into(t, &mine)
		if len(mine.Items) > 8 || (mine.Total > 0 && len(mine.Items) == 0) {
			t.Errorf("%s: mine has %d items of %d", role, len(mine.Items), mine.Total)
		}
		var status struct {
			Segments []struct {
				Category string
				Count    int
			}
			Total int
		}
		r := a.get(token, "/api/dashboard/by-status")
		expect(t, r, 200)
		r.into(t, &status)
		sum := 0
		for _, s := range status.Segments {
			var list issueList
			a.get(token, "/api/issues?pageSize=1&category="+s.Category).into(t, &list)
			if list.Total != s.Count {
				t.Errorf("%s by-status %s: %d, list %d", role, s.Category, s.Count, list.Total)
			}
			sum += s.Count
		}
		if sum != status.Total {
			t.Errorf("%s by-status: segments %d, total %d", role, sum, status.Total)
		}
		var open issueList
		a.get(token, "/api/issues?pageSize=1&category=open").into(t, &open)
		if open.Total != status.Total {
			t.Errorf("%s by-status total %d, open list %d", role, status.Total, open.Total)
		}
		for _, tile := range []string{"created-closed", "burndown", "my-projects"} {
			expect(t, a.get(token, "/api/dashboard/"+tile), 200)
		}
		var weeks struct{ Weeks []Week }
		a.get(token, "/api/dashboard/created-closed").into(t, &weeks)
		if len(weeks.Weeks) != 12 {
			t.Errorf("%s: %d weeks", role, len(weeks.Weeks))
		}
	}
	expect(t, a.get(a.admin(), "/api/dashboard/nonsense"), 404)
	expect(t, a.get("", "/api/dashboard/mine"), 401)
	// a lead's blocked tile counts their projects, not only their own issues
	var tl countTile
	a.get(a.lead(), "/api/dashboard/blocked").into(t, &tl)
	if tl.Scope != "projects" || len(tl.Projects) == 0 {
		t.Errorf("lead blocked tile: %+v", tl)
	}
}

func TestHomeBurndownAndMyProjects(t *testing.T) {
	a := newApp(t, 1200)
	var tile struct {
		Project *string
		Sprint  *SprintRow
		Days    []BurnDay
	}
	a.get(a.member(), "/api/dashboard/burndown").into(t, &tile)
	if tile.Project == nil || *tile.Project != "WEB" || tile.Sprint == nil || tile.Sprint.State != "active" || len(tile.Days) == 0 {
		t.Fatalf("Mia's burndown: %+v", tile)
	}
	var mine struct{ Items []ProjectStanding }
	a.get(a.lead(), "/api/dashboard/my-projects").into(t, &mine)
	if len(mine.Items) == 0 || mine.Items[0].Health == "" {
		t.Fatalf("lead's projects: %+v", mine)
	}
	var none struct{ Items []ProjectStanding }
	a.get(a.member(), "/api/dashboard/my-projects").into(t, &none)
	if len(none.Items) != 0 {
		t.Fatalf("a member leads nothing: %+v", none)
	}
}

func TestVelocityReportAgreesWithSprints(t *testing.T) {
	a := newApp(t, 1200)
	token := a.admin()
	r := a.get(token, "/api/reports/velocity?project=WEB&from=2025-01-01&to=2026-12-31")
	expect(t, r, 200)
	var rep VelocityReport
	r.into(t, &rep)
	if len(rep.Items) < 2 {
		t.Fatalf("velocity of WEB: %s", r.Raw)
	}
	var sprints struct{ Items []SprintRow }
	a.get(token, "/api/sprints?project=WEB&state=closed&pageSize=100").into(t, &sprints)
	byID := map[int64]SprintRow{}
	for _, s := range sprints.Items {
		byID[s.ID] = s
	}
	total := 0
	for _, row := range rep.Items {
		s, ok := byID[row.ID]
		if !ok || s.Completed != row.Completed || s.Committed != row.Committed || s.EndDate != row.EndDate {
			t.Errorf("row %+v is not the sprint %+v", row, s)
		}
		total += row.Completed
	}
	// the rolling velocity is the mean of this sprint and the two before it
	if len(rep.Items) >= 3 {
		i := len(rep.Items) - 1
		want := (rep.Items[i].Completed + rep.Items[i-1].Completed + rep.Items[i-2].Completed + 1) / 3
		if rep.Items[i].Rolling < want-1 || rep.Items[i].Rolling > want+1 {
			t.Errorf("rolling %d, want about %d", rep.Items[i].Rolling, want)
		}
	}
	csv := a.get(token, "/api/reports/velocity/export.csv?project=WEB&from=2025-01-01&to=2026-12-31")
	expect(t, csv, 200)
	if lines := strings.Count(string(csv.Raw), "\n"); lines != len(rep.Items)+1 {
		t.Errorf("csv has %d lines for %d rows", lines, len(rep.Items))
	}
	expect(t, a.get(token, "/api/reports/velocity"), 422)
	expect(t, a.get(token, "/api/reports/velocity?project=WEB&from=2025-01-01&to=2026-12-31x"), 422)
	expect(t, a.get(token, "/api/reports/velocity?project=WEB&from=2023-01-01&to=2026-12-31"), 422)
	expect(t, a.get(token, "/api/reports/velocity?project=NOPE"), 404)
	expect(t, a.get(a.as(roleGuest), "/api/reports/velocity?project=WEB"), 403)
}
