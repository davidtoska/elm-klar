package main

// Fees (S30): what changes an invoice. Lines and payer change only in a draft; the currency never.

import (
	"errors"
	"fmt"
	"strings"
	"time"

	"database/sql"
)

const (
	invoiceDays  = 30         // from issue to due date
	maxLines     = 50         // lines of one invoice
	maxUnitMinor = 10_000_000 // 100 000.00 on one line
)

type invoiceLineIn struct {
	FeeItemID   *int64 `json:"feeItemId"`
	Description string `json:"description"`
	Quantity    int64  `json:"quantity"`
	UnitMinor   int64  `json:"unitMinor"`
}

type invoiceIn struct {
	Version    int64           `json:"version"`
	StudentID  int64           `json:"studentId"`
	GuardianID int64           `json:"guardianId"`
	TermID     *int64          `json:"termId"`
	Kind       string          `json:"kind"`
	Currency   string          `json:"currency"`
	Note       string          `json:"note"`
	Lines      []invoiceLineIn `json:"lines"`
}

// invoiceFields checks the draft and answers its total.
func (c *Ctx) invoiceFields(in *invoiceIn, id int64) (total int64, err error) {
	v := c.Fields()
	in.Note = strings.TrimSpace(in.Note)
	var n int
	if err = c.DB.QueryRow(`SELECT count(*) FROM students WHERE id=?`, in.StudentID).Scan(&n); err != nil {
		return 0, err
	}
	if n == 0 {
		v.Add("studentId", "Choose a student.", "Velg en elev.")
	} else {
		if err = c.DB.QueryRow(`SELECT count(*) FROM student_guardians WHERE student_id=? AND guardian_id=?`, in.StudentID, in.GuardianID).Scan(&n); err != nil {
			return 0, err
		}
		if n == 0 {
			v.Add("guardianId", "Choose one of the student's guardians.", "Velg en av elevens foresatte.")
		}
	}
	if !contains([]string{"tuition", "deposit", "other"}, in.Kind) {
		v.Add("kind", "Choose tuition, deposit or other.", "Velg skolepenger, depositum eller annet.")
	}
	if !contains(feeCurrencies, in.Currency) {
		v.Add("currency", "Choose NOK or EUR.", "Velg NOK eller EUR.")
	}
	if in.TermID != nil {
		if err = c.DB.QueryRow(`SELECT count(*) FROM terms WHERE id=?`, *in.TermID).Scan(&n); err != nil {
			return 0, err
		}
		if n == 0 {
			v.Add("termId", "This term does not exist.", "Terminen finnes ikke.")
		}
	} else if in.Kind == "tuition" {
		v.Add("termId", "Tuition is for a term. Choose one.", "Skolepenger gjelder en termin. Velg en.")
	}
	if len([]rune(in.Note)) > 500 {
		v.Add("note", "At most 500 characters.", "Høyst 500 tegn.")
	}
	if len(in.Lines) == 0 {
		v.Add("lines", "Add at least one line.", "Legg til minst én linje.")
	}
	if len(in.Lines) > maxLines {
		v.Add("lines", "At most 50 lines.", "Høyst 50 linjer.")
	}
	for i := range in.Lines {
		line, at := &in.Lines[i], fmt.Sprintf("lines.%d.", i)
		line.Description = strings.TrimSpace(line.Description)
		if line.Description == "" || len([]rune(line.Description)) > 120 {
			v.Add(at+"description", "Write what is invoiced (at most 120 characters).", "Skriv hva som faktureres (høyst 120 tegn).")
		}
		if line.Quantity < 1 || line.Quantity > 1000 {
			v.Add(at+"quantity", "From 1 to 1000.", "Fra 1 til 1000.")
		}
		if line.UnitMinor > maxUnitMinor || line.UnitMinor < -maxUnitMinor {
			v.Add(at+"unitMinor", "At most 100 000.", "Høyst 100 000.")
		}
		if line.FeeItemID != nil {
			var currency string
			err = c.DB.QueryRow(`SELECT currency FROM fee_items WHERE id=?`, *line.FeeItemID).Scan(&currency)
			if err != nil && !errors.Is(err, sql.ErrNoRows) {
				return 0, err
			}
			if currency != in.Currency {
				v.Add(at+"feeItemId", "The fee item is in another currency.", "Prisen er i en annen valuta.")
			}
		}
		total += line.Quantity * line.UnitMinor
	}
	if total < 0 {
		v.Add("lines", "The total cannot be below zero.", "Summen kan ikke være under null.")
	}
	if err = v.Err(); err != nil {
		return 0, err
	}
	if in.Kind == "tuition" {
		var other sql.NullInt64
		if err = c.DB.QueryRow(`SELECT max(id) FROM invoices WHERE student_id=? AND term_id=? AND kind='tuition' AND status<>'void' AND id<>?`, in.StudentID, *in.TermID, id).Scan(&other); err != nil {
			return 0, err
		}
		if other.Valid {
			return 0, c.Invalid("termId", "The student already has a tuition invoice for this term.", "Eleven har allerede en faktura for skolepenger i terminen.")
		}
	}
	return total, nil
}

func (c *Ctx) writeLines(id int64, lines []invoiceLineIn) error {
	if _, err := c.DB.Exec(`DELETE FROM invoice_lines WHERE invoice_id=?`, id); err != nil {
		return err
	}
	for i, l := range lines {
		if _, err := c.DB.Exec(`INSERT INTO invoice_lines(invoice_id,position,fee_item_id,description,quantity,unit_minor,amount_minor) VALUES(?,?,?,?,?,?,?)`,
			id, i+1, l.FeeItemID, l.Description, l.Quantity, l.UnitMinor, l.Quantity*l.UnitMinor); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) invoiceCreate(c *Ctx) (any, error) {
	var in invoiceIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	total, err := c.invoiceFields(&in, 0)
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO invoices(student_id,guardian_id,term_id,kind,currency,total_minor,note) VALUES(?,?,?,?,?,?,?)`,
		in.StudentID, in.GuardianID, in.TermID, in.Kind, in.Currency, total, in.Note)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err = c.writeLines(id, in.Lines); err != nil {
		return nil, err
	}
	if err = c.Audit("invoice.create", "invoice", id, fmt.Sprintf("Draft invoice of %s %s", minor(total), in.Currency), nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.invoiceView(id)
}

// invoiceAt loads the invoice of the path and refuses an old version.
func (c *Ctx) invoiceAt(version int64) (invoice, error) {
	id, err := c.PathID("id")
	if err != nil {
		return invoice{}, err
	}
	v, err := c.loadInvoice(id)
	if err != nil {
		return v, err
	}
	if version != v.Version {
		return v, conflictOf(c, "invoice", v)
	}
	return v, nil
}

func (c *Ctx) notDraft() error {
	return c.Fail(409, "notDraft", "Only a draft can be changed or issued. This invoice is already issued or void.", "Bare en kladd kan endres eller utstedes. Fakturaen er allerede utstedt eller annullert.")
}

func (s *Server) invoiceUpdate(c *Ctx) (any, error) {
	var in invoiceIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := c.invoiceAt(in.Version)
	if err != nil {
		return nil, err
	}
	if before.Status != "draft" {
		return nil, c.notDraft()
	}
	if in.Currency != before.Currency {
		return nil, c.Invalid("currency", "The currency of an invoice cannot be changed. Make a new one.", "Valutaen på en faktura kan ikke endres. Lag en ny.")
	}
	total, err := c.invoiceFields(&in, before.ID)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE invoices SET student_id=?,guardian_id=?,term_id=?,kind=?,total_minor=?,note=?,version=version+1 WHERE id=?`,
		in.StudentID, in.GuardianID, in.TermID, in.Kind, total, in.Note, before.ID); err != nil {
		return nil, err
	}
	if err = c.writeLines(before.ID, in.Lines); err != nil {
		return nil, err
	}
	if err = c.Audit("invoice.update", "invoice", before.ID, fmt.Sprintf("Draft invoice changed: %s %s", minor(total), in.Currency), nil); err != nil {
		return nil, err
	}
	return c.invoiceView(before.ID)
}

// nextInvoiceNumber counts per year; credit notes share the series. It also answers the day.
func (c *Ctx) nextInvoiceNumber() (number, day string, err error) {
	day = schoolDate(c.Now())
	n, err := nextNumber(c.DB, "invoice-"+day[:4], 1)
	return fmt.Sprintf("INV-%s-%05d", day[:4], n), day, err
}

// issue gives a draft its number, its KID and its due date. Nothing to pay is paid at once.
func (c *Ctx) issue(v invoice) (string, error) {
	number, day, err := c.nextInvoiceNumber()
	if err != nil {
		return "", err
	}
	t, err := time.Parse("2006-01-02", day)
	if err != nil {
		return "", err
	}
	if _, err = c.DB.Exec(`UPDATE invoices SET number=?,kid=?,issued_on=?,due_on=?,status=?,version=version+1 WHERE id=?`,
		number, kidOf(number), day, t.AddDate(0, 0, invoiceDays).Format("2006-01-02"), invoiceStatus(v.Total, 0, 0), v.ID); err != nil {
		return "", err
	}
	return number, c.Audit("invoice.issue", "invoice", v.ID, fmt.Sprintf("%s issued to %s: %s %s", number, v.Guardian, minor(v.Total), v.Currency), nil)
}

func (s *Server) invoiceIssue(c *Ctx) (any, error) {
	var in struct {
		Version int64 `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v, err := c.invoiceAt(in.Version)
	if err != nil {
		return nil, err
	}
	if v.Status != "draft" {
		return nil, c.notDraft()
	}
	if _, err = c.issue(v); err != nil {
		return nil, err
	}
	return c.invoiceView(v.ID)
}

// invoicesIssue issues the drafts among the ids; what is not a draft any more is counted, not refused.
func (s *Server) invoicesIssue(c *Ctx) (any, error) {
	var in struct {
		IDs []int64 `json:"ids"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if len(in.IDs) == 0 || len(in.IDs) > 500 {
		return nil, c.Invalid("ids", "Choose from 1 to 500 invoices.", "Velg fra 1 til 500 fakturaer.")
	}
	seen, issued, skipped := map[int64]bool{}, 0, 0
	for _, id := range in.IDs {
		if seen[id] {
			continue
		}
		seen[id] = true
		v, err := c.loadInvoice(id)
		if err != nil {
			return nil, err
		}
		if v.Status != "draft" {
			skipped++
			continue
		}
		if _, err = c.issue(v); err != nil {
			return nil, err
		}
		issued++
	}
	return map[string]any{"issued": issued, "skipped": skipped}, nil
}

func (c *Ctx) reasonOf(reason string) (string, error) {
	reason = strings.TrimSpace(reason)
	if reason == "" || len([]rune(reason)) > 300 {
		return "", c.Invalid("reason", "Write a reason (at most 300 characters).", "Skriv en begrunnelse (høyst 300 tegn).")
	}
	return reason, nil
}

func (s *Server) invoiceVoid(c *Ctx) (any, error) {
	var in struct {
		Version int64  `json:"version"`
		Reason  string `json:"reason"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v, err := c.invoiceAt(in.Version)
	if err != nil {
		return nil, err
	}
	if v.Paid != 0 || v.Credited != 0 {
		return nil, c.Fail(409, "hasPayments", "An invoice with a payment or a credit note cannot be voided. Reverse the payments first.", "En faktura med betaling eller kreditnota kan ikke annulleres. Tilbakefør betalingene først.")
	}
	if v.Status != "draft" && v.Status != "issued" {
		return nil, c.Fail(409, "invalidTransition", "Only a draft or an issued invoice can be voided.", "Bare en kladd eller en utstedt faktura kan annulleres.")
	}
	reason, err := c.reasonOf(in.Reason)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE invoices SET status='void',void_reason=?,version=version+1 WHERE id=?`, reason, v.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("invoice.void", "invoice", v.ID, strings.TrimSpace(v.Number+" voided: "+reason), nil); err != nil {
		return nil, err
	}
	return c.invoiceView(v.ID)
}

// settle writes what is paid and the status that follows from it.
func (c *Ctx) settle(id int64) error {
	if _, err := c.DB.Exec(`UPDATE invoices SET paid_minor=(SELECT COALESCE(sum(amount_minor),0) FROM payments WHERE invoice_id=invoices.id AND reversed_at IS NULL),version=version+1 WHERE id=?`, id); err != nil {
		return err
	}
	v, err := c.loadInvoice(id)
	if err != nil {
		return err
	}
	_, err = c.DB.Exec(`UPDATE invoices SET status=? WHERE id=?`, invoiceStatus(v.Total, v.Credited, v.Paid), id)
	return err
}

func (s *Server) paymentCreate(c *Ctx) (any, error) {
	var in struct {
		Version    int64  `json:"version"`
		ReceivedOn string `json:"receivedOn"`
		Amount     int64  `json:"amountMinor"`
		Method     string `json:"method"`
		Reference  string `json:"reference"`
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
	f := c.Fields()
	in.Reference = strings.TrimSpace(in.Reference)
	if _, err := time.Parse("2006-01-02", in.ReceivedOn); err != nil {
		f.Add("receivedOn", "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
	} else if in.ReceivedOn > schoolDate(c.Now()) {
		f.Add("receivedOn", "The day cannot be in the future.", "Dagen kan ikke være i fremtiden.")
	}
	if in.Amount <= 0 {
		f.Add("amountMinor", "Give an amount above zero.", "Oppgi et beløp over null.")
	} else if in.Amount > v.Balance {
		f.Add("amountMinor", fmt.Sprintf("Only %s %s is open on this invoice.", minor(v.Balance), v.Currency), fmt.Sprintf("Bare %s %s står åpent på fakturaen.", minor(v.Balance), v.Currency))
	}
	if !contains([]string{"bank", "card", "cash"}, in.Method) {
		f.Add("method", "Choose bank, card or cash.", "Velg bank, kort eller kontant.")
	}
	if len([]rune(in.Reference)) > 60 {
		f.Add("reference", "At most 60 characters.", "Høyst 60 tegn.")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT INTO payments(invoice_id,received_on,amount_minor,currency,method,reference,recorded_by) VALUES(?,?,?,?,?,?,?)`,
		v.ID, in.ReceivedOn, in.Amount, v.Currency, in.Method, in.Reference, c.User.ID); err != nil {
		return nil, err
	}
	if err = c.settle(v.ID); err != nil {
		return nil, err
	}
	what := fmt.Sprintf("Payment of %s %s on %s", minor(in.Amount), v.Currency, v.Number)
	if err = c.Audit("payment.create", "invoice", v.ID, what, nil); err != nil {
		return nil, err
	}
	if c.User.Role != roleBursar { // the bursar knows what the bursar recorded
		if err = notifyRole(c.DB, c.Now(), roleBursar, "paymentReceived", "Payment received: "+v.Number, what, fmt.Sprintf("/fees/invoices/%d", v.ID)); err != nil {
			return nil, err
		}
	}
	return c.invoiceView(v.ID)
}

func (s *Server) paymentReverse(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Reason string `json:"reason"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	p, err := scanPayment(c.DB.QueryRow(`SELECT `+paymentColumns+` FROM `+paymentFrom+` WHERE p.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if p.Reversed {
		return nil, c.Fail(409, "alreadyReversed", "This payment is already reversed.", "Betalingen er allerede tilbakeført.")
	}
	reason, err := c.reasonOf(in.Reason)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE payments SET reversed_at=?,reverse_reason=?,version=version+1 WHERE id=?`, formatMoment(c.Now()), reason, id); err != nil {
		return nil, err
	}
	if err = c.settle(p.InvoiceID); err != nil {
		return nil, err
	}
	if err = c.Audit("payment.reverse", "invoice", p.InvoiceID, fmt.Sprintf("Reversed the payment of %s %s on %s: %s", minor(p.Amount), p.Currency, p.Number, reason), nil); err != nil {
		return nil, err
	}
	return c.invoiceView(p.InvoiceID)
}

func (s *Server) feeItemsList(c *Ctx) (any, error) {
	return rowsToList(c.DB, `SELECT id,version,code,name,kind,year_level,amount_minor,currency,per,active=1 FROM fee_items ORDER BY kind,COALESCE(year_level,0),currency DESC,code`,
		[]string{"id", "version", "code", "name", "kind", "yearLevel", "amountMinor", "currency", "per", "active"})
}

// feeItemUpdate changes the price list. Invoices hold their own lines, so none of them moves.
func (s *Server) feeItemUpdate(c *Ctx) (any, error) {
	id, err := c.existing("fee_items")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int64  `json:"version"`
		Name    string `json:"name"`
		Amount  int64  `json:"amountMinor"`
		Active  bool   `json:"active"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	var version, amount int64
	var name, currency string
	var active bool
	if err = c.DB.QueryRow(`SELECT version,name,amount_minor,currency,active=1 FROM fee_items WHERE id=?`, id).Scan(&version, &name, &amount, &currency, &active); err != nil {
		return nil, err
	}
	if in.Version != version {
		return nil, conflictOf(c, "fee item", map[string]any{"id": id, "version": version, "name": name, "amountMinor": amount, "active": active})
	}
	f := c.Fields()
	if in.Name = strings.TrimSpace(in.Name); in.Name == "" || len([]rune(in.Name)) > 120 {
		f.Add("name", "Write a name (at most 120 characters).", "Skriv et navn (høyst 120 tegn).")
	}
	if in.Amount < 0 || in.Amount > maxUnitMinor {
		f.Add("amountMinor", "From 0 to 100 000.", "Fra 0 til 100 000.")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE fee_items SET name=?,amount_minor=?,active=?,version=version+1 WHERE id=?`, in.Name, in.Amount, boolInt(in.Active), id); err != nil {
		return nil, err
	}
	before := map[string]any{"name": name, "amountMinor": amount, "active": active}
	after := map[string]any{"name": in.Name, "amountMinor": in.Amount, "active": in.Active}
	changes := []change{}
	for _, field := range []string{"name", "amountMinor", "active"} {
		if fmt.Sprint(before[field]) != fmt.Sprint(after[field]) {
			changes = append(changes, change{Field: field, From: fmt.Sprint(before[field]), To: fmt.Sprint(after[field])})
		}
	}
	if err = c.Audit("feeItem.update", "fee_item", id, fmt.Sprintf("%s: %s %s", in.Name, minor(in.Amount), currency), changes); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "version": version + 1}, nil
}
