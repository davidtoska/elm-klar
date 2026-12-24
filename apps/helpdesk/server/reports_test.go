package main

import "testing"

const reportPeriod = "from=2026-01-01&to=2026-12-31"

func TestSlaReportAgreesWithList(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	for name, c := range map[string]*client{"agent": e.agent(), "lead": e.lead()} {
		var rep SlaReport
		if c.get("/api/reports/sla?"+reportPeriod, &rep) != 200 {
			t.Fatalf("%s: report", name)
		}
		if rep.Total.Total == 0 || len(rep.ByQueue) == 0 {
			t.Fatalf("%s: empty report %+v", name, rep.Total)
		}
		check := func(what string, row SlaRow) {
			if row.Met+row.Missed+row.Breach != row.Total {
				t.Fatalf("%s %s: parts do not add up: %+v", name, what, row)
			}
			if got := listTotal(t, c, row.Query); got != row.Total {
				t.Fatalf("%s %s: report %d, list for %q %d", name, what, row.Total, row.Query, got)
			}
		}
		check("total", rep.Total)
		sum := 0
		for _, q := range rep.ByQueue {
			check("queue "+q.Name, q)
			sum += q.Total
		}
		if sum != rep.Total.Total {
			t.Fatalf("%s: queues add to %d, total %d", name, sum, rep.Total.Total)
		}
		for _, p := range rep.ByPriority {
			check("priority "+p.Name, p)
		}
		if got := listTotal(t, c, rep.BreachQuery); got != rep.Total.Missed+rep.Total.Breach {
			t.Fatalf("%s: breach list %d, report %d", name, got, rep.Total.Missed+rep.Total.Breach)
		}
		if len(rep.Breaches) > 15 {
			t.Fatalf("breaches not cut: %d", len(rep.Breaches))
		}
	}
	var one SlaReport
	q := e.lead()
	q.get("/api/reports/sla?"+reportPeriod+"&queue=1", &one)
	if one.Total.Total != 0 && len(one.ByQueue) != 1 {
		t.Fatalf("queue filter: %+v", one.ByQueue)
	}
}

func TestVolumeBacklogIdentity(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var rep VolumeReport
	if c.get("/api/reports/volume?from=2026-01-01&to=2026-12-31", &rep) != 200 {
		t.Fatal("volume")
	}
	// The newest bucket is today or later; backlog at its end is created minus solved over all
	// time, which is what is not solved now.
	unsolved := count(t, e, `SELECT COUNT(*) FROM tickets WHERE resolved_at IS NULL AND created_at<?`, stamp(testNow.AddDate(1, 0, 0)))
	if rep.Backlog != unsolved {
		t.Fatalf("backlog %d, unsolved %d", rep.Backlog, unsolved)
	}
	created := 0
	for _, b := range rep.Buckets {
		created += b.Created
	}
	if created != rep.Created || rep.Created != listTotal(t, c, rep.Query) {
		t.Fatalf("created %d/%d, list %d", created, rep.Created, listTotal(t, c, rep.Query))
	}
	for _, ch := range rep.Channels {
		if got := listTotal(t, c, ch.Query); got != ch.Count {
			t.Fatalf("channel %s: %d vs list %d", ch.Channel, ch.Count, got)
		}
	}
	heat := 0
	for _, row := range rep.Heat {
		for _, n := range row {
			heat += n
		}
	}
	if heat != rep.Created {
		t.Fatalf("heat map %d, created %d", heat, rep.Created)
	}
}

func TestTopReasons(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var rep VolumeReport
	c.get("/api/reports/volume?"+reportPeriod, &rep)
	if len(rep.Reasons) == 0 || len(rep.Reasons) > 10 {
		t.Fatalf("reasons: %d", len(rep.Reasons))
	}
	for i, r := range rep.Reasons {
		if i > 0 && r.Count > rep.Reasons[i-1].Count {
			t.Fatalf("not sorted: %+v", rep.Reasons)
		}
		if r.Change != r.Count-r.Previous {
			t.Fatalf("change: %+v", r)
		}
		if got := listTotal(t, c, r.Query); got != r.Count {
			t.Fatalf("reason %s: %d vs list %d", r.Name, r.Count, got)
		}
	}
}

func TestMonthlyBuckets(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var rep VolumeReport
	if c.get("/api/reports/volume?from=2024-12-31&to=2026-12-31", &rep) != 200 {
		t.Fatal("731 days")
	}
	if rep.Granularity != "month" || len(rep.Buckets) != 25 || rep.Buckets[0].Key != "2024-12" {
		t.Fatalf("monthly: %s %d", rep.Granularity, len(rep.Buckets))
	}
	c.get("/api/reports/volume?from=2026-03-01&to=2026-06-28", &rep) // 120 days stay daily
	if rep.Granularity != "day" || len(rep.Buckets) != 120 {
		t.Fatalf("daily: %s %d", rep.Granularity, len(rep.Buckets))
	}
	if st := c.get("/api/reports/volume?from=2024-12-30&to=2026-12-31", nil); st != 422 {
		t.Fatalf("732 days: %d", st)
	}
	if st := c.get("/api/reports/sla?from=2026-02-01&to=2026-01-01", nil); st != 422 {
		t.Fatalf("reversed: %d", st)
	}
}
