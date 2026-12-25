package main

// Fees after issue (S31): reminders, credit notes, the documents, and what a guardian sees in the portal.

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

const (
	reminderDays = 14 // days between two reminders of one invoice
	maxChosen    = 500
	// The school's account on an invoice. There is no bank behind the demo.
	schoolAccount = "1234 56 78903"
)

// chosenInvoices reads the choice of a bulk action: the invoices named, or every match of the query of the
// list, except some, when `matching` is set.
func (c *Ctx) chosenInvoices() ([]invoice, error) {
	var in struct {
		IDs      []int64 `json:"ids"`
		Matching bool    `json:"matching"`
		Except   []int64 `json:"except"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	list, today := []invoice{}, schoolDate(c.Now())
	if in.Matching {
		except := map[int64]bool{}
		for _, id := range in.Except {
			except[id] = true
		}
		l, err := c.invoicesSpec()
		if err != nil {
			return nil, err
		}
		if _, err = c.All(l, maxChosen+1, func(rows *sql.Rows) error {
			v, err := scanInvoice(rows, today)
			if !except[v.ID] {
				list = append(list, v)
			}
			return err
		}); err != nil {
			return nil, err
		}
	} else {
		seen := map[int64]bool{}
		for _, id := range in.IDs {
			if seen[id] {
				continue
			}
			seen[id] = true
			v, err := c.loadInvoice(id)
			if err != nil {
				return nil, err
			}
			list = append(list, v)
		}
	}
	if len(list) == 0 || len(list) > maxChosen {
		return nil, c.Invalid("ids", "Choose from 1 to 500 invoices.", "Velg fra 1 til 500 fakturaer.")
	}
	return list, nil
}

// invoicesRemind reminds the payers of the invoices named, or of every match of the query of the list
// when `matching` is set. Only an overdue invoice is reminded, and at most every 14 days. When nothing is
// sent because of that rule the answer is 409 with the day of the last reminder.
func (s *Server) invoicesRemind(c *Ctx) (any, error) {
	list, err := c.chosenInvoices()
	if err != nil {
		return nil, err
	}
	today := schoolDate(c.Now())
	day, err := time.Parse("2006-01-02", today)
	if err != nil {
		return nil, err
	}
	limit := day.AddDate(0, 0, -reminderDays).Format("2006-01-02")
	sent, recent, notOverdue, last := 0, 0, 0, ""
	for _, v := range list {
		if !v.Overdue {
			notOverdue++
			continue
		}
		if on := deref(v.LastRemindedOn); on > limit {
			recent++
			if on > last {
				last = on
			}
			continue
		}
		if err = c.remind(v, today); err != nil {
			return nil, err
		}
		sent++
	}
	if sent == 0 && recent > 0 {
		return nil, c.Fail(409, "remindedRecently", "The last reminder was sent on "+last+". Wait 14 days between two reminders.", "Siste purring ble sendt "+last+". Vent 14 dager mellom to purringer.")
	}
	if sent == 0 {
		return nil, c.Fail(409, "notOverdue", "None of these invoices is overdue.", "Ingen av disse fakturaene er forfalt.")
	}
	return map[string]any{"sent": sent, "recentlyReminded": recent, "notOverdue": notOverdue}, nil
}

// remind raises the level and sends the payer a message, in both languages like every other.
func (c *Ctx) remind(v invoice, today string) error {
	now := formatMoment(c.Now())
	if _, err := c.DB.Exec(`UPDATE invoices SET reminder_level=reminder_level+1,last_reminded_on=?,version=version+1 WHERE id=?`, today, v.ID); err != nil {
		return err
	}
	what := fmt.Sprintf("%s %s", minor(v.Balance), v.Currency)
	res, err := c.DB.Exec(`INSERT INTO messages(subject,body,subject_nb,body_nb,sender_id,status,audience,created_at,sent_at,recipient_count) VALUES(?,?,?,?,?,'sent',?,?,?,1)`,
		"Reminder: invoice "+v.Number,
		fmt.Sprintf("Dear guardian,\n\nThe invoice **%s** for %s was due on %s. **%s** is still open.\n\nPlease pay with the reference %s, or contact the school office.", v.Number, v.Student, deref(v.DueOn), what, v.KID),
		"Purring: faktura "+v.Number,
		fmt.Sprintf("Kjære foresatt,\n\nFakturaen **%s** for %s forfalt %s. **%s** står fortsatt åpent.\n\nBetal med KID %s, eller ta kontakt med skolekontoret.", v.Number, v.Student, deref(v.DueOn), what, v.KID),
		c.User.ID, fmt.Sprintf(`[{"kind":"student","id":%d}]`, v.StudentID), now, now)
	if err != nil {
		return err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return err
	}
	if _, err = c.DB.Exec(`INSERT INTO message_recipients(message_id,guardian_id,student_id) VALUES(?,?,?)`, id, v.GuardianID, v.StudentID); err != nil {
		return err
	}
	return c.Audit("invoice.remind", "invoice", v.ID, fmt.Sprintf("Reminder %d of %s sent to %s", v.ReminderLevel+1, v.Number, v.Guardian), nil)
}

// invoiceCredit writes a credit note: an invoice of its own with negative lines, issued at once and asking
// for nothing. The amount comes off what is open on the original, whose status follows.
func (s *Server) invoiceCredit(c *Ctx) (any, error) {
	var in struct {
		Version int64  `json:"version"`
		Reason  string `json:"reason"`
		Lines   []struct {
			Description string `json:"description"`
			Amount      int64  `json:"amountMinor"`
		} `json:"lines"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v, err := c.invoiceAt(in.Version)
	if err != nil {
		return nil, err
	}
	if v.Status != "issued" && v.Status != "partly_paid" {
		return nil, c.Fail(409, "notPayable", "Nothing is open on this invoice.", "Ingenting står åpent på fakturaen.")
	}
	reason, err := c.reasonOf(in.Reason)
	if err != nil {
		return nil, err
	}
	f, total, lines := c.Fields(), int64(0), []invoiceLineIn{}
	if len(in.Lines) == 0 || len(in.Lines) > maxLines {
		f.Add("lines", "From 1 to 50 lines.", "Fra 1 til 50 linjer.")
	}
	for i, l := range in.Lines {
		at, text := fmt.Sprintf("lines.%d.", i), strings.TrimSpace(l.Description)
		if text == "" || len([]rune(text)) > 120 {
			f.Add(at+"description", "Write what is credited (at most 120 characters).", "Skriv hva som krediteres (høyst 120 tegn).")
		}
		if l.Amount <= 0 || l.Amount > maxUnitMinor*10 {
			f.Add(at+"amountMinor", "Give an amount above zero.", "Oppgi et beløp over null.")
		} else {
			total += l.Amount
		}
		lines = append(lines, invoiceLineIn{nil, text, 1, -l.Amount})
	}
	if total > v.Balance && len(in.Lines) > 0 {
		f.Add(fmt.Sprintf("lines.%d.amountMinor", len(in.Lines)-1), fmt.Sprintf("Only %s %s is open on this invoice.", minor(v.Balance), v.Currency), fmt.Sprintf("Bare %s %s står åpent på fakturaen.", minor(v.Balance), v.Currency))
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	number, day, err := c.nextInvoiceNumber()
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO invoices(number,student_id,guardian_id,term_id,kind,credits_invoice_id,status,issued_on,due_on,currency,total_minor,note) VALUES(?,?,?,?,'credit',?,'paid',?,?,?,?,?)`,
		number, v.StudentID, v.GuardianID, v.TermID, v.ID, day, day, v.Currency, -total, reason)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err = c.writeLines(id, lines); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE invoices SET credited_minor=credited_minor+? WHERE id=?`, total, v.ID); err != nil {
		return nil, err
	}
	if err = c.settle(v.ID); err != nil {
		return nil, err
	}
	what := fmt.Sprintf("Credit note %s of %s %s on %s: %s", number, minor(total), v.Currency, v.Number, reason)
	if err = c.Audit("invoice.credit", "invoice", v.ID, what, nil); err != nil {
		return nil, err
	}
	if err = c.Audit("invoice.create", "invoice", id, what, nil); err != nil {
		return nil, err
	}
	return c.invoiceView(v.ID)
}

// letterhead is what a document needs beside the invoice: the school, its account and the payer's address.
func (c *Ctx) letterhead(guardian int64) (map[string]any, error) {
	var school, name, address, postal, city string
	err := c.DB.QueryRow(`SELECT (SELECT name FROM school_settings WHERE id=1),first_name||' '||last_name,address,postal_code,city FROM guardians WHERE id=?`, guardian).Scan(&school, &name, &address, &postal, &city)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	return map[string]any{"school": school, "account": schoolAccount, "payer": name, "address": address,
		"postal": strings.TrimSpace(postal + " " + city), "today": schoolDate(c.Now())}, err
}

func (c *Ctx) invoiceDocument(id int64) (any, error) {
	v, err := c.loadInvoice(id)
	if err != nil {
		return nil, err
	}
	head, err := c.letterhead(v.GuardianID)
	if err != nil {
		return nil, err
	}
	view, err := c.invoiceView(id)
	return map[string]any{"head": head, "invoice": view}, err
}

func (s *Server) invoicePrint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	return c.invoiceDocument(id)
}

// The portal: a guardian sees what is billed to the guardian, never a draft, and never what the other
// guardian of the child pays.

func (s *Server) portalInvoices(c *Ctx) (any, error) {
	id, err := c.portalChild()
	if err != nil {
		return nil, err
	}
	list, _, err := c.invoicesOf("i.student_id", id)
	if err != nil {
		return nil, err
	}
	mine, open := []invoice{}, map[string]int64{}
	for _, v := range list {
		if v.GuardianID == c.User.GuardianID && v.Status != "draft" && v.Status != "void" {
			mine = append(mine, v)
			open[v.Currency] += v.Balance
		}
	}
	return map[string]any{"items": mine, "balances": balancesOf(open), "payers": []any{}}, nil
}

func (s *Server) portalInvoice(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	v, err := c.loadInvoice(id)
	if err != nil {
		return nil, err
	}
	if v.GuardianID != c.User.GuardianID || v.Status == "draft" || v.Status == "void" || !c.guardianOf(v.StudentID) {
		return nil, c.NotFound()
	}
	head, err := c.letterhead(v.GuardianID)
	if err != nil {
		return nil, err
	}
	view, err := c.invoiceParts(v)
	if err != nil {
		return nil, err
	}
	// who at the school did what is not the guardian's to read
	view.Trail = []any{}
	for i := range view.Payments {
		view.Payments[i].RecordedBy, view.Payments[i].ReverseReason = "", ""
	}
	return map[string]any{"head": head, "invoice": view}, nil
}
