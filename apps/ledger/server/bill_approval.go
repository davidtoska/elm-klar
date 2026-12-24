package main

import (
	"database/sql"
	"net/url"
	"strings"
)

// The approval of a bill (plan S26 and S27). Step 1 is decided by a controller or an administrator
// other than the author. A bill at or above company.bill_approval_threshold (gross, kroner) needs
// step 2 as well: an administrator other than the author and whoever decided step 1. The pools are
// fixed by role, and the route still demands bill.approve. The steps are rows of bill_approvals,
// one set per round (a rejected and corrected bill starts a new round); the last approval posts.

// billStepRoles names who may decide each step.
func billStepRoles(step int) []string {
	if step == 2 {
		return []string{roleAdmin}
	}
	return []string{roleController, roleAdmin}
}

func maySitAt(role string, step int) bool {
	if !roleHas(role, "bill.approve") {
		return false
	}
	for _, r := range billStepRoles(step) {
		if r == role {
			return true
		}
	}
	return false
}

// BillSeat is one person of a step: the one who decided it, or one who may.
type BillSeat struct {
	UserID    int64  `json:"userId"`
	Name      string `json:"name"`
	Decision  string `json:"decision"` // pending, approved, rejected
	Comment   string `json:"comment"`
	DecidedAt string `json:"decidedAt"`
}

// BillStep is one step of the current round.
type BillStep struct {
	Step  int        `json:"step"`
	Seats []BillSeat `json:"seats"`
}

// billPool lists the active people who may decide a step of a bill.
func billPool(db DB, author int64, step int, except int64) ([]BillSeat, error) {
	rows, err := db.Query(`SELECT id,name,role FROM users WHERE active=1 AND id<>? AND id<>? ORDER BY name`, author, except)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []BillSeat
	for rows.Next() {
		var s BillSeat
		var role string
		if err := rows.Scan(&s.UserID, &s.Name, &role); err != nil {
			return nil, err
		}
		if maySitAt(role, step) {
			s.Decision = "pending"
			out = append(out, s)
		}
	}
	return out, rows.Err()
}

// billRound is the latest round of a bill, 0 before the first submission.
func billRound(db DB, id int64) (round int, err error) {
	err = db.QueryRow(`SELECT COALESCE(MAX(round),0) FROM bill_approvals WHERE bill_id=?`, id).Scan(&round)
	return
}

// billSteps reads the steps of the latest round, a waiting one with everybody who may decide it.
func billSteps(db DB, b *Bill) ([]BillStep, error) {
	rows, err := db.Query(`SELECT a.step,a.status,COALESCE(a.approver_id,0),COALESCE(u.name,''),a.comment,a.decided_at FROM bill_approvals a LEFT JOIN users u ON u.id=a.approver_id
WHERE a.bill_id=? AND a.round=(SELECT MAX(round) FROM bill_approvals WHERE bill_id=?) ORDER BY a.step`, b.ID, b.ID)
	if err != nil {
		return nil, err
	}
	steps := []BillStep{}
	for rows.Next() {
		var st BillStep
		var seat BillSeat
		if err := rows.Scan(&st.Step, &seat.Decision, &seat.UserID, &seat.Name, &seat.Comment, &seat.DecidedAt); err != nil {
			rows.Close()
			return nil, err
		}
		if seat.Decision != "pending" {
			st.Seats = []BillSeat{seat}
		}
		steps = append(steps, st)
	}
	rows.Close()
	decided := int64(0)
	for i := range steps {
		if len(steps[i].Seats) == 1 {
			decided = steps[i].Seats[0].UserID
			continue
		}
		if steps[i].Seats, err = billPool(db, b.EnteredBy, steps[i].Step, decided); err != nil {
			return nil, err
		}
	}
	return steps, rows.Err()
}

// billBlock says why a person may not decide a submitted bill now, or "" when they may.
func billBlock(db DB, u *User, b *Bill) (string, error) {
	switch {
	case b.Status != "submitted":
		return "notSubmitted", nil
	case b.EnteredBy == u.ID:
		return "sameUser", nil
	case !maySitAt(u.Role, b.PendingStep):
		return "notYourStep", nil
	}
	var n int
	err := db.QueryRow(`SELECT COUNT(*) FROM bill_approvals WHERE bill_id=? AND approver_id=? AND status='approved'
 AND round=(SELECT MAX(round) FROM bill_approvals WHERE bill_id=?)`, b.ID, u.ID, b.ID).Scan(&n)
	if err == nil && n > 0 {
		return "alreadyDecided", nil
	}
	return "", err
}

func blockProblem(code string) error {
	switch code {
	case "":
		return nil
	case "sameUser":
		return fail(403, "sameUser", "A bill is approved by someone other than the one who entered it.")
	case "notYourStep":
		return fail(403, "notYourStep", "This step is decided by an administrator.")
	case "alreadyDecided":
		return fail(403, "alreadyDecided", "You approved the first step, so someone else decides the second.")
	}
	return fail(409, "notSubmitted", "Only a submitted bill can be decided.")
}

// awaitingMe is the condition of the bills whose waiting step this person may decide; it says the
// same as billBlock. It has no row for a role without a seat.
func awaitingMe(u *User) (string, []any) {
	one, two := boolInt(maySitAt(u.Role, 1)), boolInt(maySitAt(u.Role, 2))
	return `b.status='submitted' AND b.entered_by<>? AND EXISTS(SELECT 1 FROM bill_approvals w WHERE w.bill_id=b.id AND w.status='pending'
 AND w.step=(SELECT MIN(step) FROM bill_approvals WHERE bill_id=b.id AND status='pending') AND ((w.step=1 AND ?=1) OR (w.step=2 AND ?=1))
 AND NOT EXISTS(SELECT 1 FROM bill_approvals d WHERE d.bill_id=b.id AND d.round=w.round AND d.status='approved' AND d.approver_id=?))`,
		[]any{u.ID, one, two, u.ID}
}

func countAwaiting(db DB, u *User) (count, gross int64, err error) {
	cond, args := awaitingMe(u)
	err = db.QueryRow(`SELECT COUNT(*),COALESCE(SUM(b.gross),0) FROM bills b WHERE `+cond, args...).Scan(&count, &gross)
	return
}

func billThreshold(db DB) (int64, error) {
	return scalar(db, `SELECT bill_approval_threshold FROM company WHERE id=1`)
}

// submitBillCore opens a round with one or two steps. Nobody to decide a step is a 409 that names
// the role, and nothing changes.
func submitBillCore(db DB, at string, b *Bill) error {
	limit, err := billThreshold(db)
	if err != nil {
		return err
	}
	steps := 1
	if limit > 0 && b.Gross >= limit {
		steps = 2
	}
	round, err := billRound(db, b.ID)
	if err != nil {
		return err
	}
	for step := 1; step <= steps; step++ {
		pool, err := billPool(db, b.EnteredBy, step, 0)
		if err != nil {
			return err
		}
		if len(pool) == 0 {
			if step == 2 {
				return fail(409, "noApprover", "No other administrator can approve the second step of this bill.")
			}
			return fail(409, "noApprover", "No other controller or administrator can approve this bill.")
		}
		if _, err := db.Exec(`INSERT INTO bill_approvals(bill_id,step,round,status) VALUES(?,?,?,'pending')`, b.ID, step, round+1); err != nil {
			return err
		}
	}
	_, err = db.Exec(`UPDATE bills SET status='submitted',version=version+1,updated_at=? WHERE id=?`, at, b.ID)
	return err
}

// notifyBill tells everybody who may decide the waiting step that the bill waits for them.
func notifyBill(db DB, at string, b *Bill, step int, except int64) error {
	pool, err := billPool(db, b.EnteredBy, step, except)
	if err != nil {
		return err
	}
	var users []int64
	for _, s := range pool {
		users = append(users, s.UserID)
	}
	return notifyUsers(db, at, users, "bill.awaiting", map[string]any{"number": b.Number, "supplier": b.SupplierName, "amount": b.Gross}, "bill", b.ID)
}

func submitBill(c *Ctx) (any, error) {
	b, err := pathBill(c)
	if err != nil {
		return nil, err
	}
	if b.Status != "draft" {
		return nil, fail(409, "notDraft", "Only a draft can be submitted.")
	}
	if err := submitBillCore(c.db, c.stamp(), b); err != nil {
		return nil, err
	}
	if err := notifyBill(c.db, c.stamp(), b, 1, c.user.ID); err != nil {
		return nil, err
	}
	if err := c.audit("bill.submit", "bill", b.ID, b.Number); err != nil {
		return nil, err
	}
	return billDetail(c, b.ID)
}

// approveStepCore records an approval; the last step posts the bill. It answers whether it did.
func approveStepCore(db DB, u *User, at string, b *Bill) (posted bool, err error) {
	block, err := billBlock(db, u, b)
	if err != nil {
		return false, err
	}
	if err := blockProblem(block); err != nil {
		return false, err
	}
	if _, err := db.Exec(`UPDATE bill_approvals SET status='approved',approver_id=?,decided_at=? WHERE bill_id=? AND status='pending' AND step=?`, u.ID, at, b.ID, b.PendingStep); err != nil {
		return false, err
	}
	var next int
	if err := db.QueryRow(`SELECT COALESCE(MIN(step),0) FROM bill_approvals WHERE bill_id=? AND status='pending'`, b.ID).Scan(&next); err != nil {
		return false, err
	}
	if next == 0 {
		return true, approveBillCore(db, u.ID, at, b)
	}
	pool, err := billPool(db, b.EnteredBy, next, u.ID)
	if err != nil {
		return false, err
	}
	if len(pool) == 0 {
		return false, fail(409, "noApprover", "No other administrator can approve the second step of this bill.")
	}
	if _, err := db.Exec(`UPDATE bills SET version=version+1,updated_at=? WHERE id=?`, at, b.ID); err != nil {
		return false, err
	}
	return false, notifyBill(db, at, b, next, u.ID)
}

func approveBill(c *Ctx) (any, error) {
	b, err := pathBill(c)
	if err != nil {
		return nil, err
	}
	if _, err := approveStepCore(c.db, c.user, c.stamp(), b); err != nil {
		return nil, err
	}
	if err := c.audit("bill.approve", "bill", b.ID, b.Number); err != nil {
		return nil, err
	}
	return billDetail(c, b.ID)
}

// approveBillCore posts an approved bill: debit each expense account with its net and the input
// VAT account of each code with its tax (a reverse-charge code posts the pair that cancels),
// credit accounts payable with the gross.
func approveBillCore(db DB, userID int64, at string, b *Bill) error {
	ap, err := accountIDByKey(db, "ap")
	if err != nil {
		return err
	}
	v := fieldErrors{}
	period, err := checkPostingDate(db, b.BillDate, v)
	if err != nil {
		return err
	}
	if len(v) > 0 {
		return fail(409, "periodClosed", v["date"])
	}
	var lines []lineInput
	base := map[string]int64{}
	tax := map[string]int64{}
	for _, l := range b.Lines {
		lines = append(lines, lineInput{AccountID: l.AccountID, Debit: l.Net, VatCode: l.VatCode, Memo: l.Description})
		if l.VatCode != "" {
			base[l.VatCode] += l.Net
			tax[l.VatCode] += l.Vat
		}
	}
	for _, code := range sortedKeys(base) {
		info, _, err := loadVat(db, code)
		if err != nil {
			return err
		}
		n := tax[code]
		if info.Direction == "reverse" {
			n = taxOnNet(base[code], info.RateBp)
		}
		if n == 0 {
			continue
		}
		lines = append(lines, lineInput{AccountID: info.Account, Debit: n, VatCode: code, vatBase: base[code], generated: true})
		if info.Direction == "reverse" {
			lines = append(lines, lineInput{AccountID: info.Reverse, Credit: n, VatCode: code, vatBase: base[code], generated: true})
		}
	}
	lines = append(lines, lineInput{AccountID: ap, Credit: b.Gross})
	id := b.ID
	entry, _, err := postEntry(db, entryHeader{At: at, Date: b.BillDate, PeriodID: period, Memo: "Bill " + b.Number + " " + b.SupplierName,
		Currency: "NOK", RatePpm: ppm, Source: "bill", SourceID: &id, UserID: userID}, baseLines(lines, ppm))
	if err != nil {
		return err
	}
	if err := supplierOnLine(db, entry, ap, b.SupplierID); err != nil {
		return err
	}
	_, err = db.Exec(`UPDATE bills SET status='approved',entry_id=?,version=version+1,updated_at=? WHERE id=?`, entry, at, b.ID)
	return err
}

// supplierOnLine names the supplier on the payable line of an entry.
func supplierOnLine(db DB, entry, ap, supplier int64) error {
	_, err := db.Exec(`UPDATE journal_lines SET supplier_id=? WHERE entry_id=? AND account_id=?`, supplier, entry, ap)
	return err
}

func sortedKeys(m map[string]int64) []string {
	var out []string
	for k := range m {
		out = append(out, k)
	}
	for i := 1; i < len(out); i++ {
		for j := i; j > 0 && out[j] < out[j-1]; j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	return out
}

func rejectBill(c *Ctx) (any, error) {
	b, err := pathBill(c)
	if err != nil {
		return nil, err
	}
	comment, err := reasonOf(c, "comment", "Say why the bill is rejected.")
	if err != nil {
		return nil, err
	}
	block, err := billBlock(c.db, c.user, b)
	if err != nil {
		return nil, err
	}
	if err := blockProblem(block); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE bill_approvals SET status='rejected',approver_id=?,comment=?,decided_at=? WHERE bill_id=? AND status='pending' AND step=?`,
		c.user.ID, comment, c.stamp(), b.ID, b.PendingStep); err != nil {
		return nil, err
	}
	// The steps after the one that said no are never asked.
	if _, err := c.db.Exec(`DELETE FROM bill_approvals WHERE bill_id=? AND status='pending'`, b.ID); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE bills SET status='rejected',version=version+1,updated_at=? WHERE id=?`, c.stamp(), b.ID); err != nil {
		return nil, err
	}
	if err := notifyUsers(c.db, c.stamp(), []int64{b.EnteredBy}, "bill.rejected", map[string]any{"number": b.Number, "supplier": b.SupplierName, "comment": comment}, "bill", b.ID); err != nil {
		return nil, err
	}
	if err := c.audit("bill.reject", "bill", b.ID, b.Number+": "+comment); err != nil {
		return nil, err
	}
	return billDetail(c, b.ID)
}

// reasonOf reads a required text of the body: 1 to 200 characters.
func reasonOf(c *Ctx, field, missing string) (string, error) {
	var in map[string]string
	if err := c.decode(&in); err != nil {
		return "", err
	}
	text := strings.TrimSpace(in[field])
	if text == "" {
		return "", fieldErrors{field: missing}.err()
	}
	if len([]rune(text)) > 200 {
		return "", fieldErrors{field: "Use at most 200 characters."}.err()
	}
	return text, nil
}

func voidBill(c *Ctx) (any, error) {
	b, err := pathBill(c)
	if err != nil {
		return nil, err
	}
	if b.Status != "draft" && b.Status != "rejected" {
		return nil, fail(409, "notVoidable", "Only a draft or a rejected bill can be voided. An approved bill is reversed.")
	}
	if err := closeBill(c, b, ""); err != nil {
		return nil, err
	}
	if err := c.audit("bill.void", "bill", b.ID, b.Number); err != nil {
		return nil, err
	}
	return billDetail(c, b.ID)
}

// closeBill sets a bill void and frees the supplier's invoice number, which is unique per
// supplier, so the same invoice can be entered again.
func closeBill(c *Ctx, b *Bill, note string) error {
	_, err := c.db.Exec(`UPDATE bills SET status='void',supplier_ref=supplier_ref||' ('||number||')',memo=CASE WHEN ?='' THEN memo ELSE ? END,version=version+1,updated_at=? WHERE id=?`,
		note, note, c.stamp(), b.ID)
	return err
}

// reverseBill takes back an approved bill nobody has paid: a mirror entry dated today, and the bill
// is void. It needs journal.reverse and a reason.
func reverseBill(c *Ctx) (any, error) {
	b, err := pathBill(c)
	if err != nil {
		return nil, err
	}
	reason, err := reasonOf(c, "reason", "Give a reason for the reversal.")
	if err != nil {
		return nil, err
	}
	if b.Status == "paid" || (b.Status == "approved" && b.Paid != 0) {
		return nil, fail(409, "hasPayments", "This bill has payments. Undo them first.")
	}
	if b.Status != "approved" || b.EntryID == nil {
		return nil, fail(409, "notReversible", "Only an approved bill can be reversed.")
	}
	date := c.today
	if date < b.BillDate {
		date = b.BillDate
	}
	if _, err := mirrorEntry(c.db, c.user.ID, c.stamp(), *b.EntryID, date, "Reversal of bill "+b.Number+": "+reason, "bill", b.SupplierID); err != nil {
		return nil, err
	}
	if err := closeBill(c, b, "Reversed: "+reason); err != nil {
		return nil, err
	}
	if err := c.audit("bill.reverse", "bill", b.ID, b.Number+": "+reason); err != nil {
		return nil, err
	}
	return billDetail(c, b.ID)
}

// bulkApprove approves the bills picked, or every submitted bill of a list query except some. Each
// bill is decided on its own: a refused one is undone alone and named with its reason.
func bulkApprove(c *Ctx) (any, error) {
	var in bulkBody
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if (in.Query == nil) == (in.IDs == nil) {
		return nil, fieldErrors{"ids": "Send either ids or a query."}.err()
	}
	ids := in.IDs
	if in.Query != nil {
		q, err := url.ParseQuery(*in.Query)
		if err != nil {
			return nil, fieldErrors{"query": "The query string is malformed."}.err()
		}
		q.Set("status", "submitted")
		c.r.URL.RawQuery = q.Encode()
		skip := map[int64]bool{}
		for _, id := range in.Except {
			skip[id] = true
		}
		l := billList(c)
		if err := c.refused(); err != nil {
			return nil, err
		}
		ids = []int64{}
		if _, err := c.All(l, 5000, func(r *sql.Rows) error {
			b, err := scanBill(r, c.today)
			if err == nil && !skip[b.ID] {
				ids = append(ids, b.ID)
			}
			return err
		}); err != nil {
			return nil, err
		}
	}
	if len(ids) > 200 {
		return nil, fieldErrors{"ids": "Approve at most 200 bills at a time."}.err()
	}
	results, approved := []bulkResult{}, 0
	for _, id := range ids {
		res := bulkResult{ID: id}
		b, err := loadBill(c.db, id, c.today)
		if err == nil {
			res.Number = b.Number
			if _, err := c.db.Exec(`SAVEPOINT bulk_bill`); err != nil {
				return nil, err
			}
			_, err = approveStepCore(c.db, c.user, c.stamp(), b)
			if err != nil {
				if _, rerr := c.db.Exec(`ROLLBACK TO bulk_bill`); rerr != nil {
					return nil, rerr
				}
			}
			if _, rerr := c.db.Exec(`RELEASE bulk_bill`); rerr != nil {
				return nil, rerr
			}
			if err == nil {
				if err := c.audit("bill.approve", "bill", id, b.Number); err != nil {
					return nil, err
				}
				res.OK = true
				approved++
				results = append(results, res)
				continue
			}
			res.Code, res.Message, err = refusalOf(c, err)
			if err != nil {
				return nil, err
			}
		} else if res.Code, res.Message, err = refusalOf(c, err); err != nil {
			return nil, err
		}
		results = append(results, res)
	}
	return map[string]any{"approved": approved, "refused": len(results) - approved, "results": results}, nil
}

// refusalOf is the code and the text, in the caller's language, of a refused row; anything but a
// Problem is a real error.
func refusalOf(c *Ctx, err error) (code, message string, failure error) {
	p, ok := localized(c, err).(*Problem)
	if !ok || p.Status >= 500 {
		return "", "", err
	}
	return p.Code, p.Message, nil
}

func pathBill(c *Ctx) (*Bill, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadBill(c.db, id, c.today)
}
