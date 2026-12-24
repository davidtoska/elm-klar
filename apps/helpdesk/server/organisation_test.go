package main

import (
	"fmt"
	"testing"
)

func orgOf(t *testing.T, c *client, id int64) OrganisationDetail {
	t.Helper()
	var o OrganisationDetail
	if st := c.get(fmt.Sprintf("/api/organisations/%d", id), &o); st != 200 {
		t.Fatalf("organisation %d: %d", id, st)
	}
	return o
}

func (o OrganisationDetail) body(change map[string]any) map[string]any {
	out := map[string]any{"plan": o.Plan, "mrrMinor": o.MrrMinor, "accountManagerId": o.AccountManagerID, "notes": o.Notes, "version": o.Version}
	for k, v := range change {
		out[k] = v
	}
	return out
}

// busyOrg is a standard organisation with active tickets.
func busyOrg(t *testing.T, e *env) int64 {
	t.Helper()
	var id int64
	if err := e.store.db.QueryRow(`SELECT o.id FROM organisations o JOIN tickets t ON t.org_id=o.id WHERE o.plan='standard' AND t.status IN ('new','open','pending') GROUP BY o.id ORDER BY COUNT(*) DESC,o.id LIMIT 1`).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func TestOrganisationDetail(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := busyOrg(t, e)
	o := orgOf(t, e.admin(), id)
	if len(o.Months) != 12 || len(o.SlaPlans) == 0 || o.Version < 1 || o.Allowed.Edit != true {
		t.Fatalf("detail: %+v", o)
	}
	year := 0
	for _, m := range o.Months {
		year += m.Tickets
	}
	if want := count(t, e, `SELECT COUNT(*) FROM tickets WHERE org_id=? AND created_day>=?`, id, o.Months[0].Key+"-01"); year != want {
		t.Fatalf("the months hold %d tickets, the table %d", year, want)
	}
	if o.Open == 0 || len(o.OpenTickets) != min(o.Open, 10) {
		t.Fatalf("%d open, %d listed", o.Open, len(o.OpenTickets))
	}
	for _, who := range []*client{e.observer(), e.editor(), e.agent()} {
		if d := orgOf(t, who, id); d.Allowed.Edit {
			t.Fatal("only a lead may edit an organisation")
		}
	}
	if st := e.agent().get("/api/organisations/99999", nil); st != 404 {
		t.Fatalf("missing organisation: %d", st)
	}
}

func TestOrganisationPlanChange(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	id := busyOrg(t, e)
	path := fmt.Sprintf("/api/organisations/%d", id)
	before := orgOf(t, lead, id)
	for name, who := range map[string]*client{"observer": e.observer(), "editor": e.editor(), "agent": e.agent()} {
		if st, _ := who.write("PUT", path, before.body(map[string]any{"plan": "enterprise"})); st != 403 {
			t.Fatalf("%s may change a plan: %d", name, st)
		}
		if st := who.get(path+"/plan-changes?plan=enterprise", nil); st != 403 {
			t.Fatalf("%s may preview a plan: %d", name, st)
		}
	}
	var preview struct {
		SlaPlanChanges int      `json:"slaPlanChanges"`
		SlaPlans       []string `json:"slaPlans"`
	}
	if st := lead.get(path+"/plan-changes?plan=enterprise", &preview); st != 200 || preview.SlaPlanChanges == 0 {
		t.Fatalf("preview: %d %+v", st, preview)
	}
	if st := lead.get(path+"/plan-changes?plan=gold", nil); st != 422 {
		t.Fatalf("unknown plan: %d", st)
	}
	st, raw := lead.write("PUT", path, before.body(map[string]any{"plan": "enterprise", "notes": " Signed in December. "}))
	if st != 200 {
		t.Fatalf("save: %d %s", st, raw)
	}
	var after OrganisationDetail
	decodeInto(t, raw, &after)
	if after.Plan != "enterprise" || after.SlaPlanChanges != preview.SlaPlanChanges || after.Version != before.Version+1 || after.Notes != "Signed in December." {
		t.Fatalf("after: %+v", after)
	}
	// Every active ticket has the plan the preview named, and solved tickets kept theirs.
	enterprise := count(t, e, `SELECT id FROM sla_plans WHERE match_plan='enterprise'`)
	if n := count(t, e, `SELECT COUNT(*) FROM tickets t WHERE org_id=? AND status IN ('new','open','pending') AND sla_plan_id<>?`, id, enterprise); n != 0 {
		t.Fatalf("%d active tickets keep the old plan", n)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM tickets t WHERE org_id=? AND status IN ('solved','closed') AND sla_plan_id=?`, id, enterprise); n != 0 {
		t.Fatalf("%d solved tickets were moved", n)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='organisation.update'`); n != 1 {
		t.Fatalf("%d audit rows", n)
	}
	// An old version answers 409 with the current organisation, and changes nothing.
	st, raw = lead.write("PUT", path, before.body(map[string]any{"mrrMinor": 5}))
	var conflict struct {
		Current OrganisationDetail `json:"current"`
	}
	decodeInto(t, raw, &conflict)
	if st != 409 || conflict.Current.Version != after.Version || conflict.Current.Plan != "enterprise" {
		t.Fatalf("conflict: %d %s", st, raw)
	}
	// Saving without a new plan moves nothing.
	st, raw = lead.write("PUT", path, after.body(map[string]any{"mrrMinor": 1250000, "accountManagerId": e.userID("agent@helpdesk.test")}))
	decodeInto(t, raw, &after)
	if st != 200 || after.SlaPlanChanges != 0 || after.MrrMinor != 1250000 || after.AccountManager == nil {
		t.Fatalf("second save: %d %s", st, raw)
	}
}

func TestOrganisationValidation(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	o := orgOf(t, lead, 1)
	e.store.db.Exec(`UPDATE users SET active=0 WHERE id=?`, e.userID("editor@helpdesk.test"))
	long := make([]byte, 2001)
	for i := range long {
		long[i] = 'x'
	}
	for field, value := range map[string]any{"plan": "gold", "mrrMinor": -1, "accountManagerId": e.userID("editor@helpdesk.test"), "notes": string(long)} {
		st, raw := lead.write("PUT", "/api/organisations/1", o.body(map[string]any{field: value}))
		if st != 422 || fieldsOf(t, raw)[field] == "" {
			t.Fatalf("%s: %d %s", field, st, raw)
		}
	}
	if now := orgOf(t, lead, 1); now.Version != o.Version {
		t.Fatal("a refused save changed the organisation")
	}
}
