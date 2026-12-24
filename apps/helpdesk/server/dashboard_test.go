package main

import (
	"strings"
	"testing"
)

func listTotal(t *testing.T, c *client, query string) int {
	t.Helper()
	var page struct {
		Total int `json:"total"`
	}
	if c.get("/api/tickets?pageSize=1&"+query, &page) != 200 {
		t.Fatalf("list %s", query)
	}
	return page.Total
}

// Every count tile equals the total of the list its query opens, in three scopes and for
// three roles.
func TestDashboardTilesAgreeWithList(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	for name, c := range map[string]*client{"agent": e.agent(), "lead": e.lead(), "admin": e.admin()} {
		for _, scope := range []string{"me", "queues", "all"} {
			var tiles CountsTile
			if c.get("/api/dashboard/counts?scope="+scope, &tiles) != 200 {
				t.Fatalf("%s %s: counts", name, scope)
			}
			for tile, v := range map[string]CountTile{"needsReply": tiles.NeedsReply, "atRisk": tiles.AtRisk, "breached": tiles.Breached, "unassigned": tiles.Unassigned, "solvedToday": tiles.SolvedToday} {
				if tile == "unassigned" && scope == "me" {
					if v.Query != "" || v.Count != 0 {
						t.Fatalf("%s %s: unassigned is not part of scope me: %+v", name, scope, v)
					}
					continue
				}
				if got := listTotal(t, c, v.Query); got != v.Count {
					t.Fatalf("%s %s %s: tile says %d, the list for %q says %d", name, scope, tile, v.Count, v.Query, got)
				}
			}
			var states struct {
				Segments []SlaSegment `json:"segments"`
			}
			c.get("/api/dashboard/slaStates?scope="+scope, &states)
			if len(states.Segments) != 4 {
				t.Fatalf("sla segments: %+v", states)
			}
			for _, s := range states.Segments {
				if got := listTotal(t, c, s.Query); got != s.Count {
					t.Fatalf("%s %s sla %s: tile %d, list %d", name, scope, s.State, s.Count, got)
				}
			}
			var queues struct {
				Queues []QueuePriorities `json:"queues"`
			}
			c.get("/api/dashboard/byQueue?scope="+scope, &queues)
			var ages struct {
				Queues []QueueAge `json:"queues"`
			}
			c.get("/api/dashboard/backlogAge?scope="+scope, &ages)
			if len(ages.Queues) != len(queues.Queues) {
				t.Fatalf("%s %s: %d queues by priority, %d by age", name, scope, len(queues.Queues), len(ages.Queues))
			}
			for i, q := range queues.Queues {
				if got := listTotal(t, c, q.Query); got != q.Low+q.Norm+q.High+q.Urg {
					t.Fatalf("%s %s queue %s: tile %d, list %d", name, scope, q.Name, q.Low+q.Norm+q.High+q.Urg, got)
				}
				sum := 0
				for _, b := range ages.Queues[i].Buckets {
					sum += b
				}
				if sum != q.Low+q.Norm+q.High+q.Urg {
					t.Fatalf("%s %s queue %s: age buckets add up to %d", name, scope, q.Name, sum)
				}
			}
		}
	}
	// The scope All equals the whole active backlog of the database.
	var tiles CountsTile
	e.admin().get("/api/dashboard/counts?scope=all", &tiles)
	if want := count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending') AND assignee_id IS NULL`); tiles.Unassigned.Count != want {
		t.Fatalf("unassigned %d, database %d", tiles.Unassigned.Count, want)
	}
}

func TestDashboardScopes(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	var me, all CountsTile
	c.get("/api/dashboard/counts", &me) // the default scope is me
	c.get("/api/dashboard/counts?scope=all", &all)
	if me.Breached.Count > all.Breached.Count || me.NeedsReply.Count > all.NeedsReply.Count {
		t.Fatalf("scope me is larger than all: %+v %+v", me, all)
	}
	if !strings.Contains(me.Breached.Query, "assignee=me") || strings.Contains(all.Breached.Query, "assignee") {
		t.Fatalf("queries: %q %q", me.Breached.Query, all.Breached.Query)
	}
	if c.get("/api/dashboard/counts?scope=nobody", nil) != 422 || c.get("/api/dashboard/counts?days=3", nil) != 422 || c.get("/api/dashboard/nothing", nil) != 404 {
		t.Fatal("bad scope, days or tile")
	}
	// Flow: one entry per day; the backlog line never goes below zero.
	var flow FlowTile
	c.get("/api/dashboard/flow?scope=all&days=14", &flow)
	if len(flow.Days) != 14 {
		t.Fatalf("%d days", len(flow.Days))
	}
	for _, d := range flow.Days {
		if d.Backlog < 0 {
			t.Fatalf("backlog %d", d.Backlog)
		}
	}
	// Agent load is for scopes with more than one person; the MRR tile needs organisation.write.
	var load struct {
		Items []AgentRow `json:"items"`
	}
	c.get("/api/dashboard/agentLoad?scope=me", &load)
	if len(load.Items) != 0 {
		t.Fatal("scope me has no agent load")
	}
	c.get("/api/dashboard/agentLoad?scope=all", &load)
	if len(load.Items) == 0 {
		t.Fatal("scope all shows agents")
	}
	if c.get("/api/dashboard/mrrAtRisk?scope=all", nil) != 403 {
		t.Fatal("an agent may not read the MRR tile")
	}
	var mrr MrrTile
	if e.lead().get("/api/dashboard/mrrAtRisk?scope=all", &mrr) != 200 || mrr.Organisations == 0 {
		t.Fatalf("mrr %+v", mrr)
	}
	var orgs struct {
		Total int `json:"total"`
	}
	e.lead().get("/api/organisations?pageSize=1&"+mrr.Query, &orgs)
	if orgs.Total != mrr.Organisations {
		t.Fatalf("mrr tile counts %d organisations, the list %d", mrr.Organisations, orgs.Total)
	}
	// One tile may fail without the others: the demo hook.
	if c.get("/api/dashboard/csat?fail=1", nil) != 500 || c.get("/api/dashboard/csat", nil) != 200 {
		t.Fatal("fail=1 fails one tile in demo mode")
	}
	for _, tile := range []string{"compliance", "dueNext", "badRatings"} {
		if c.get("/api/dashboard/"+tile+"?scope=all", nil) != 200 {
			t.Fatal(tile)
		}
	}
}
