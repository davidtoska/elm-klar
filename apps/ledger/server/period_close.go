package main

import (
	"database/sql"
	"encoding/json"
	"sort"
	"strings"
)

// periodSQL is migration 15 (plan S21): the close record. period_approvals is the record of who
// was asked and who decided; periods.requested_by and closed_by are kept in step with it.
const periodSQL = `
ALTER TABLE periods ADD COLUMN close_snapshot TEXT NOT NULL DEFAULT '';
ALTER TABLE periods ADD COLUMN reopened_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE periods ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
CREATE TABLE period_approvals(
  id INTEGER PRIMARY KEY, period_id INTEGER NOT NULL REFERENCES periods(id), round INTEGER NOT NULL,
  step TEXT NOT NULL CHECK(step IN ('prepared','controller')), approver_id INTEGER NOT NULL REFERENCES users(id),
  decision TEXT NOT NULL DEFAULT 'pending' CHECK(decision IN ('pending','approved','rejected')),
  decided_at TEXT, comment TEXT NOT NULL DEFAULT '');
CREATE INDEX period_approvals_period ON period_approvals(period_id);
`

// checkItem is one line of the close checklist. A blocking item that fails stops the request;
// a warning does not.
type checkItem struct {
	Key      string `json:"key"`
	Label    string `json:"label"`
	LabelNb  string `json:"labelNb"`
	Count    int64  `json:"count"`
	Failing  bool   `json:"failing"`
	Blocking bool   `json:"blocking"`
	Href     string `json:"href"`
}

// closeSnapshot is the trial balance total stored at close: debit and credit of everything
// posted up to the end of the period, in the base currency.
type closeSnapshot struct {
	Debit    int64 `json:"debit"`
	Credit   int64 `json:"credit"`
	Accounts int64 `json:"accounts"`
	Entries  int64 `json:"entries"`
}

func totalsThrough(db DB, end string) (closeSnapshot, error) {
	var s closeSnapshot
	err := db.QueryRow(`SELECT COALESCE(SUM(base_debit),0),COALESCE(SUM(base_credit),0),COUNT(DISTINCT account_id),
 (SELECT COUNT(*) FROM journal_entries WHERE entry_date<=?1) FROM journal_lines WHERE entry_date<=?1`, end).
		Scan(&s.Debit, &s.Credit, &s.Accounts, &s.Entries)
	return s, err
}

// periodChecklist computes the checklist of plan 5.3 for a period.
func periodChecklist(db DB, p *Period) ([]checkItem, error) {
	one := func(q string, args ...any) (int64, error) {
		var n int64
		err := db.QueryRow(q, args...).Scan(&n)
		return n, err
	}
	var items []checkItem
	add := func(key, en, nb string, n int64, blocking bool, href string) {
		items = append(items, checkItem{Key: key, Label: en, LabelNb: nb, Count: n, Failing: n != 0, Blocking: blocking, Href: href})
	}
	n, err := one(`SELECT COUNT(*) FROM bank_transactions WHERE status='open' AND txn_date>=? AND txn_date<=?`, p.Start, p.End)
	if err != nil {
		return nil, err
	}
	add("bank", "No open bank lines dated in the period", "Ingen åpne banklinjer datert i perioden", n, true, "/bank")
	n, err = one(`SELECT COUNT(*) FROM invoices WHERE status='draft' AND issue_date>=? AND issue_date<=?`, p.Start, p.End)
	if err != nil {
		return nil, err
	}
	add("drafts", "No draft invoices dated in the period", "Ingen fakturakladder datert i perioden", n, true, "/invoices?status=draft")
	var debit, credit int64
	if err := db.QueryRow(`SELECT COALESCE(SUM(base_debit),0),COALESCE(SUM(base_credit),0) FROM journal_lines WHERE entry_date<=?`, p.End).Scan(&debit, &credit); err != nil {
		return nil, err
	}
	diff := debit - credit
	if diff < 0 {
		diff = -diff
	}
	add("balance", "The trial balance balances", "Saldobalansen går i balanse", diff, true, "/reports/trial-balance?to="+p.End)
	n, err = one(`SELECT COALESCE(ABS(SUM(l.base_debit-l.base_credit)),0) FROM journal_lines l JOIN accounts a ON a.id=l.account_id WHERE a.system_key='suspense' AND l.entry_date<=?`, p.End)
	if err != nil {
		return nil, err
	}
	add("suspense", "The suspense account is zero", "Mellomkontoen er null", n, true, "/accounts")
	var ar, claims int64
	if err := db.QueryRow(`SELECT COALESCE(SUM(l.base_debit-l.base_credit),0) FROM journal_lines l JOIN accounts a ON a.id=l.account_id WHERE a.system_key='ar'`).Scan(&ar); err != nil {
		return nil, err
	}
	if err := db.QueryRow(`SELECT COALESCE(SUM(base_claim-base_settled),0) FROM invoices WHERE kind='invoice' AND status<>'draft'`).Scan(&claims); err != nil {
		return nil, err
	}
	tie := ar - claims
	if tie < 0 {
		tie = -tie
	}
	add("control", "Receivables tie to the invoices", "Kundefordringer stemmer med fakturaene", tie, true, "/invoices")
	banks, err := loadBankAccounts(db)
	if err != nil {
		return nil, err
	}
	var off int64
	for _, ba := range banks {
		if ba.Difference != 0 {
			off++
		}
	}
	add("bankIdentity", "Bank accounts tie to the ledger", "Bankkontoene stemmer med hovedboken", off, true, "/bank")
	n, err = one(`SELECT COUNT(*) FROM periods WHERE label<? AND status<>'closed'`, p.Label)
	if err != nil {
		return nil, err
	}
	add("earlier", "All earlier periods are closed", "Alle tidligere perioder er lukket", n, true, "/periods")
	n, err = one(`SELECT COUNT(*) FROM bills WHERE status='submitted' AND bill_date>=? AND bill_date<=?`, p.Start, p.End)
	if err != nil {
		return nil, err
	}
	add("bills", "No bills awaiting approval dated in the period", "Ingen regninger venter på godkjenning datert i perioden", n, false, "/bills?status=submitted")
	if m := parseDay(p.End).Month(); m%2 == 0 {
		term := termContaining(parseDay(p.End))
		n, err = one(`SELECT CASE WHEN EXISTS(SELECT 1 FROM vat_returns WHERE term=? AND status='filed') THEN 0 ELSE 1 END`, term.Label)
		if err != nil {
			return nil, err
		}
		add("vat", "The VAT term "+term.Label+" is filed", "Mva-terminen "+term.Label+" er sendt inn", n, false, "/reports/vat/"+term.Label)
	}
	return items, nil
}

// firstBlock is the first failing blocking item, as the error the request answers.
func firstBlock(items []checkItem) error {
	sort.SliceStable(items, func(i, j int) bool { return items[i].Key == "earlier" && items[j].Key != "earlier" })
	for _, it := range items {
		if !it.Blocking || !it.Failing {
			continue
		}
		switch it.Key {
		case "earlier":
			return fail(409, "earlierOpen", "Close the earlier periods first.")
		case "drafts":
			return fail(409, "draftsOpen", "Issue or delete the draft invoices dated in this period first.")
		}
		return fail(409, "checklistFailed", "The checklist has a failing item. Open the period to see which one.")
	}
	return nil
}

// closePool is the seats of step "Controller": the active users with role controller or admin,
// except the requester (plan section 2).
func closePool(db DB, requester int64) ([]int64, error) {
	rows, err := db.Query(`SELECT id FROM users WHERE active=1 AND role IN ('controller','admin') AND id<>? ORDER BY id`, requester)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

func nextRound(db DB, period int64) (int64, error) {
	var r int64
	err := db.QueryRow(`SELECT COALESCE(MAX(round),0)+1 FROM period_approvals WHERE period_id=?`, period).Scan(&r)
	return r, err
}

// closeCore closes a period: the status, who and when, the stored totals, and the approvals
// (the approver's seat is approved; with seed set the whole record is written, the flow of a
// request that was never made through the screen).
func closeCore(db DB, p *Period, snap closeSnapshot, requester, approver int64, at string, seed bool) error {
	raw, _ := json.Marshal(snap)
	if seed {
		round, err := nextRound(db, p.ID)
		if err != nil {
			return err
		}
		for _, row := range []struct {
			step string
			who  int64
		}{{"prepared", requester}, {"controller", approver}} {
			if _, err := db.Exec(`INSERT INTO period_approvals(period_id,round,step,approver_id,decision,decided_at) VALUES(?,?,?,?,'approved',?)`, p.ID, round, row.step, row.who, at); err != nil {
				return err
			}
		}
		if _, err := db.Exec(`UPDATE periods SET requested_by=?,requested_at=? WHERE id=?`, requester, at, p.ID); err != nil {
			return err
		}
	} else if _, err := db.Exec(`UPDATE period_approvals SET decision='approved',decided_at=? WHERE period_id=? AND step='controller' AND approver_id=? AND decision='pending'
  AND round=(SELECT MAX(round) FROM period_approvals WHERE period_id=?)`, at, p.ID, approver, p.ID); err != nil {
		return err
	}
	_, err := db.Exec(`UPDATE periods SET status='closed',closed_by=?,closed_at=?,close_snapshot=?,version=version+1 WHERE id=?`, approver, at, string(raw), p.ID)
	return err
}

func getChecklist(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	items, err := periodChecklist(c.db, p)
	if err != nil {
		return nil, err
	}
	canRequest := firstBlock(items) == nil && p.Status == "open"
	return map[string]any{"items": items, "canRequest": canRequest}, nil
}

type seat struct {
	Step     string `json:"step"`
	Round    int64  `json:"round"`
	Approver string `json:"approver"`
	Decision string `json:"decision"`
	At       string `json:"decidedAt"`
	Comment  string `json:"comment"`
}

type periodDetail struct {
	*Period
	Approvals []seat         `json:"approvals"`
	Snapshot  *closeSnapshot `json:"snapshot,omitempty"`
	Current   *closeSnapshot `json:"current,omitempty"`
	Unchanged bool           `json:"unchanged"`
}

func getPeriod(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return periodDetailOf(c.db, id)
}

func periodDetailOf(db DB, id int64) (*periodDetail, error) {
	p, err := loadPeriod(db, id)
	if err != nil {
		return nil, err
	}
	d := &periodDetail{Period: p, Approvals: []seat{}}
	rows, err := db.Query(`SELECT a.step,a.round,u.name,a.decision,COALESCE(a.decided_at,''),a.comment FROM period_approvals a JOIN users u ON u.id=a.approver_id
WHERE a.period_id=? AND a.round=(SELECT MAX(round) FROM period_approvals WHERE period_id=?) ORDER BY a.id`, id, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var s seat
		if err := rows.Scan(&s.Step, &s.Round, &s.Approver, &s.Decision, &s.At, &s.Comment); err != nil {
			rows.Close()
			return nil, err
		}
		d.Approvals = append(d.Approvals, s)
	}
	rows.Close()
	var raw string
	if err := db.QueryRow(`SELECT close_snapshot FROM periods WHERE id=?`, id).Scan(&raw); err != nil {
		return nil, err
	}
	if raw != "" {
		var snap closeSnapshot
		if err := json.Unmarshal([]byte(raw), &snap); err == nil {
			d.Snapshot = &snap
			now, err := totalsThrough(db, p.End)
			if err != nil {
				return nil, err
			}
			d.Current = &now
			d.Unchanged = now.Debit == snap.Debit && now.Credit == snap.Credit
		}
	}
	return d, nil
}

func requestClose(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Note string `json:"note"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	if p.Status != "open" {
		return nil, fail(409, "notOpen", "Only an open period can be sent for close approval.")
	}
	items, err := periodChecklist(c.db, p)
	if err != nil {
		return nil, err
	}
	if err := firstBlock(items); err != nil {
		return nil, err
	}
	pool, err := closePool(c.db, c.user.ID)
	if err != nil {
		return nil, err
	}
	if len(pool) == 0 {
		return nil, fail(409, "noApprover", "No controller or admin other than you can approve this close. Ask an administrator to activate one.")
	}
	round, err := nextRound(c.db, id)
	if err != nil {
		return nil, err
	}
	at := c.stamp()
	if _, err := c.db.Exec(`UPDATE periods SET status='closing',requested_by=?,requested_at=?,note=?,version=version+1 WHERE id=?`, c.user.ID, at, strings.TrimSpace(in.Note), id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`INSERT INTO period_approvals(period_id,round,step,approver_id,decision,decided_at) VALUES(?,?,'prepared',?,'approved',?)`, id, round, c.user.ID, at); err != nil {
		return nil, err
	}
	for _, who := range pool {
		if _, err := c.db.Exec(`INSERT INTO period_approvals(period_id,round,step,approver_id) VALUES(?,?,'controller',?)`, id, round, who); err != nil {
			return nil, err
		}
	}
	if err := c.audit("period.request-close", "period", id, p.Label); err != nil {
		return nil, err
	}
	if err := notifyUsers(c.db, at, pool, "period.closeRequested", map[string]any{"period": p.Label, "by": c.user.Name}, "period", id); err != nil {
		return nil, err
	}
	return periodDetailOf(c.db, id)
}

// seatOf is whether the user holds a pending controller seat in the open request.
func seatOf(db DB, period, user int64) (bool, error) {
	var n int
	err := db.QueryRow(`SELECT COUNT(*) FROM period_approvals WHERE period_id=? AND step='controller' AND approver_id=? AND decision='pending'
  AND round=(SELECT MAX(round) FROM period_approvals WHERE period_id=?)`, period, user, period).Scan(&n)
	return n > 0, err
}

func approveClose(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	if p.Status != "closing" {
		return nil, fail(409, "notClosing", "This period has no close request to approve.")
	}
	var requester int64
	if err := c.db.QueryRow(`SELECT requested_by FROM periods WHERE id=?`, id).Scan(&requester); err != nil {
		return nil, err
	}
	if requester == c.user.ID {
		return nil, fail(403, "fourEyes", "A close must be approved by someone other than the person who requested it.")
	}
	if ok, err := seatOf(c.db, id, c.user.ID); err != nil {
		return nil, err
	} else if !ok {
		return nil, fail(403, "notASeat", "You do not hold a seat in this approval.")
	}
	snap, err := totalsThrough(c.db, p.End)
	if err != nil {
		return nil, err
	}
	if err := closeCore(c.db, p, snap, requester, c.user.ID, c.stamp(), false); err != nil {
		return nil, err
	}
	if err := c.audit("period.close", "period", id, p.Label); err != nil {
		return nil, err
	}
	if err := notifyUsers(c.db, c.stamp(), []int64{requester}, "period.closed", map[string]any{"period": p.Label, "by": c.user.Name}, "period", id); err != nil {
		return nil, err
	}
	return periodDetailOf(c.db, id)
}

func rejectClose(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Reason string `json:"reason"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	if p.Status != "closing" {
		return nil, fail(409, "notClosing", "This period has no close request to reject.")
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		return nil, fieldErrors{"reason": "Give a reason so the accountant knows what to fix."}.err()
	}
	if ok, err := seatOf(c.db, id, c.user.ID); err != nil {
		return nil, err
	} else if !ok {
		return nil, fail(403, "notASeat", "You do not hold a seat in this approval.")
	}
	if _, err := c.db.Exec(`UPDATE period_approvals SET decision='rejected',decided_at=?,comment=? WHERE period_id=? AND step='controller' AND approver_id=? AND decision='pending'
  AND round=(SELECT MAX(round) FROM period_approvals WHERE period_id=?)`, c.stamp(), in.Reason, id, c.user.ID, id); err != nil {
		return nil, err
	}
	// The round is over: nobody else is waited for.
	if _, err := c.db.Exec(`DELETE FROM period_approvals WHERE period_id=? AND decision='pending'`, id); err != nil {
		return nil, err
	}
	var requester int64
	_ = c.db.QueryRow(`SELECT COALESCE(requested_by,0) FROM periods WHERE id=?`, id).Scan(&requester)
	if _, err := c.db.Exec(`UPDATE periods SET status='open',requested_by=NULL,requested_at=NULL,note=?,version=version+1 WHERE id=?`, "Rejected: "+in.Reason, id); err != nil {
		return nil, err
	}
	if requester != 0 {
		if err := notifyUsers(c.db, c.stamp(), []int64{requester}, "period.closeRejected", map[string]any{"period": p.Label, "by": c.user.Name, "reason": in.Reason}, "period", id); err != nil {
			return nil, err
		}
	}
	if err := c.audit("period.reject-close", "period", id, p.Label+": "+in.Reason); err != nil {
		return nil, err
	}
	return periodDetailOf(c.db, id)
}

// reopenPeriod is the admin's way back: a typed reason, refused while a later period is closed.
func reopenPeriod(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Reason string `json:"reason"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		return nil, fieldErrors{"reason": "Give the reason for reopening this period."}.err()
	}
	if p.Status != "closed" {
		return nil, fail(409, "notClosed", "Only a closed period can be reopened.")
	}
	var later string
	err = c.db.QueryRow(`SELECT label FROM periods WHERE label>? AND status='closed' ORDER BY label LIMIT 1`, p.Label).Scan(&later)
	if err == nil {
		return nil, fail(409, "laterClosed", "A later period is closed. Reopen that one first, then this one.")
	}
	if err != sql.ErrNoRows {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE periods SET status='open',closed_by=NULL,closed_at=NULL,close_snapshot='',reopened_count=reopened_count+1,note=?,version=version+1 WHERE id=?`, "Reopened: "+in.Reason, id); err != nil {
		return nil, err
	}
	if err := c.audit("period.reopen", "period", id, p.Label+": "+in.Reason); err != nil {
		return nil, err
	}
	return periodDetailOf(c.db, id)
}
