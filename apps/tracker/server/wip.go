package main

import (
	"database/sql"
	"fmt"
	"strings"
	"unicode/utf8"
)

// WIP limits (plan section 3): the count of a status is the number of triaged, non-deleted issues in
// it within the project's work in play, the active sprint when the project has one, else the whole
// project. This is what the board draws in its default scope, so the board's count and this one agree.

func activeSprintOf(db DB, project int64) (int64, bool) {
	var id int64
	if err := db.QueryRow(`SELECT id FROM sprints WHERE project=? AND state='active'`, project).Scan(&id); err != nil {
		return 0, false
	}
	return id, true
}

// wipWhere is the condition of an issues row (alias i) that is counted against a limit.
func wipWhere(db DB, project int64) *where {
	w := &where{}
	w.add("i.project=?", project)
	w.add("i.deleted_at = ''")
	w.add("i.triaged_at <> ''")
	if sp, ok := activeSprintOf(db, project); ok {
		w.add("i.sprint=?", sp)
	}
	return w
}

func wipLimitOf(db DB, project int64, status string) int {
	var limit sql.NullInt64
	_ = db.QueryRow(`SELECT wip_limit FROM workflow_statuses WHERE project=? AND key=?`, project, status).Scan(&limit)
	if !limit.Valid {
		return 0
	}
	return int(limit.Int64)
}

func wipCount(db DB, project int64, status string) int {
	w := wipWhere(db, project)
	w.add("i.status=?", status)
	var n int
	_ = db.QueryRow(`SELECT count(*) FROM issues i`+w.sql(), w.args...).Scan(&n)
	return n
}

// checkWip refuses a move into a full status with 409 wipLimitReached. A caller with board.override
// in the project passes with override and a reason of three characters or more; the answer says
// whether the limit was overridden, so that the caller writes the audit row.
func checkWip(c *Ctx, rec *issueRec, from, to string, override bool, reason string) (bool, error) {
	if from == to {
		return false, nil
	}
	limit := wipLimitOf(c.DB, rec.Project, to)
	if limit == 0 {
		return false, nil
	}
	if wipCount(c.DB, rec.Project, to) < limit {
		return false, nil
	}
	if override {
		if err := requireProject(c, "board.override", rec.Project); err != nil {
			return false, err
		}
		if utf8.RuneCountInString(strings.TrimSpace(reason)) < 3 {
			return false, c.Invalid("reason", "Give a reason of at least 3 characters.", "Oppgi en grunn på minst 3 tegn.")
		}
		return true, nil
	}
	var name string
	_ = c.DB.QueryRow(`SELECT name FROM workflow_statuses WHERE project=? AND key=?`, rec.Project, to).Scan(&name)
	p := c.Fail(409, "wipLimitReached",
		fmt.Sprintf("%s is at its limit of %d. Finish something there first.", name, limit),
		fmt.Sprintf("%s har nådd grensen på %d. Fullfør noe der først.", name, limit))
	p.Fields["status"] = fmt.Sprintf(c.Say("%s is at its limit of %d.", "%s har nådd grensen på %d."), name, limit)
	return false, p
}

func auditOverride(c *Ctx, rec *issueRec, to, reason string) error {
	to = statusName(c.DB, rec.Project, to)
	return c.Audit("board.override", "issue", rec.ID, fmt.Sprintf("Moved %s into %s over its WIP limit: %s", rec.key(), to, strings.TrimSpace(reason)),
		map[string]string{"reason": strings.TrimSpace(reason), "status": to, "method": c.R.Method, "path": c.R.URL.Path})
}

// ---- rank -------------------------------------------------------------------------------------

// rebalanceRanks rewrites the ranks of a project in their order with gaps of 1 024. It changes no
// version and no updated_at (the rank is not an issue field in the sense of "One writer").
func rebalanceRanks(db DB, project int64) error {
	rows, err := db.Query(`SELECT id FROM issues WHERE project=? ORDER BY rank,id`, project)
	if err != nil {
		return err
	}
	ids := []int64{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for i, id := range ids {
		if _, err = db.Exec(`UPDATE issues SET rank=? WHERE id=?`, int64(i+1)*1024, id); err != nil {
			return err
		}
	}
	return nil
}

// rankNextTo puts issue id directly before or after ref in the project's order: the midpoint of the
// gap, with a rebalance when the gap is under 2. The neighbour must be in the same project.
func rankNextTo(db DB, id, ref int64, after bool) (int64, error) {
	var project, refProject int64
	if err := db.QueryRow(`SELECT project FROM issues WHERE id=?`, id).Scan(&project); err != nil {
		return 0, err
	}
	if err := db.QueryRow(`SELECT project FROM issues WHERE id=? AND deleted_at=''`, ref).Scan(&refProject); err != nil || refProject != project || ref == id {
		return 0, errMissing
	}
	for attempt := 0; attempt < 2; attempt++ {
		var refRank int64
		if err := db.QueryRow(`SELECT rank FROM issues WHERE id=?`, ref).Scan(&refRank); err != nil {
			return 0, err
		}
		var lo, hi int64
		if after {
			lo = refRank
			var next sql.NullInt64
			_ = db.QueryRow(`SELECT min(rank) FROM issues WHERE project=? AND id<>? AND (rank>? OR (rank=? AND id>?))`, project, id, refRank, refRank, ref).Scan(&next)
			hi = lo + 2048
			if next.Valid {
				hi = next.Int64
			}
		} else {
			hi = refRank
			var prev sql.NullInt64
			_ = db.QueryRow(`SELECT max(rank) FROM issues WHERE project=? AND id<>? AND (rank<? OR (rank=? AND id<?))`, project, id, refRank, refRank, ref).Scan(&prev)
			lo = hi - 2048
			if prev.Valid {
				lo = prev.Int64
			}
		}
		if hi-lo < 2 {
			if err := rebalanceRanks(db, project); err != nil {
				return 0, err
			}
			continue
		}
		rank := lo + (hi-lo)/2
		_, err := db.Exec(`UPDATE issues SET rank=? WHERE id=?`, rank, id)
		return rank, err
	}
	return 0, fmt.Errorf("rank: no room after a rebalance")
}

type rankBody struct {
	Before *int64 `json:"before"`
	After  *int64 `json:"after"`
}

func (b rankBody) valid() bool { return (b.Before == nil) != (b.After == nil) }

func (s *Server) rankIssue(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in rankBody
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	if err = requireIssueWritable(c, id); err != nil {
		return nil, err
	}
	if !in.valid() {
		return nil, c.Invalid("before", "Send either before or after.", "Send enten before eller after.")
	}
	if rank, there := rankedNextTo(c.DB, id, in); there {
		return asItIs(c, map[string]any{"id": id, "rank": rank}, nil)
	}
	rank, err := placeRank(c, id, in)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("update", "issue", id, "Moved "+keyOf(c.DB, id)+" in the plan", request(c)); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "rank": rank}, nil
}

// rankedNextTo says whether an issue is next to its neighbour in the plan already, and with what rank.
func rankedNextTo(db DB, id int64, in rankBody) (int64, bool) {
	ref, q := int64(0), `(i.rank<r.rank OR (i.rank=r.rank AND i.id<r.id)) ORDER BY i.rank DESC,i.id DESC`
	if in.After != nil {
		ref, q = *in.After, `(i.rank>r.rank OR (i.rank=r.rank AND i.id>r.id)) ORDER BY i.rank,i.id`
	} else {
		ref = *in.Before
	}
	var next, rank int64
	err := db.QueryRow(`SELECT i.id,i.rank FROM issues r JOIN issues i ON i.project=r.project WHERE r.id=? AND r.deleted_at='' AND `+q+` LIMIT 1`, ref).Scan(&next, &rank)
	return rank, err == nil && next == id
}

func placeRank(c *Ctx, id int64, in rankBody) (int64, error) {
	ref, after := int64(0), false
	if in.After != nil {
		ref, after = *in.After, true
	} else {
		ref = *in.Before
	}
	rank, err := rankNextTo(c.DB, id, ref, after)
	if err == errMissing {
		return 0, c.Invalid("before", "The other issue must be in the same project.", "Den andre saken må være i samme prosjekt.")
	}
	return rank, err
}

// ---- the board move ------------------------------------------------------------------------------

type moveBody struct {
	Issue    int64  `json:"issue"`
	Version  int    `json:"version"`
	Status   string `json:"status"`
	Before   *int64 `json:"before"`
	After    *int64 `json:"after"`
	Override bool   `json:"override"`
	Reason   string `json:"reason"`
}

// moveCard is POST /api/board/move: the status change (transition and WIP rules), the rank next to a
// neighbour, and for an override the audit row with the reason.
func (s *Server) moveCard(c *Ctx) (any, error) {
	var in moveBody
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := requireIssueVisible(c, in.Issue); err != nil {
		return nil, err
	}
	before, err := loadIssue(c.DB, in.Issue)
	if err != nil {
		return nil, err
	}
	if err = requireWritable(c, before.Project); err != nil {
		return nil, err
	}
	if in.Version != before.Version {
		return nil, conflict(c, in.Issue, nil)
	}
	if in.Before != nil && in.After != nil {
		return nil, c.Invalid("before", "Send either before or after.", "Send enten before eller after.")
	}
	rec := *before
	rec.Labels = append([]string{}, before.Labels...)
	if bad := applyPatch(c, &rec, issuePatch{Status: Opt[string]{Set: true, Value: in.Status}}, false); len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if err = checkTransition(c, before.Project, before.Status, rec.Status); err != nil {
		return nil, err
	}
	overridden, err := checkWip(c, &rec, before.Status, rec.Status, in.Override, in.Reason)
	if err != nil {
		return nil, err
	}
	diff := changes(c.DB, before, &rec)
	if err = writeIssueFields(c.DB, c, before, &rec, "changed"); err != nil {
		return nil, err
	}
	if in.Before != nil || in.After != nil {
		if _, err = placeRank(c, in.Issue, rankBody{Before: in.Before, After: in.After}); err != nil {
			return nil, err
		}
	}
	if overridden {
		if err = auditOverride(c, &rec, rec.Status, in.Reason); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("update", "issue", in.Issue, "Moved "+rec.key()+" to "+statusName(c.DB, rec.Project, rec.Status), issueChange(c, rec.Project, diff)); err != nil {
		return nil, err
	}
	return answer(c, in.Issue, nil)
}
