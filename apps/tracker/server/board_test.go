package main

import (
	"fmt"
	"testing"
)

// A card move is a PUT with the version the board showed: it is idempotent, version checked,
// refused for a viewer, audited and visible on the board afterwards.
func TestBoardMoveIsIdempotentVersionCheckedAndAudited(t *testing.T) {
	a := newApp(t, 300)
	member := a.member()
	var board struct {
		Columns []BoardColumn `json:"columns"`
	}
	a.get(member, "/api/board?project=WEB").into(t, &board)
	var card IssueRow
	var from, target string
	// The first card with a column the strict workflow of WEB lets it move to.
	for _, col := range board.Columns {
		for _, it := range col.Items {
			if card.ID != 0 || it.Type == "epic" {
				continue
			}
			for _, to := range board.Columns {
				if to.Key != col.Key && a.count(`SELECT count(*) FROM workflow_transitions WHERE project=(SELECT id FROM projects WHERE key='WEB') AND from_status=? AND to_status=?`, col.Key, to.Key) > 0 {
					card, from, target = it.IssueRow, col.Key, to.Key
					break
				}
			}
		}
	}
	if card.ID == 0 {
		t.Skip("no movable card in the seed")
	}
	path := fmt.Sprintf("/api/issues/%d", card.ID)
	body := map[string]any{"version": card.Version, "status": target}
	expect(t, a.sendKey(a.viewer(), "PUT", path, "move-v", body), 403)
	audits := a.count(`SELECT count(*) FROM klar_audit`)
	first := a.sendKey(member, "PUT", path, "move-1", body)
	expect(t, first, 200)
	replay := a.sendKey(member, "PUT", path, "move-1", body)
	expect(t, replay, 200)
	if replay.Header.Get("Idempotent-Replay") != "true" {
		t.Fatal("the repeat of a move must be a replay")
	}
	if a.count(`SELECT count(*) FROM klar_audit`) != audits+1 {
		t.Fatal("one move writes one audit row")
	}
	// The same version again, with a new key, is stale: 409 with the current record.
	stale := a.sendKey(member, "PUT", path, "move-2", map[string]any{"version": card.Version, "status": from})
	expect(t, stale, 409)
	var p problemBody
	stale.into(t, &p)
	if p.Code != "conflict" || p.Current == nil {
		t.Fatalf("conflict: %s", stale.Raw)
	}
	a.get(member, "/api/board?project=WEB").into(t, &board)
	found := false
	for _, col := range board.Columns {
		for _, it := range col.Items {
			if it.ID == card.ID {
				found = col.Key == target
			}
		}
	}
	if !found {
		t.Fatal("the card should now be in the target column")
	}
}

func TestBurndown(t *testing.T) {
	a := newApp(t, 600)
	var sprint int64
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE state='active' ORDER BY id LIMIT 1`).Scan(&sprint)
	path := fmt.Sprintf("/api/sprints/%d/burndown", sprint)
	expect(t, a.get("", path), 401)
	r := a.get(a.viewer(), path)
	expect(t, r, 200)
	var out struct {
		Total int       `json:"total"`
		Days  []BurnDay `json:"days"`
	}
	r.into(t, &out)
	if len(out.Days) < 2 || out.Days[0].Ideal != out.Total || out.Days[len(out.Days)-1].Ideal != 0 {
		t.Fatalf("ideal line: %s", r.Raw)
	}
	prev := -1
	for _, d := range out.Days {
		if d.Remaining == nil {
			continue
		}
		if *d.Remaining < 0 || *d.Remaining > out.Total || (prev >= 0 && *d.Remaining > prev) {
			t.Fatalf("remaining must fall and stay within the total: %s", r.Raw)
		}
		prev = *d.Remaining
	}
	expect(t, a.get(a.viewer(), "/api/sprints/99999/burndown"), 404)
}

func TestBoardMoveRefusesStrictTransition(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	// A drop on a column the workflow does not reach from here is a 409 and changes nothing.
	r := a.sendKey(mia, "PUT", fmt.Sprintf("/api/issues/%d", d.ID), "refuse-1", map[string]any{"version": 1, "status": "done"})
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "transitionNotAllowed" {
		t.Fatalf("body: %s", r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND status='backlog' AND version=1`, d.ID) != 1 {
		t.Fatal("a refused move changed the issue")
	}
}
