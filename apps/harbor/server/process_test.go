package main

import (
	"testing"
)

func TestCapacityDependencyAndExplicitOffsets(t *testing.T) {
	s, _ := testStore(t)
	first := record(t, s, "harbor-work-000")
	second := record(t, s, "harbor-work-004")
	first = command(t, s, "alex", first, "dependency", fields("dependency", second.ID))
	_, e := s.execute(actor("alex"), second.Kind, second.ID, Command{ID: newID("test"), Action: "dependency", Revision: second.Revision, Fields: fields("dependency", first.ID)})
	mustError(t, e, "validation")
	booking := fields("resource", "installation-a", "start", "2027-01-08T09:00:00+01:00", "end", "2027-01-08T11:00:00+01:00", "zone", "Europe/Oslo")
	command(t, s, "alex", first, "book", booking)
	_, e = s.execute(actor("alex"), second.Kind, second.ID, Command{ID: newID("test"), Action: "book", Revision: second.Revision, Fields: booking})
	mustError(t, e, "bookingConflict")
	booking["start"] = "2027-01-09T09:00:00+02:00"
	booking["end"] = "2027-01-09T11:00:00+02:00"
	_, e = s.execute(actor("alex"), second.Kind, second.ID, Command{ID: newID("test"), Action: "book", Revision: second.Revision, Fields: booking})
	mustError(t, e, "validation")
}

func TestAIRejectsInvalidAndLateResults(t *testing.T) {
	s, _ := testStore(t)
	target := record(t, s, "harbor-order-000")
	for _, scenario := range []string{"discontinued", "wrong-total", "missing-citation", "outdated"} {
		out, e := s.execute(actor("morgan"), "ai-runs", "", Command{ID: newID("test"), Action: "create", Fields: fields("target", target.ID, "scenario", scenario, "prompt", "Prepare a recommendation")})
		if e != nil {
			t.Fatal(e)
		}
		proposal := command(t, s, "morgan", record(t, s, out.Record), "complete", nil)
		_, e = s.execute(actor("morgan"), "proposals", proposal.ID, Command{ID: newID("test"), Action: "apply", Revision: proposal.Revision, Fields: fields("reason", "Accept")})
		if e == nil {
			t.Fatal("invalid provider suggestion applied")
		}
		if record(t, s, target.ID).Revision != target.Revision {
			t.Fatal("invalid proposal changed target")
		}
	}
	out, e := s.execute(actor("morgan"), "ai-runs", "", Command{ID: newID("test"), Action: "create", Fields: fields("target", target.ID, "scenario", "correct", "prompt", "Prepare")})
	if e != nil {
		t.Fatal(e)
	}
	run := command(t, s, "morgan", record(t, s, out.Record), "cancel", fields("reason", "Stop old request"))
	_, e = s.execute(actor("morgan"), run.Kind, run.ID, Command{ID: newID("test"), Action: "complete", Revision: run.Revision})
	mustError(t, e, "transition")
}

func TestWorkflowFrozenDefinitionAndWaitingRestart(t *testing.T) {
	s, path := testStore(t)
	def := command(t, s, "taylor", record(t, s, "harbor-W01"), "publish", fields("reason", "Ordered manual evidence process reviewed"))
	run := command(t, s, "alex", def, "start", fields("target", "harbor-request-beacon"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Input confirmed"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Preparation manually completed"))
	if run.Status != "awaiting input" {
		t.Fatal(run.Status)
	}
	draft := command(t, s, "alex", def, "new-version", nil)
	if num(draft.Data, "version") != 2 || num(run.Data, "version") != 1 {
		t.Fatal("version leakage")
	}
	s.db.Close()
	reopened, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	s.db = reopened.db
	run = record(t, s, run.ID)
	_, e = s.execute(actor("alex"), run.Kind, run.ID, Command{ID: newID("test"), Action: "advance", Revision: run.Revision, Fields: fields("reason", "Wrong reviewer")})
	mustError(t, e, "reviewRole")
	command(t, s, "taylor", run, "advance", fields("reason", "Independent review completed"))
}

func TestWorkflowBranchBoundsAndRealDomainAction(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	// Goods of the order are free again, so that the step has something to allocate.
	if _, e := s.db.Exec(`DELETE FROM reservations WHERE rowid=(SELECT max(rowid) FROM reservations WHERE org='harbor' AND order_id=? AND quantity>0)`, order.ID); e != nil {
		t.Fatal(e)
	}
	definition := record(t, s, "harbor-W02")
	nodes := []Object{{"id": "input", "kind": "input", "label": "Input"}, {"id": "reserve", "kind": "action", "label": "Allocate eligible stock", "action": "reserve"}, {"id": "review", "kind": "review", "label": "Review", "role": "manager"}, {"id": "output", "kind": "output", "label": "Result"}}
	edges := []Object{{"from": "input", "to": "reserve", "label": ""}, {"from": "reserve", "to": "review", "label": ""}, {"from": "review", "to": "input", "label": "Clarify", "maxVisits": 1}, {"from": "review", "to": "output", "label": "Accept"}}
	definition = command(t, s, "alex", definition, "edit", fields("nodes", encoded(nodes), "edges", encoded(edges)))
	definition = command(t, s, "taylor", definition, "publish", fields("reason", "Validated real action and bounded return"))
	run := command(t, s, "alex", definition, "start", fields("target", order.ID))
	run = command(t, s, "alex", run, "advance", fields("reason", "Input reviewed"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Allocate eligible goods"))
	if record(t, s, order.ID).Revision != order.Revision+1 {
		t.Fatal("domain action was only decorative")
	}
	run = command(t, s, "taylor", run, "advance", fields("reason", "One clarification", "branch", "input"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Clarification supplied"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Revalidate allocation"))
	_, e := s.execute(actor("taylor"), run.Kind, run.ID, Command{ID: newID("test"), Action: "advance", Revision: run.Revision, Fields: fields("reason", "Attempt second return", "branch", "input")})
	mustError(t, e, "returnLimit")
	run = command(t, s, "taylor", run, "advance", fields("reason", "Review accepted", "branch", "output"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Output exists"))
	if run.Status != "succeeded" {
		t.Fatal(run.Status)
	}
}
