package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// CSV import (plan section 5.6): upload, look at the rows, correct them, commit once. The rows are
// checked with checkOrder, the function behind the order form, at upload, at every correction and
// once more at commit.

const (
	maxImportBytes = 2 << 20
	maxImportRows  = 2000
)

type importBatch struct {
	ID           int64   `json:"id"`
	Filename     string  `json:"filename"`
	CustomerID   int64   `json:"customerId"`
	CustomerName string  `json:"customerName"`
	Status       string  `json:"status"`
	Rows         int     `json:"rows"`
	Problems     int     `json:"problems"`
	NewAddresses int     `json:"newAddresses"`
	Orders       int     `json:"orders"`
	CreatedBy    string  `json:"createdBy"`
	CreatedAt    string  `json:"createdAt"`
	CommittedAt  *string `json:"committedAt"`
	Version      int     `json:"version"`
}

type importRow struct {
	Line int `json:"line"`
	importCells
	NewAddress bool              `json:"newAddress"`
	Problems   map[string]string `json:"problems"`
	OrderID    *int64            `json:"orderId"`
}

// storedCells is import_rows.json: the texts, and whether the row creates an address.
type storedCells struct {
	importCells
	NewAddress bool `json:"newAddress"`
}

const importSelect = `SELECT i.id,i.filename,i.customer_id,c.name,i.status,i.rows,i.problems,i.new_addresses,
	(SELECT COUNT(*) FROM import_rows r WHERE r.import_id=i.id AND r.order_id IS NOT NULL),COALESCE(u.name,''),i.created_at,i.committed_at,i.version
	FROM imports i JOIN customers c ON c.id=i.customer_id LEFT JOIN users u ON u.id=i.created_by `

func scanImport(row interface{ Scan(...any) error }) (importBatch, error) {
	var b importBatch
	err := row.Scan(&b.ID, &b.Filename, &b.CustomerID, &b.CustomerName, &b.Status, &b.Rows, &b.Problems, &b.NewAddresses, &b.Orders, &b.CreatedBy, &b.CreatedAt, &b.CommittedAt, &b.Version)
	if err == sql.ErrNoRows {
		return b, notFound()
	}
	return b, err
}

// importList is GET /api/imports: the newest 100 batches, with who made them.
func (s *Server) importList(c *Ctx) (any, error) {
	rows, err := c.db.Query(importSelect + "ORDER BY i.id DESC LIMIT 100")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []importBatch{}
	for rows.Next() {
		b, err := scanImport(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, b)
	}
	return map[string]any{"items": items}, rows.Err()
}

// importGet is GET /api/imports/{id}: the batch with every row.
func (s *Server) importGet(c *Ctx) (any, error) {
	b, err := c.loadImport()
	if err != nil {
		return nil, err
	}
	return c.importDetail(b.ID)
}

func (c *Ctx) loadImport() (importBatch, error) {
	id, err := c.pathID("id")
	if err != nil {
		return importBatch{}, err
	}
	return scanImport(c.db.QueryRow(importSelect+"WHERE i.id=?", id))
}

func (c *Ctx) importDetail(id int64) (any, error) {
	b, err := scanImport(c.db.QueryRow(importSelect+"WHERE i.id=?", id))
	if err != nil {
		return nil, err
	}
	rows, err := c.importRowsOf(id)
	return map[string]any{"batch": b, "items": rows}, err
}

func (c *Ctx) importRowsOf(id int64) ([]importRow, error) {
	rows, err := c.db.Query("SELECT line,json,problems,order_id FROM import_rows WHERE import_id=? ORDER BY line,id", id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []importRow{}
	for rows.Next() {
		var r importRow
		var cells, found string
		if err := rows.Scan(&r.Line, &cells, &found, &r.OrderID); err != nil {
			return nil, err
		}
		var stored storedCells
		both := map[string][2]string{}
		if err := json.Unmarshal([]byte(cells), &stored); err != nil {
			return nil, err
		}
		if err := json.Unmarshal([]byte(found), &both); err != nil {
			return nil, err
		}
		r.importCells, r.NewAddress, r.Problems = stored.importCells, stored.NewAddress, map[string]string{}
		for field, text := range both {
			r.Problems[field] = c.Say(text[0], text[1])
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// importCreate is POST /api/imports?customer=<id> with the file as the part "file".
func (s *Server) importCreate(c *Ctx) (any, error) {
	customer, err := c.shipper()
	if err != nil {
		return nil, err
	}
	parts := c.Parts()
	if len(parts) != 1 || parts[0].Filename == "" {
		return nil, fieldProblem("file", "Send one CSV file.", "Send én CSV-fil.")
	}
	name := parts[0].Filename
	if !strings.HasSuffix(strings.ToLower(name), ".csv") {
		return nil, fieldProblem("file", "The file name must end in .csv.", "Filnavnet må slutte på .csv.")
	}
	lines, err := splitImport(parts[0].Body)
	if err != nil {
		return nil, err
	}
	now := stamp(c.now())
	r, err := c.db.Exec("INSERT INTO imports(filename,customer_id,status,created_by,created_at,updated_at) VALUES(?,?,'parsed',?,?,?)", name, customer, c.u.ID, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := r.LastInsertId()
	for _, l := range lines {
		cells, _ := json.Marshal(storedCells{importCells: l.cells})
		if _, err := c.db.Exec("INSERT INTO import_rows(import_id,line,json) VALUES(?,?,?)", id, l.line, string(cells)); err != nil {
			return nil, err
		}
	}
	if _, err := c.checkImport(id, customer); err != nil {
		return nil, err
	}
	c.audit("import.create", "import", id, fmt.Sprintf("Uploaded %s with %d rows", name, len(lines)), nil)
	c.Status = http.StatusCreated
	return c.importDetail(id)
}

// shipper is the customer of the request, active, with a first address in a depot the person
// dispatches for: new addresses are placed in that depot.
func (c *Ctx) shipper() (int64, error) {
	var id, depot int64
	err := c.db.QueryRow(`SELECT c.id,(SELECT a.depot_id FROM addresses a WHERE a.customer_id=c.id ORDER BY (a.kind='site') DESC, a.id LIMIT 1)
		FROM customers c WHERE c.active=1 AND c.id=?`, c.R.URL.Query().Get("customer")).Scan(&id, &depot)
	if err == sql.ErrNoRows {
		return 0, fieldProblem("customerId", "Choose a customer.", "Velg en kunde.")
	}
	if err != nil {
		return 0, err
	}
	return id, c.requireDepot(depot)
}

// checkedRow is a row that passed or failed the check, ready to be stored or committed.
type checkedRow struct {
	id    int64
	in    orderIn
	res   resolvedOrder
	found problems
}

func addressKey(street, postal string) string {
	return strings.ToLower(strings.Join(strings.Fields(street), " ")) + "|" + strings.TrimSpace(postal)
}

// addressesOf are the shipper's own active addresses by street and postal code.
func (c *Ctx) addressesOf(customer int64) (map[string]int64, error) {
	rows, err := c.db.Query("SELECT id,street,postal_code FROM addresses WHERE customer_id=? AND active=1 ORDER BY id DESC", customer)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]int64{}
	for rows.Next() {
		var id int64
		var street, postal string
		if err := rows.Scan(&id, &street, &postal); err != nil {
			return nil, err
		}
		out[addressKey(street, postal)] = id
	}
	return out, rows.Err()
}

// importField is the import's column for a field of the order form.
var importField = map[string]string{"addressId": "street", "customerId": "street", "depotId": "postalCode", "weightG": "weight", "volumeL": "volume",
	"windowFromMin": "windowFrom", "windowToMin": "windowTo", "priceMinor": "price"}

// checkCells checks one row with the order form's rules.
func (c *Ctx) checkCells(cells importCells, customer int64, lang string, known map[string]int64) (checkedRow, error) {
	in, found := parseCells(cells, customer, lang)
	if id, ok := known[addressKey(cells.Street, cells.PostalCode)]; ok {
		in.AddressID = &id
	} else {
		in.NewAddress = &newAddressIn{Street: cells.Street, PostalCode: cells.PostalCode, Label: cells.RecipientName}
	}
	seen := map[string]bool{}
	for _, f := range found {
		seen[f.Field] = true
	}
	res, more, err := c.checkOrder(in, nil, 0)
	if e, ok := err.(*apiErr); ok && e.Status == http.StatusForbidden {
		more, err = problems{{"postalCode", e.Message, e.MessageNB}}, nil
	}
	for _, f := range more {
		if to, ok := importField[f.Field]; ok {
			f.Field = to
		}
		// a value that could not be read has said so already; its zero is not a second problem
		if !seen[f.Field] && !(f.Field == "windowTo" && seen["windowFrom"]) && !(f.Field == "windowFrom" && seen["windowTo"]) {
			seen[f.Field] = true
			found = append(found, f)
		}
	}
	return checkedRow{in: in, res: res, found: found}, err
}

// checkImport checks every row again, stores what it found and the counts of the batch, and
// returns the rows.
func (c *Ctx) checkImport(id, customer int64) ([]checkedRow, error) {
	known, err := c.addressesOf(customer)
	if err != nil {
		return nil, err
	}
	var lang string
	if err := c.db.QueryRow("SELECT COALESCE((SELECT language FROM orders WHERE customer_id=? ORDER BY id DESC LIMIT 1),'nb')", customer).Scan(&lang); err != nil {
		return nil, err
	}
	rows, err := c.db.Query("SELECT id,json FROM import_rows WHERE import_id=? ORDER BY line,id", id)
	if err != nil {
		return nil, err
	}
	type raw struct {
		id    int64
		cells storedCells
	}
	var all []raw
	for rows.Next() {
		var r raw
		var text string
		if err := rows.Scan(&r.id, &text); err != nil {
			rows.Close()
			return nil, err
		}
		if err := json.Unmarshal([]byte(text), &r.cells); err != nil {
			rows.Close()
			return nil, err
		}
		all = append(all, r)
	}
	if err := rows.Close(); err != nil {
		return nil, err
	}
	out := make([]checkedRow, 0, len(all))
	bad, fresh := 0, map[string]bool{}
	for _, r := range all {
		checked, err := c.checkCells(r.cells.importCells, customer, lang, known)
		if err != nil {
			return nil, err
		}
		checked.id = r.id
		both := map[string][2]string{}
		for _, f := range checked.found {
			both[f.Field] = [2]string{f.En, f.NB}
		}
		r.cells.NewAddress = checked.res.newAddress && len(checked.found) == 0
		if r.cells.NewAddress {
			fresh[addressKey(r.cells.Street, r.cells.PostalCode)] = true
		}
		if len(both) > 0 {
			bad++
		}
		cells, _ := json.Marshal(r.cells)
		found, _ := json.Marshal(both)
		if _, err := c.db.Exec("UPDATE import_rows SET json=?,problems=? WHERE id=?", string(cells), string(found), r.id); err != nil {
			return nil, err
		}
		out = append(out, checked)
	}
	_, err = c.db.Exec("UPDATE imports SET rows=?,problems=?,new_addresses=?,version=version+1,updated_at=? WHERE id=?", len(all), bad, len(fresh), stamp(c.now()), id)
	return out, err
}

// openImport is the batch of a write: still parsed, of the version sent, in the person's depot.
func (c *Ctx) openImport(version int) (importBatch, error) {
	b, err := c.loadImport()
	if err != nil {
		return b, err
	}
	switch b.Status {
	case "committed":
		return b, apiError(http.StatusConflict, "alreadyCommitted", fmt.Sprintf("%s is already imported (%s).", b.Filename, amount(b.Orders, "order", "orders")),
			fmt.Sprintf("%s er allerede importert (%s).", b.Filename, amount(b.Orders, "ordre", "ordrer")))
	case "discarded":
		return b, apiError(http.StatusConflict, "wrongState", b.Filename+" was discarded.", b.Filename+" ble forkastet.")
	}
	if version < 1 {
		return b, fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if version != b.Version {
		detail, _ := c.importDetail(b.ID)
		return b, conflictWith("Someone else changed this import. Load the latest and try again.", "Noen andre har endret denne importen. Last inn siste versjon og prøv igjen.", detail)
	}
	var depot int64
	if err := c.db.QueryRow("SELECT depot_id FROM addresses WHERE customer_id=? ORDER BY (kind='site') DESC, id LIMIT 1", b.CustomerID).Scan(&depot); err != nil {
		return b, err
	}
	return b, c.requireDepot(depot)
}

// importRows is PUT /api/imports/{id}/rows: corrected rows by line number; the whole batch is
// checked again, also with no rows (after a day has passed a due date may be too old).
func (s *Server) importRows(c *Ctx) (any, error) {
	var in struct {
		Version int `json:"version"`
		Rows    []struct {
			Line int `json:"line"`
			importCells
		} `json:"rows"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	b, err := c.openImport(in.Version)
	if err != nil {
		return nil, err
	}
	for _, row := range in.Rows {
		cells, _ := json.Marshal(storedCells{importCells: row.importCells})
		r, err := c.db.Exec("UPDATE import_rows SET json=? WHERE import_id=? AND line=?", string(cells), b.ID, row.Line)
		if err != nil {
			return nil, err
		}
		if n, _ := r.RowsAffected(); n != 1 {
			return nil, fieldProblem("rows", fmt.Sprintf("The import has no line %d.", row.Line), fmt.Sprintf("Importen har ingen linje %d.", row.Line))
		}
	}
	if _, err := c.checkImport(b.ID, b.CustomerID); err != nil {
		return nil, err
	}
	c.audit("import.update", "import", b.ID, fmt.Sprintf("Corrected %d rows of %s", len(in.Rows), b.Filename), nil)
	return c.importDetail(b.ID)
}

type versionIn struct {
	Version int `json:"version"`
}

// importCommit is POST /api/imports/{id}/commit: every valid row becomes an order, all or none.
func (s *Server) importCommit(c *Ctx) (any, error) {
	var in versionIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	b, err := c.openImport(in.Version)
	if err != nil {
		return nil, err
	}
	if b.Rows == b.Problems {
		return nil, apiError(http.StatusUnprocessableEntity, "nothingToCommit", "No row is ready to be imported.", "Ingen rad er klar til import.")
	}
	rows, err := c.checkImport(b.ID, b.CustomerID)
	if err != nil {
		return nil, err
	}
	bad := 0
	for _, r := range rows {
		if len(r.found) > 0 {
			bad++
		}
	}
	if bad != b.Problems {
		return nil, apiError(http.StatusConflict, "importChanged", "The rows no longer have the result you saw. Check them again before you import.",
			"Radene har ikke lenger resultatet du så. Kontroller dem på nytt før du importerer.")
	}
	number, err := nextOrderNumber(c.db)
	if err != nil {
		return nil, err
	}
	var next int
	if _, err := fmt.Sscanf(number, "NF-%d", &next); err != nil {
		return nil, err
	}
	placed := map[string]int64{}
	count := 0
	for _, r := range rows {
		if len(r.found) > 0 {
			continue
		}
		if r.res.newAddress {
			key := addressKey(r.in.NewAddress.Street, r.in.NewAddress.PostalCode)
			if id, ok := placed[key]; ok {
				r.res.addressID, r.res.postalCode = id, r.in.NewAddress.PostalCode
			} else {
				if err := c.storeNewAddress(r.in, &r.res); err != nil {
					return nil, err
				}
				placed[key] = r.res.addressID
			}
		}
		id, err := c.insertOrder(fmt.Sprintf("NF-%d", next+count), r.in, r.res, b.ID)
		if err != nil {
			return nil, err
		}
		if _, err := c.db.Exec("UPDATE import_rows SET order_id=? WHERE id=?", id, r.id); err != nil {
			return nil, err
		}
		count++
	}
	now := c.now()
	if _, err := c.db.Exec("UPDATE imports SET status='committed',committed_at=?,updated_at=? WHERE id=?", stamp(now), stamp(now), b.ID); err != nil {
		return nil, err
	}
	if err := notifyImportCommitted(c.db, b.ID, now); err != nil {
		return nil, err
	}
	c.audit("import.commit", "import", b.ID, fmt.Sprintf("Imported %d orders from %s", count, b.Filename), nil)
	return c.importDetail(b.ID)
}

// importDiscard is POST /api/imports/{id}/discard: the batch stays in the history, without orders.
func (s *Server) importDiscard(c *Ctx) (any, error) {
	var in versionIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	b, err := c.openImport(in.Version)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("UPDATE imports SET status='discarded',version=version+1,updated_at=? WHERE id=?", stamp(c.now()), b.ID); err != nil {
		return nil, err
	}
	c.audit("import.discard", "import", b.ID, "Discarded "+b.Filename, nil)
	return c.importDetail(b.ID)
}

// importHeader is the header row in the request's language, and the separator that goes with it: a
// Norwegian spreadsheet opens a file with semicolons, an English one a file with commas.
func (c *Ctx) importHeader() (header []string, separator rune) {
	for _, col := range importColumns {
		header = append(header, c.Say(col.en, col.nb))
	}
	if c.Say(langEN, langNB) == langNB {
		return header, ';'
	}
	return header, ','
}

func (c *Ctx) importFile(name string, records [][]string, separator rune) klar.File {
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	w.Comma = separator
	for _, record := range records {
		guarded := make([]string, len(record))
		for i, cell := range record {
			guarded[i] = guardCell(cell)
		}
		_ = w.Write(guarded)
	}
	w.Flush()
	return klar.File{Name: name, Type: "text/csv; charset=utf-8", Body: buf.Bytes()}
}

// importTemplate is GET /api/imports/template.csv: the header and one example row.
func (s *Server) importTemplate(c *Ctx) (any, error) {
	header, separator := c.importHeader()
	day := addDays(s.today(), 1)
	example := []string{"Kari Nordmann", "+47 400 00 000", "Storgata 1", "0155", day, "08:00", "12:00", "12.5", "40", "2", "no", "149.00", "A-1001", "Ring the bell"}
	if separator == ';' {
		example = []string{"Kari Nordmann", "+47 400 00 000", "Storgata 1", "0155", day[8:] + "." + day[5:7] + "." + day[:4], "08.00", "12.00", "12,5", "40", "2", "nei", "149,00", "A-1001", "Ring på"}
	}
	return c.importFile("fleet-import-"+c.Say("template", "mal")+".csv", [][]string{header, example}, separator), nil
}

// importProblems is GET /api/imports/{id}/problems.csv: the rows that were not accepted, as the
// file had them, with the reasons in a last column. The corrected file can be uploaded again.
func (s *Server) importProblems(c *Ctx) (any, error) {
	b, err := c.loadImport()
	if err != nil {
		return nil, err
	}
	rows, err := c.importRowsOf(b.ID)
	if err != nil {
		return nil, err
	}
	header, separator := c.importHeader()
	records := [][]string{append(header, c.Say("Problems", "Problemer"))}
	for _, r := range rows {
		if len(r.Problems) == 0 {
			continue
		}
		var record, reasons []string
		for i, col := range importColumns {
			record = append(record, *col.cell(&r.importCells))
			if text, ok := r.Problems[col.key]; ok {
				reasons = append(reasons, header[i]+": "+text)
			}
		}
		records = append(records, append(record, strings.Join(reasons, " ")))
	}
	return c.importFile(fmt.Sprintf("fleet-import-%d-problems.csv", b.ID), records, separator), nil
}
