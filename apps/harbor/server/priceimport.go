package main

import (
	"encoding/csv"
	"encoding/json"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
)

// The price import (H42): a CSV file with one row per product becomes a plan of price changes on the
// standard list. `create` reads the file with the columns and the number format the person chose and
// refuses it whole while one row is wrong; `exclude-rows` leaves rows out; `commit` is all or nothing
// against the product revisions the plan was made from.

// maxImportRows is what a file may hold; importProblems is how many wrong rows an answer names.
const maxImportRows, importProblems = 20_000, 1000

var (
	wholeUnits  = regexp.MustCompile(`^\d+$`)
	commaNumber = regexp.MustCompile(`^(\d+|\d{1,3}([. ]\d{3})+)(,\d{1,2})?$`)
	pointNumber = regexp.MustCompile(`^(\d+|\d{1,3}([, ]\d{3})+)(\.\d{1,2})?$`)
	eitherWay   = regexp.MustCompile(`^\d{1,3}[.,]\d{3}$`)
	anySpace    = strings.NewReplacer("\u00a0", " ", "\u202f", " ")
)

// importPrice reads one price. "" is whole minor units, as the first version of the import took them;
// "auto" takes what can be read in one way only, "comma" is 1.234,50 and "point" 1,234.50.
func importPrice(text, format string) (int64, string) {
	text = strings.TrimSpace(anySpace.Replace(text))
	if format == "" {
		n, e := strconv.ParseInt(text, 10, 64)
		if e != nil || !wholeUnits.MatchString(text) {
			return 0, say("Price must be whole minor units. Ambiguous decimal or grouping separators are not accepted.", "Prisen må være et helt tall i øre eller cent. Tvetydige desimal- eller tusenskilletegn godtas ikke.")
		}
		return n, ""
	}
	if format == "auto" && eitherWay.MatchString(text) {
		return 0, sayf("%s can be read in two ways. Choose the number format.", "%s kan leses på to måter. Velg tallformatet.", text)
	}
	decimal := ""
	switch {
	case format != "point" && commaNumber.MatchString(text):
		decimal = ","
	case format != "comma" && pointNumber.MatchString(text):
		decimal = "."
	default:
		return 0, sayf("%s is not a price in the chosen number format.", "%s er ikke en pris i det valgte tallformatet.", strconv.Quote(shortText(text)))
	}
	whole, cents, _ := strings.Cut(text, decimal)
	digits := strings.Map(func(r rune) rune {
		if r < '0' || r > '9' {
			return -1
		}
		return r
	}, whole)
	n, e := strconv.ParseInt(digits+(cents + "00")[:2], 10, 64)
	if e != nil {
		return 0, say("This price is too large.", "Denne prisen er for høy.")
	}
	return n, ""
}

func shortText(s string) string {
	if r := []rune(s); len(r) > 40 {
		return string(r[:40]) + "..."
	}
	return s
}

// importDelimiter is the character that divides the first line in the most columns.
func importDelimiter(text string) rune {
	first, _, _ := strings.Cut(text, "\n")
	best, most := ',', 0
	for _, r := range []rune{',', ';', '\t'} {
		if n := strings.Count(first, string(r)); n > most {
			best, most = r, n
		}
	}
	return best
}

// importColumns finds the three columns in the header. Without a chosen product column the header
// must have sku, price and currency.
func importColumns(header []string, f map[string]string) (sku, price, currency int, e error) {
	find := func(name string) int {
		for i, h := range header {
			if strings.EqualFold(strings.TrimSpace(h), strings.TrimSpace(name)) {
				return i
			}
		}
		return -1
	}
	if f["sku-column"] == "" {
		sku, price, currency = find("sku"), find("price"), find("currency")
		if sku < 0 || price < 0 || currency < 0 {
			return 0, 0, 0, invalid("csv", say("The first row needs the columns sku, price and currency, or choose the columns yourself.", "Den første raden må ha kolonnene sku, price og currency, eller velg kolonnene selv."))
		}
		return sku, price, currency, nil
	}
	problems := map[string]string{}
	missing := say("The file has no such column.", "Filen har ingen slik kolonne.")
	if sku = find(f["sku-column"]); sku < 0 {
		problems["sku-column"] = missing
	}
	if price = find(f["price-column"]); price < 0 || f["price-column"] == "" {
		problems["price-column"] = missing
	} else if price == sku {
		problems["price-column"] = say("Choose another column than the one with the product.", "Velg en annen kolonne enn den med produktet.")
	}
	currency = -1
	if f["currency-column"] != "" {
		if currency = find(f["currency-column"]); currency < 0 {
			problems["currency-column"] = missing
		}
	}
	if len(problems) > 0 {
		return 0, 0, 0, &Problem{Status: 422, Code: "validation", Message: say("Choose columns the file has.", "Velg kolonner som finnes i filen."), Fields: problems}
	}
	return sku, price, currency, nil
}

func (o Operation) prepareImport() (Record, error) {
	f := o.command.Fields
	format := f["number-format"]
	if !contains([]string{"", "auto", "comma", "point"}, format) {
		return Record{}, invalid("number-format", say("Choose how the prices are written.", "Velg hvordan prisene er skrevet."))
	}
	text := strings.TrimPrefix(f["csv"], "\ufeff")
	reader := csv.NewReader(strings.NewReader(text))
	reader.FieldsPerRecord, reader.Comma, reader.ReuseRecord = -1, importDelimiter(text), true
	header, e := reader.Read()
	if e != nil {
		return Record{}, invalid("csv", say("The file is empty or is not CSV.", "Filen er tom eller er ikke CSV."))
	}
	columns := len(header)
	skuAt, priceAt, currencyAt, e := importColumns(header, f)
	if e != nil {
		return Record{}, e
	}
	plan, unchanged, rows, wrong := []Object{}, 0, 0, 0
	problems, seen := map[string]string{}, map[string]bool{}
	for {
		cells, e := reader.Read()
		if e == io.EOF {
			break
		}
		if e != nil {
			return Record{}, invalid("csv", sayf("The file cannot be read as CSV: %s", "Filen kan ikke leses som CSV: %s", e))
		}
		if rows++; rows > maxImportRows {
			return Record{}, invalid("csv", say("A file holds at most 20 000 rows.", "En fil kan ha høyst 20 000 rader."))
		}
		row, _ := reader.FieldPos(0)
		refuse := func(message string) {
			if wrong++; wrong <= importProblems {
				problems[fmt.Sprintf("row:%d", row)] = message
			}
		}
		if len(cells) != columns {
			refuse(sayf("This row has %d columns, the first one has %d.", "Denne raden har %d kolonner, den første har %d.", len(cells), columns))
			continue
		}
		sku := strings.Clone(strings.TrimSpace(cells[skuAt]))
		if seen[sku] {
			refuse(sayf("%s is on more than one row.", "%s står på flere rader.", shortText(sku)))
			continue
		}
		seen[sku] = true
		price, problem := importPrice(cells[priceAt], format)
		if problem != "" {
			refuse(problem)
			continue
		}
		if price <= 0 || price > 100_000_000 {
			refuse(say("Enter a price over 0 and at most 1 000 000.", "Skriv en pris over 0 og høyst 1 000 000."))
			continue
		}
		products, e := recordsWhere(o.db, `org=? AND kind='products' AND number=?`, o.actor.Org, sku)
		if e != nil {
			return Record{}, e
		}
		if len(products) != 1 {
			refuse(sayf("No product has the number %s.", "Ingen produkter har nummeret %s.", strconv.Quote(shortText(sku))))
			continue
		}
		p := products[0]
		currency := str(p.Data, "currency")
		if currencyAt >= 0 && !strings.EqualFold(strings.TrimSpace(cells[currencyAt]), currency) {
			refuse(sayf("The product is priced in %s.", "Produktet er priset i %s.", currency))
			continue
		}
		if below := belowCost(price, num(p.Data, "cost"), currency); below != "" {
			refuse(below)
			continue
		}
		if price == num(p.Data, "price") {
			unchanged++
			continue
		}
		plan = append(plan, Object{"row": row, "target": p.ID, "sku": sku, "title": p.Title, "revision": p.Revision, "before": num(p.Data, "price"), "after": price, "currency": currency})
	}
	if wrong > 0 {
		return Record{}, &Problem{Status: 422, Code: "validation", Message: sayf("%d of %s %s wrong. Nothing was changed.", "%d av %s %s feil. Ingenting er endret.", wrong, oneOrMany(rows, say("1 row", "1 rad"), sayf("%d rows", "%d rader", rows)), oneOrMany(wrong, say("is", "er"), say("are", "er"))), Fields: problems}
	}
	if len(plan) == 0 {
		return Record{}, invalid("csv", say("No row changes a price.", "Ingen rad endrer en pris."))
	}
	r := Record{Org: o.actor.Org, Data: Object{"rows": plan, "unchanged": unchanged, "excluded": []int64{}, "snapshotAt": now()}}
	if e = o.sumImport(&r); e != nil {
		return Record{}, e
	}
	title := fmt.Sprintf("Price import · %d rows", len(plan))
	if len(plan) == 1 {
		title = "Price import · 1 row"
	}
	return o.add("imports", title, "prepared", "", "", "", r.Data)
}

// importRows are the rows of the plan that are not left out.
func importRows(r Record) []Object {
	left := map[int64]bool{}
	var numbers []int64
	_ = json.Unmarshal([]byte(encoded(r.Data["excluded"])), &numbers)
	for _, n := range numbers {
		left[n] = true
	}
	rows := []Object{}
	for _, row := range objects(r.Data, "rows") {
		if !left[num(row, "row")] {
			rows = append(rows, row)
		}
	}
	return rows
}

// sumImport writes what an approval policy may ask about, as a price change has it.
func (o Operation) sumImport(r *Record) error {
	lines := []priceLine{}
	month := clock().Format("2006-01")
	for _, row := range importRows(*r) {
		p, e := getRecord(o.db, r.Org, str(row, "target"))
		if e != nil {
			return e
		}
		inNOK := func(n int64) int64 { return toNOK(o.db, r.Org, str(row, "currency"), month, n) }
		lines = append(lines, priceLine{Price: inNOK(num(row, "before")), Next: inNOK(num(row, "after")), Cost: inNOK(num(p.Data, "cost"))})
	}
	sumPrices(lines).into(r.Data)
	r.Data["currency"], r.Data["count"] = "NOK", len(lines)
	return nil
}

func (o Operation) importChange(r Record) (Record, error) {
	switch o.command.Action {
	case "cancel":
		r.Status = "cancelled"
		return r, o.save(&r)
	case "exclude-rows":
		return o.excludeRows(r)
	}
	rows := importRows(r)
	if len(rows) == 0 {
		return r, invalid("rows", say("Every row is left out.", "Alle radene er utelatt."))
	}
	for _, row := range rows {
		p, e := o.sameKind(str(row, "target"), "products")
		if e != nil {
			return r, e
		}
		if int64(p.Revision) != num(row, "revision") {
			return r, fail(409, "outdatedPlan", sayf("%s changed after the import was prepared. Prepare it again; no price was changed.", "%s er endret etter at importen ble forberedt. Forbered den på nytt; ingen priser er endret.", str(row, "sku")))
		}
	}
	if e := o.sumImport(&r); e != nil {
		return r, e
	}
	if refusal, e := importApproval(o.db, r, o.actor.ID); e != nil {
		return r, e
	} else if refusal != "" {
		return r, fail(409, "approvalNeeded", refusal)
	}
	for _, row := range rows {
		p, e := getRecord(o.db, r.Org, str(row, "target"))
		if e != nil {
			return r, e
		}
		p.Data["price"] = num(row, "after")
		if e = saveRecord(o.db, &p); e != nil {
			return r, e
		}
		if e = o.standardPrice(p); e != nil {
			return r, e
		}
	}
	// The rows left out are not part of what was done.
	r.Data["leftOut"] = len(objects(r.Data, "rows")) - len(rows)
	r.Data["rows"], r.Data["excluded"] = rows, []int64{}
	r.Status, r.Data["committedAt"], r.Data["committedBy"] = "committed", now(), o.actor.ID
	return r, o.save(&r)
}

// excludeRows takes the whole list of rows to leave out, so sending it twice is the same as once.
func (o Operation) excludeRows(r Record) (Record, error) {
	var numbers []int64
	if json.Unmarshal([]byte(o.command.Fields["rows"]), &numbers) != nil {
		return r, invalid("rows", say("Send the row numbers as a JSON list.", "Send radnumrene som en JSON-liste."))
	}
	known := map[int64]bool{}
	for _, row := range objects(r.Data, "rows") {
		known[num(row, "row")] = true
	}
	left := []int64{}
	for _, n := range numbers {
		if !known[n] {
			return r, invalid("rows", sayf("The plan has no row %d.", "Planen har ingen rad %d.", n))
		}
		known[n] = false
		left = append(left, n)
	}
	if len(left) == len(objects(r.Data, "rows")) {
		return r, invalid("rows", say("Leave at least one row in, or cancel the import.", "La minst én rad være med, eller avbryt importen."))
	}
	r.Data["excluded"] = left
	if e := o.sumImport(&r); e != nil {
		return r, e
	}
	return r, o.save(&r)
}

// importApproval holds an import to the policies of a price change: when one of them asks for an
// approval, a person with a seat in it who did not prepare the import commits it. "" lets the actor.
func importApproval(db DB, r Record, actor string) (string, error) {
	steps, e := approvalSteps(db, r, clock())
	if e != nil {
		return "", e
	}
	for _, step := range steps {
		names, has := []string{}, false
		for _, seat := range objects(step, "seats") {
			names = append(names, str(seat, "name"))
			has = has || str(seat, "actor") == actor
		}
		if !has {
			return sayf("These prices need an approval (%s). %s can commit the import.", "Disse prisene må godkjennes (%s). %s kan utføre importen.", str(step, "title"), firstNonEmpty(strings.Join(names, ", "), say("Nobody", "Ingen"))), nil
		}
	}
	return "", nil
}

// importView is what the import screen shows beside the rows.
func importView(db DB, a Actor, r Record) (Object, error) {
	out := Object{"needs": ""}
	if r.Status != "prepared" {
		return out, nil
	}
	refusal, e := importApproval(db, r, a.ID)
	out["needs"] = refusal
	return out, e
}

// importSection is the plan on the page of the record, where another person reads it before
// committing: the rows that are imported, the first 500 of a long file.
func importSection(r Record) Section {
	rows := importRows(r)
	title := sayf("New prices: %d", "Nye priser: %d", len(rows))
	if len(rows) > 500 {
		title = sayf("New prices: the first 500 of %d", "Nye priser: de første 500 av %d", len(rows))
		rows = rows[:500]
	}
	section := Section{Title: title, Columns: []string{say("Row", "Rad"), say("Product number", "Produktnummer"), say("Product", "Produkt"), say("Before", "Før"), say("After", "Etter"), say("Change", "Endring")}, Rows: [][]string{}}
	for _, row := range rows {
		before, after := num(row, "before"), num(row, "after")
		change := float64(after-before) * 100 / float64(max(1, before))
		section.Rows = append(section.Rows, []string{describeInt(num(row, "row")), str(row, "sku"), str(row, "title"), humanAmount(before, str(row, "currency")), humanAmount(after, str(row, "currency")), fmt.Sprintf("%+.1f %%", change)})
	}
	return section
}
