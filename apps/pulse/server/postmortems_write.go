package main

import (
	"fmt"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Postmortems, the write side (plan 3.2): draft -> in_review -> published, or back to draft when a
// reviewer rejects. A state refusal is a 409 with the postmortem as it is now.

func (c *Ctx) postmortemRefusal(id int64, code, en, nb string) error {
	d, err := c.postmortemDetailOf(id)
	if err != nil {
		return err
	}
	return &Problem{Status: 409, Code: code, Message: c.Say(en, nb), Fields: map[string]string{}, Current: d}
}

func (c *Ctx) auditPostmortem(action string, p *postmortemRow, verb string, detail any) error {
	return c.Audit(action, "postmortem", fmtID(p.ID), c.User.Name+" "+verb+" the postmortem of "+incidentLabel(p.Number), detail)
}

// notifyPostmortem tells a person about a postmortem, unless they did it themselves.
func (c *Ctx) notifyPostmortem(userID int64, p *postmortemRow, kind string, params map[string]any) error {
	if userID == c.User.ID {
		return nil
	}
	return klar.Notify(c.DB, c.Now(), klar.Notification{Kind: kind, Params: params, Entity: "postmortem", EntityID: p.ID}, userID)
}

// noticeParams names the postmortem in a notice: the incident, as people call it, and the title.
func (p *postmortemRow) noticeParams() map[string]any {
	return map[string]any{"incident": incidentLabel(p.Number), "postmortem": p.Title}
}

// createPostmortem is POST /incidents/:number/postmortem: one per incident, and only when it is resolved.
func (s *Server) createPostmortem(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	d, err := c.incidentDetailOf(o)
	if err != nil {
		return nil, err
	}
	switch {
	case d.PostmortemID != nil:
		return nil, c.postmortemRefusal(*d.PostmortemID, "alreadyExists", "This incident has a postmortem already.", "Denne hendelsen har allerede en etteranalyse.")
	case o.Status != "resolved" || o.MergedInto != nil:
		return nil, c.problem(&refused{"notResolved", "A postmortem starts when the incident is resolved.", "En etteranalyse starter når hendelsen er løst."}, n)
	}
	body, err := c.draftBody(d)
	if err != nil {
		return nil, err
	}
	cause := "unknown"
	if d.SuspectDeploy != nil {
		cause = "deploy"
	}
	res, err := c.DB.Exec(`INSERT INTO postmortems(incident_id,status,body_md,root_cause,author_id) VALUES(?,'draft',?,?,?)`, o.id, body, cause, c.User.ID)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	p, _, err := c.postmortemByID(id)
	if err != nil {
		return nil, err
	}
	if err = c.auditPostmortem("postmortem.create", &p, "started", nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.postmortemDetailOf(id)
}

type postmortemBody struct {
	Body        string     `json:"body"`
	RootCause   string     `json:"rootCause"`
	ActionItems []itemBody `json:"actionItems"`
	Version     int        `json:"version"`
}

// updatePostmortem is PUT /postmortems/:id: the document, its root cause and its action items as rows.
// A row with an id changes that item, a row without one adds an item, an item left out is removed.
func (s *Server) updatePostmortem(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	p, oldBody, err := c.postmortemByID(id)
	if err != nil {
		return nil, err
	}
	var b postmortemBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if p.Status != "draft" {
		return nil, c.postmortemRefusal(id, "notDraft", "Only a draft can be edited.", "Bare et utkast kan endres.")
	}
	if b.Version != p.Version {
		return nil, c.postmortemRefusal(id, "conflict", "Someone else saved this postmortem first.", "Noen andre lagret denne etteranalysen først.")
	}
	f := map[string]string{}
	if n := utf8.RuneCountInString(strings.TrimSpace(b.Body)); n < 1 || n > 50_000 {
		f["body"] = c.Say("Write 1 to 50 000 characters.", "Skriv 1 til 50 000 tegn.")
	}
	if !slices.Contains(rootCauses, b.RootCause) {
		f["rootCause"] = c.Say("Choose a root cause.", "Velg en rotårsak.")
	}
	if len(b.ActionItems) > 30 {
		f["actionItems"] = c.Say("Use at most 30 action items.", "Bruk høyst 30 tiltak.")
	}
	existing, err := c.itemsOfPostmortem(id)
	if err != nil {
		return nil, err
	}
	was := map[int64]*actionItem{}
	for i := range existing {
		was[existing[i].ID] = &existing[i]
	}
	kept := map[int64]bool{}
	for i := range b.ActionItems {
		row, prefix := &b.ActionItems[i], "actionItems."+strconv.Itoa(i)+"."
		if row.Status == "" { // the editor has no status: a new item is open, another keeps what it has
			row.Status = "open"
			if old := was[row.ID]; old != nil {
				row.Status, row.Reason = old.Status, old.Reason
			}
		}
		if row.ID != 0 && (was[row.ID] == nil || kept[row.ID]) {
			f[prefix+"title"] = c.Say("This action item is not in the postmortem any more.", "Dette tiltaket finnes ikke lenger i etteranalysen.")
			continue
		}
		kept[row.ID] = true
		c.checkItem(row, prefix, f)
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	for _, old := range existing {
		if !kept[old.ID] {
			if _, err = c.DB.Exec(`DELETE FROM action_items WHERE id=?`, old.ID); err != nil {
				return nil, err
			}
		}
	}
	for i := range b.ActionItems {
		row := &b.ActionItems[i]
		if row.ID != 0 {
			err = c.saveItem(was[row.ID], row)
		} else {
			_, err = c.DB.Exec(`INSERT INTO action_items(postmortem_id,incident_id,title,owner_id,due,priority,status,reason,done_at) VALUES(?,?,?,?,?,?,?,NULLIF(?,''),?)`,
				id, p.incidentID, row.Title, row.OwnerID, row.Due, row.Priority, row.Status, row.Reason, c.doneStamp(nil, row.Status))
		}
		if err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE postmortems SET body_md=?,root_cause=?,version=version+1 WHERE id=?`, b.Body, b.RootCause, id); err != nil {
		return nil, err
	}
	changes := []map[string]any{}
	if b.RootCause != p.RootCause {
		changes = append(changes, map[string]any{"field": "rootCause", "from": p.RootCause, "to": b.RootCause})
	}
	if b.Body != oldBody {
		changes = append(changes, map[string]any{"field": "body", "from": fmt.Sprintf("%d characters", utf8.RuneCountInString(oldBody)), "to": fmt.Sprintf("%d characters", utf8.RuneCountInString(b.Body))})
	}
	if len(existing) != len(b.ActionItems) {
		changes = append(changes, map[string]any{"field": "actionItems", "from": len(existing), "to": len(b.ActionItems)})
	}
	if err = c.auditPostmortem("postmortem.update", &p, "edited", map[string]any{"changes": changes}); err != nil {
		return nil, err
	}
	return c.postmortemDetailOf(id)
}

// canBeReviewer: an active person who may comment (not a viewer) and who did not write the document.
func (c *Ctx) canBeReviewer(userID, authorID int64) bool {
	var role string
	if userID == authorID || c.DB.QueryRow(`SELECT role FROM users WHERE id=? AND active=1`, userID).Scan(&role) != nil {
		return false
	}
	return slices.Contains(permissions["incident.note"], role)
}

// requestReview is POST /postmortems/:id/request-review: a draft goes to one reviewer or more. Older
// decisions are dropped: the document may have changed since.
func (s *Server) requestReview(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	p, _, err := c.postmortemByID(id)
	if err != nil {
		return nil, err
	}
	var b struct {
		seen
		ReviewerIDs []int64 `json:"reviewerIds"`
	}
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if p.Status != "draft" {
		return nil, c.postmortemRefusal(id, "notDraft", "Only a draft can be sent to review.", "Bare et utkast kan sendes til gjennomgang.")
	}
	slices.Sort(b.ReviewerIDs)
	b.ReviewerIDs = slices.Compact(b.ReviewerIDs)
	if len(b.ReviewerIDs) == 0 || len(b.ReviewerIDs) > 10 {
		return nil, c.invalid(map[string]string{"reviewerIds": c.Say("Choose 1 to 10 reviewers.", "Velg 1 til 10 som skal gå gjennom.")})
	}
	for _, user := range b.ReviewerIDs {
		if !c.canBeReviewer(user, p.authorID) {
			return nil, c.invalid(map[string]string{"reviewerIds": c.Say("Choose active people who may comment, other than the author.", "Velg aktive personer som kan kommentere, og ikke forfatteren.")})
		}
	}
	if _, err = c.DB.Exec(`DELETE FROM postmortem_reviews WHERE postmortem_id=?`, id); err != nil {
		return nil, err
	}
	for _, user := range b.ReviewerIDs {
		if _, err = c.DB.Exec(`INSERT INTO postmortem_reviews(postmortem_id,user_id,decision,comment,at) VALUES(?,?,'pending','',?)`, id, user, stamp(c.Now())); err != nil {
			return nil, err
		}
		if err = c.notifyPostmortem(user, &p, "postmortem.review", p.noticeParams()); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE postmortems SET status='in_review',version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.auditPostmortem("postmortem.requestReview", &p, "asked for a review of", map[string]any{"reviewers": b.ReviewerIDs}); err != nil {
		return nil, err
	}
	return c.postmortemDetailOf(id)
}

// reviewPostmortem is POST /postmortems/:id/review {decision, comment}: a named reviewer, or anyone with
// postmortem.review, never the author. A rejection needs a reason; it becomes a comment and the
// postmortem is a draft again.
func (s *Server) reviewPostmortem(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	p, _, err := c.postmortemByID(id)
	if err != nil {
		return nil, err
	}
	var named int
	if err = c.DB.QueryRow(`SELECT COUNT(*) FROM postmortem_reviews WHERE postmortem_id=? AND user_id=?`, id, c.User.ID).Scan(&named); err != nil {
		return nil, err
	}
	if named == 0 {
		if err = c.Require("postmortem.review"); err != nil {
			return nil, err
		}
	}
	var b struct {
		seen
		Decision string `json:"decision"`
		Comment  string `json:"comment"`
	}
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	b.Comment = strings.TrimSpace(b.Comment)
	switch {
	case !slices.Contains([]string{"approve", "reject"}, b.Decision):
		return nil, c.invalid(map[string]string{"decision": c.Say("Choose approve or reject.", "Velg approve eller reject.")})
	case b.Decision == "reject" && b.Comment == "":
		return nil, c.invalid(map[string]string{"comment": c.Say("Say what should change.", "Si hva som bør endres.")})
	case utf8.RuneCountInString(b.Comment) > 4000:
		return nil, c.invalid(map[string]string{"comment": c.Say("Use at most 4000 characters.", "Bruk høyst 4000 tegn.")})
	case p.Status != "in_review":
		return nil, c.postmortemRefusal(id, "notInReview", "This postmortem is not in review.", "Denne etteranalysen er ikke til gjennomgang.")
	case p.authorID == c.User.ID:
		return nil, c.Fail(403, "ownPostmortem", "The author cannot review their own postmortem.", "Forfatteren kan ikke gå gjennom sin egen etteranalyse.")
	}
	now := stamp(c.Now())
	decision := map[string]string{"approve": "approved", "reject": "rejected"}[b.Decision]
	if _, err = c.DB.Exec(`INSERT INTO postmortem_reviews(postmortem_id,user_id,decision,comment,at) VALUES(?,?,?,?,?)
ON CONFLICT(postmortem_id,user_id) DO UPDATE SET decision=excluded.decision,comment=excluded.comment,at=excluded.at`, id, c.User.ID, decision, b.Comment, now); err != nil {
		return nil, err
	}
	if b.Decision == "reject" {
		if _, err = c.DB.Exec(`INSERT INTO postmortem_comments(postmortem_id,author_id,body_md,at) VALUES(?,?,?,?)`, id, c.User.ID, b.Comment, now); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`UPDATE postmortems SET status='draft',version=version+1 WHERE id=?`, id); err != nil {
			return nil, err
		}
	}
	params := p.noticeParams()
	params["by"], params["decision"] = c.User.Name, decision
	if err = c.notifyPostmortem(p.authorID, &p, "postmortem.reviewed", params); err != nil {
		return nil, err
	}
	if err = c.auditPostmortem("postmortem.review", &p, decision, map[string]any{"decision": decision}); err != nil {
		return nil, err
	}
	return c.postmortemDetailOf(id)
}

// publishPostmortem is POST /postmortems/:id/publish: every reviewer approved and no thread is open.
func (s *Server) publishPostmortem(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	d, err := c.postmortemDetailOf(id)
	if err != nil {
		return nil, err
	}
	if d.Status != "in_review" {
		return nil, c.postmortemRefusal(id, "notInReview", "Only a postmortem in review can be published.", "Bare en etteranalyse til gjennomgang kan publiseres.")
	}
	for _, r := range d.Reviews {
		if r.Decision != "approved" {
			return nil, c.postmortemRefusal(id, "needsApproval", r.User.Name+" has not approved it yet.", r.User.Name+" har ikke godkjent den ennå.")
		}
	}
	if d.UnresolvedThreads > 0 {
		return nil, c.postmortemRefusal(id, "openComments", fmt.Sprintf("Resolve the open comments first (%d).", d.UnresolvedThreads), fmt.Sprintf("Løs de åpne kommentarene først (%d).", d.UnresolvedThreads))
	}
	if _, err = c.DB.Exec(`UPDATE postmortems SET status='published',published_at=?,version=version+1 WHERE id=?`, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if err = c.notifyPostmortem(d.authorID, &d.postmortemRow, "postmortem.published", d.noticeParams()); err != nil {
		return nil, err
	}
	for _, item := range d.ActionItems {
		if item.Status == "open" {
			if err = c.notifyPostmortem(item.Owner.ID, &d.postmortemRow, "actionItem.assigned", map[string]any{"item": item.Title, "due": item.Due}); err != nil {
				return nil, err
			}
		}
	}
	if err = c.auditPostmortem("postmortem.publish", &d.postmortemRow, "published", nil); err != nil {
		return nil, err
	}
	return c.postmortemDetailOf(id)
}

// addPostmortemComment is POST /postmortems/:id/comments: a thread, or a reply to one. Append-only.
func (s *Server) addPostmortemComment(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	p, _, err := c.postmortemByID(id)
	if err != nil {
		return nil, err
	}
	var b struct {
		Body     string `json:"body"`
		ParentID *int64 `json:"parentId"`
	}
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	b.Body = strings.TrimSpace(b.Body)
	if n := utf8.RuneCountInString(b.Body); n < 1 || n > 4000 {
		return nil, c.invalid(map[string]string{"body": c.Say("Write 1 to 4000 characters.", "Skriv 1 til 4000 tegn.")})
	}
	if p.Status == "published" {
		return nil, c.postmortemRefusal(id, "published", "A published postmortem takes no more comments.", "En publisert etteranalyse tar ikke imot flere kommentarer.")
	}
	if b.ParentID != nil {
		var ok int
		if err = c.DB.QueryRow(`SELECT COUNT(*) FROM postmortem_comments WHERE id=? AND postmortem_id=? AND parent_id IS NULL`, *b.ParentID, id).Scan(&ok); err != nil {
			return nil, err
		}
		if ok == 0 {
			return nil, c.invalid(map[string]string{"parentId": c.Say("There is no such thread here.", "Det finnes ingen slik tråd her.")})
		}
	}
	if _, err = c.DB.Exec(`INSERT INTO postmortem_comments(postmortem_id,parent_id,author_id,body_md,at) VALUES(?,?,?,?,?)`, id, b.ParentID, c.User.ID, b.Body, stamp(c.Now())); err != nil {
		return nil, err
	}
	if err = c.notifyPostmortem(p.authorID, &p, "postmortem.comment",
		map[string]any{"incident": incidentLabel(p.Number), "by": c.User.Name, "text": firstLine(b.Body)}); err != nil {
		return nil, err
	}
	if err = c.auditPostmortem("postmortem.comment", &p, "commented on", nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.postmortemDetailOf(id)
}

func firstLine(text string) string {
	line, _, _ := strings.Cut(text, "\n")
	if r := []rune(line); len(r) > 140 {
		return string(r[:139]) + "…"
	}
	return line
}

// resolvePostmortemComment is POST /postmortem-comments/:id/resolve {resolved}: a thread, or open again.
func (s *Server) resolvePostmortemComment(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	var postmortem int64
	var was bool
	if err = c.DB.QueryRow(`SELECT postmortem_id,resolved FROM postmortem_comments WHERE id=? AND parent_id IS NULL`, id).Scan(&postmortem, &was); err != nil {
		return nil, c.NotFound()
	}
	b := struct {
		Resolved bool `json:"resolved"`
	}{true}
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	p, _, err := c.postmortemByID(postmortem)
	if err != nil {
		return nil, err
	}
	if p.Status == "published" {
		return nil, c.postmortemRefusal(postmortem, "published", "A published postmortem is read-only.", "En publisert etteranalyse kan bare leses.")
	}
	if was == b.Resolved { // pressed again after a lost answer: nothing more to do, or to tell in the log
		c.NoAudit()
		return c.postmortemDetailOf(postmortem)
	}
	if _, err = c.DB.Exec(`UPDATE postmortem_comments SET resolved=? WHERE id=?`, b.Resolved, id); err != nil {
		return nil, err
	}
	verb := "resolved a comment on"
	if !b.Resolved {
		verb = "reopened a comment on"
	}
	if err = c.auditPostmortem("postmortem.comment", &p, verb, nil); err != nil {
		return nil, err
	}
	return c.postmortemDetailOf(postmortem)
}

// postmortemsForMe is what the overview's "For you" adds: reviews waiting for the person and their open
// action items due within seven days or overdue.
func (c *Ctx) postmortemsForMe() (reviews []postmortemRow, items []actionItem, err error) {
	reviews, items = []postmortemRow{}, []actionItem{}
	rows, err := c.DB.Query(`SELECT `+postmortemColumns+` FROM `+postmortemFrom+` WHERE p.status='in_review' AND EXISTS(SELECT 1 FROM postmortem_reviews r WHERE r.postmortem_id=p.id AND r.user_id=? AND r.decision='pending') ORDER BY i.opened_at DESC LIMIT 10`, c.User.ID)
	if err != nil {
		return nil, nil, err
	}
	for rows.Next() {
		p, err := scanPostmortem(rows)
		if err != nil {
			rows.Close()
			return nil, nil, err
		}
		reviews = append(reviews, p)
	}
	rows.Close()
	soon := c.Now().In(c.zone()).Add(7 * 24 * time.Hour).Format("2006-01-02")
	rows, err = c.DB.Query(`SELECT `+itemColumns+` FROM `+itemFrom+` WHERE x.status='open' AND x.owner_id=? AND x.due<=? ORDER BY x.due,x.id LIMIT 10`, c.User.ID, soon)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	for rows.Next() {
		a, err := c.scanItem(rows)
		if err != nil {
			return nil, nil, err
		}
		items = append(items, a)
	}
	return reviews, items, rows.Err()
}
