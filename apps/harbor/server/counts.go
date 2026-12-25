package main

import (
	"encoding/json"
	"fmt"
	"strings"
)

// Cycle counts (H38). A count freezes what the ledger says of a warehouse, an aisle or a category;
// people count without seeing it (blind), and the difference is posted once it is approved. The
// lines are in count_lines and never in the record's data, so no generic answer can show them.
//
// The difference of a line is what was counted minus what the ledger said when it was counted:
// `expected` plus every movement of the batch from the snapshot to the entry. Goods that leave
// after a line is counted do not become a difference.

const (
	maxCountLines    = 300
	countUnitLimit   = 5       // units
	countValueLimit  = 200_000 // minor units of NOK
	countOpenStatus  = "open|counted"
	countEveryone    = "warehouse quality manager"
	countApprovers   = "quality manager"
	countLinesFilter = ` FROM count_lines l JOIN records b ON b.id=l.batch LEFT JOIN records p ON p.id=l.product WHERE l.org=? AND l.count=? ORDER BY l.bin,p.number,l.batch`
)

func createCountAction() Action {
	return entry("create", text("New count", "Ny telling"), text("Freezes what the stock ledger says now. The people who count do not see it.", "Fryser det lagerreskontroen sier nå. De som teller, ser det ikke."), countEveryone, "",
		field("warehouse", say("Warehouse", "Lager"), "").lookup("warehouses"), optional("aisle", say("Aisle or bin", "Hylleseksjon eller hylleplass"), say("The start of the bins to count, for example B. Empty: the whole warehouse.", "Begynnelsen på hylleplassene som skal telles, for eksempel B. Tomt: hele lageret.")).is("text"), optional("due", say("Due date", "Forfallsdato"), say("Empty: today.", "Tomt: i dag.")).is("date"))
}

func countActions() []Action {
	return []Action{
		entry("enter", text("Save the count", "Lagre tellingen"), text("Write the counted quantities of the changed lines.", "Skriv de talte antallene for linjene som er endret."), countEveryone, "open", field("lines", say("Lines (JSON)", "Linjer (JSON)"), say("[{batch,counted}]; counted null empties a line.", "[{batch,counted}]; counted null tømmer en linje.")).is("json")),
		entry("submit", text("Finish counting", "Fullfør tellingen"), text("Every line must be counted. The differences are worked out now.", "Hver linje må være talt. Avvikene regnes ut nå."), countEveryone, "open"),
		entry("recount", text("Count again", "Tell på nytt"), text("Opens the chosen lines again. Without a choice, the lines over the limit.", "Åpner de valgte linjene igjen. Uten et valg, linjene over grensen."), countApprovers, "counted", optional("lines", say("Lines (JSON)", "Linjer (JSON)"), say("Ids of batches; empty is every line over the limit.", "Id-er for partier; tomt betyr alle linjer over grensen.")).is("json"), reasonField),
		entry("approve", text("Post the differences", "Bokfør avvikene"), text("One stock movement per line with a difference. A line over the limit needs quality or a manager who did not count it.", "Én lagerbevegelse per linje med avvik. En linje over grensen krever kvalitet eller en leder som ikke har talt den."), countEveryone, "counted", optional("reason", say("Note", "Merknad"), "").is("multiline")),
		entry("cancel", text("Cancel the count", "Avbryt tellingen"), text("Nothing is posted.", "Ingenting bokføres."), countEveryone, countOpenStatus, reasonField),
	}
}

type countLine struct {
	Batch    string `json:"batch"`
	Number   string `json:"number"`
	Product  string `json:"product"`
	SKU      string `json:"sku"`
	Title    string `json:"title"`
	Bin      string `json:"bin"`
	Counted  *int64 `json:"counted"`
	By       string `json:"by"`
	Expected *int64 `json:"expected,omitempty"` // left out while the count is blind for the reader
	Variance *int64 `json:"variance,omitempty"`
	Value    *int64 `json:"value,omitempty"` // of the difference, minor units of NOK; left out without margin.read
	Over     bool   `json:"over"`
	seen     int64
	unit     int64
}

func countLines(db DB, r Record) ([]countLine, error) {
	rows, e := db.Query(`SELECT l.batch,coalesce(b.number,''),l.product,coalesce(p.number,''),coalesce(p.title,b.title),l.bin,l.expected,l.counted,l.seen,l.counted_by,l.variance,l.over,l.unit`+countLinesFilter, r.Org, r.ID)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []countLine{}
	for rows.Next() {
		var l countLine
		var expected int64
		if e = rows.Scan(&l.Batch, &l.Number, &l.Product, &l.SKU, &l.Title, &l.Bin, &expected, &l.Counted, &l.seen, &l.By, &l.Variance, &l.Over, &l.unit); e != nil {
			return nil, e
		}
		l.Expected = &expected
		out = append(out, l)
	}
	return out, rows.Err()
}

func (o Operation) lastMovement() (id int64, e error) {
	e = o.db.QueryRow(`SELECT coalesce(max(id),0) FROM movements`).Scan(&id)
	return
}

func (o Operation) createCount() (Record, error) {
	f := o.command.Fields
	warehouse, e := o.sameKind(f["warehouse"], "warehouses")
	if e != nil {
		return Record{}, e
	}
	if own := memberWarehouses(o.db, o.actor); len(own) > 0 && !contains(own, warehouse.ID) {
		return Record{}, fail(403, "forbidden", say("Your warehouse list does not include ", "Lagrene dine omfatter ikke ")+warehouse.Title+".")
	}
	due := firstNonEmpty(f["due"], todayString())
	if f["due"] != "" {
		if due, e = dateValue(f, "due"); e != nil {
			return Record{}, e
		}
		if due < todayString() {
			return Record{}, invalid("due", say("Choose today or a later day.", "Velg i dag eller en senere dag."))
		}
	}
	aisle := strings.ToUpper(strings.TrimSpace(f["aisle"]))
	snapshot, e := o.lastMovement()
	if e != nil {
		return Record{}, e
	}
	// A batch another count has open is left out: two counts would post the same difference twice.
	rows, e := o.db.Query(`SELECT b.id,b.product,coalesce(json_extract(b.data,'$.bin'),''),(SELECT coalesce(sum(m.quantity),0) FROM movements m WHERE m.org=b.org AND m.batch=b.id) q,
		coalesce((SELECT json_extract(p.data,'$.cost') FROM records p WHERE p.id=b.product),0),coalesce((SELECT json_extract(p.data,'$.currency') FROM records p WHERE p.id=b.product),'NOK')
		FROM records b WHERE b.org=? AND b.kind='stock' AND b.warehouse=? AND substr(upper(coalesce(json_extract(b.data,'$.bin'),'')),1,?)=?
		AND NOT EXISTS (SELECT 1 FROM count_lines l JOIN records c ON c.id=l.count WHERE l.org=b.org AND l.batch=b.id AND c.status IN ('open','counted'))
		AND q>0 ORDER BY 3,1 LIMIT ?`, o.actor.Org, warehouse.ID, len(aisle), aisle, maxCountLines+1)
	if e != nil {
		return Record{}, e
	}
	type found struct {
		batch, product, bin, currency string
		quantity, cost                int64
	}
	lines := []found{}
	for rows.Next() {
		var l found
		if e = rows.Scan(&l.batch, &l.product, &l.bin, &l.quantity, &l.cost, &l.currency); e != nil {
			rows.Close()
			return Record{}, e
		}
		lines = append(lines, l)
	}
	if e = rows.Close(); e != nil {
		return Record{}, e
	}
	if len(lines) == 0 {
		return Record{}, invalid("aisle", say("No goods to count here, or another count already has them.", "Det er ingen varer å telle her, eller en annen telling har dem alt."))
	}
	if len(lines) > maxCountLines {
		return Record{}, invalid("aisle", sayf("More than %d lines. Choose an aisle.", "Mer enn %d linjer. Velg en hylleseksjon.", maxCountLines))
	}
	place := lastPart(warehouse.Title)
	if aisle != "" {
		place += " " + aisle
	}
	r, e := o.add("counts", place, "open", "", "", "", Object{"warehouse": warehouse.ID, "aisle": aisle, "due": due, "owner": o.actor.ID, "size": len(lines), "counted": 0})
	if e != nil {
		return r, e
	}
	month := clock().Format("2006-01")
	for _, l := range lines {
		unit := toNOK(o.db, r.Org, l.currency, month, l.cost)
		if _, e = o.db.Exec(`INSERT INTO count_lines(org,count,batch,product,bin,expected,seen,unit) VALUES(?,?,?,?,?,?,?,?)`, r.Org, r.ID, l.batch, l.product, l.bin, l.quantity, snapshot, unit); e != nil {
			return r, e
		}
	}
	return r, nil
}

func (o Operation) changeCount(r Record) (Record, error) {
	f := o.command.Fields
	lines, e := countLines(o.db, r)
	if e != nil {
		return r, e
	}
	switch o.command.Action {
	case "enter":
		return o.enterCount(r, lines)
	case "submit":
		return o.submitCount(r, lines)
	case "recount":
		return o.recount(r, lines)
	case "approve":
		return o.approveCount(r, lines)
	case "cancel":
		r.Status = "cancelled"
		r.Data["cancelReason"] = f["reason"]
	default:
		return r, fail(422, "action", say("Unsupported action.", "Handlingen støttes ikke."))
	}
	return r, o.save(&r)
}

// enterCount writes the lines of one save, every problem at once, as lines.<n>.counted.
func (o Operation) enterCount(r Record, lines []countLine) (Record, error) {
	var in []struct {
		Batch   string `json:"batch"`
		Counted *int64 `json:"counted"`
	}
	if e := json.Unmarshal([]byte(o.command.Fields["lines"]), &in); e != nil || len(in) == 0 || len(in) > maxCountLines {
		return r, invalid("lines", sayf("Send 1 to %d lines with whole numbers.", "Send 1 til %d linjer med hele tall.", maxCountLines))
	}
	known := map[string]bool{}
	for _, l := range lines {
		known[l.Batch] = true
	}
	problems := map[string]string{}
	seen, e := o.lastMovement()
	if e != nil {
		return r, e
	}
	for i, x := range in {
		switch {
		case !known[x.Batch]:
			problems[lineKey(i+1, "batch")] = say("This batch is not in the count.", "Partiet er ikke med i tellingen.")
			continue
		case x.Counted != nil && (*x.Counted < 0 || *x.Counted > 1_000_000):
			problems[lineKey(i+1, "counted")] = say("Enter a whole number from 0 to 1 000 000.", "Skriv et helt tall fra 0 til 1 000 000.")
			continue
		}
		delete(known, x.Batch) // the same batch twice is refused
		by := o.actor.ID
		if x.Counted == nil {
			by = ""
		}
		if _, e = o.db.Exec(`UPDATE count_lines SET counted=?,seen=?,counted_by=?,variance=NULL,over=0 WHERE org=? AND count=? AND batch=?`, x.Counted, seen, by, r.Org, r.ID, x.Batch); e != nil {
			return r, e
		}
	}
	if len(problems) > 0 {
		return r, &Problem{Status: 422, Code: "validation", Message: say("Correct the lines marked below.", "Rett linjene som er merket nedenfor."), Fields: problems}
	}
	return r, o.saveCount(&r, fmt.Sprintf("%d lines", len(in)))
}

// saveCount keeps how many lines are counted on the record, for the list.
func (o Operation) saveCount(r *Record, summary string) error {
	var counted int64
	if e := o.db.QueryRow(`SELECT count(*) FROM count_lines WHERE org=? AND count=? AND counted IS NOT NULL`, r.Org, r.ID).Scan(&counted); e != nil {
		return e
	}
	before := num(r.Data, "counted")
	r.Data["counted"] = counted
	if e := saveRecord(o.db, r); e != nil {
		return e
	}
	return appendAuditDetail(o.db, o.actor, o.command.ID, o.command.Action, *r, summary, []Object{{"field": "counted", "from": before, "to": counted}})
}

func (o Operation) submitCount(r Record, lines []countLine) (Record, error) {
	missing, different, over := 0, 0, 0
	for _, l := range lines {
		if l.Counted == nil {
			missing++
		}
	}
	if missing > 0 {
		return r, fail(409, "notCounted", oneOrMany(missing, say("1 line is not counted yet. Write 0 if the bin is empty.", "1 linje er ikke talt ennå. Skriv 0 hvis hyllen er tom."), sayf("%d lines are not counted yet. Write 0 where the bin is empty.", "%d linjer er ikke talt ennå. Skriv 0 der hyllen er tom.", missing)))
	}
	for _, l := range lines {
		var ledger int64
		if e := o.db.QueryRow(`SELECT coalesce(sum(quantity),0) FROM movements WHERE org=? AND batch=? AND id<=?`, r.Org, l.Batch, l.seen).Scan(&ledger); e != nil {
			return r, e
		}
		variance := *l.Counted - ledger
		units := max(variance, -variance)
		large := units >= countUnitLimit || units*l.unit >= countValueLimit
		if variance != 0 {
			different++
		}
		if large {
			over++
		}
		if _, e := o.db.Exec(`UPDATE count_lines SET variance=?,over=? WHERE org=? AND count=? AND batch=?`, variance, large, r.Org, r.ID, l.Batch); e != nil {
			return r, e
		}
	}
	r.Status = "counted"
	r.Data["differences"], r.Data["over"], r.Data["submittedBy"] = different, over, o.actor.ID
	return r, o.save(&r)
}

func (o Operation) recount(r Record, lines []countLine) (Record, error) {
	chosen := []string{}
	if raw := o.command.Fields["lines"]; raw != "" {
		if e := json.Unmarshal([]byte(raw), &chosen); e != nil {
			return r, invalid("lines", say("Send the ids of the batches.", "Send id-ene til partiene."))
		}
	}
	known := map[string]bool{}
	for _, l := range lines {
		known[l.Batch] = true
		if l.Over && o.command.Fields["lines"] == "" {
			chosen = append(chosen, l.Batch)
		}
	}
	if len(chosen) == 0 {
		return r, invalid("lines", say("Choose at least one line to count again.", "Velg minst én linje som skal telles på nytt."))
	}
	for _, batch := range chosen {
		if !known[batch] {
			return r, invalid("lines", say("Choose lines of this count.", "Velg linjer i denne tellingen."))
		}
		if _, e := o.db.Exec(`UPDATE count_lines SET counted=NULL,counted_by='',variance=NULL,over=0 WHERE org=? AND count=? AND batch=?`, r.Org, r.ID, batch); e != nil {
			return r, e
		}
	}
	r.Status = "open"
	r.Data["recountReason"] = o.command.Fields["reason"]
	r.Data["counted"] = len(lines) - len(chosen)
	delete(r.Data, "differences")
	delete(r.Data, "over")
	return r, o.save(&r)
}

// approveCount posts one `count` movement per line with a difference, all or nothing.
func (o Operation) approveCount(r Record, lines []countLine) (Record, error) {
	for _, l := range lines {
		if !l.Over {
			continue
		}
		if !contains(roles(countApprovers), o.actor.Role) {
			return r, fail(403, "forbidden", say("A difference is over the limit. Quality or a manager must approve this count.", "Et avvik er over grensen. Kvalitet eller en leder må godkjenne denne tellingen."))
		}
		if l.By == o.actor.ID {
			return r, fail(403, "ownCount", say("You counted a line with a difference over the limit. Somebody else must approve it.", "Du har talt en linje med et avvik over grensen. En annen må godkjenne den."))
		}
	}
	for _, l := range lines {
		if l.Variance == nil || *l.Variance == 0 {
			continue
		}
		balance, reserved, e := stockBalance(o.db, r.Org, l.Batch)
		if e != nil {
			return r, e
		}
		if balance+*l.Variance < reserved {
			return r, fail(409, "reservedGoods", sayf("%s %s in bin %s: %s reserved for orders, and fewer are left. Put the batch on hold or move the reservations first.", "%s %s på hylleplass %s: %s er reservert til ordrer, og det er færre igjen. Sperr partiet eller flytt reservasjonene først.", l.SKU, l.Title, l.Bin, oneOrMany(reserved, say("1 unit is", "1 enhet"), sayf("%d units are", "%d enheter", reserved))))
		}
		if e = o.movement("count", l.Batch, r.ID, *l.Variance, "Cycle count "+r.numberIn(o.db)); e != nil {
			return r, e
		}
	}
	r.Status = "approved"
	r.Data["approvedBy"] = o.actor.ID
	if note := o.command.Fields["reason"]; note != "" {
		r.Data["note"] = note
	}
	return r, o.save(&r)
}

// blindCount says whether the reader must not see what the ledger says: the warehouse, until the
// count is posted or cancelled. A recount stays blind, so the difference is hidden with it.
func blindCount(a Actor, r Record) bool {
	return a.Role == "warehouse" && contains(roles("open counted"), r.Status)
}

// countView is the typed block of the page.
func countView(db DB, a Actor, r Record) (Object, error) {
	lines, e := countLines(db, r)
	if e != nil {
		return nil, e
	}
	blind, values, own := blindCount(a, r), can(a, "margin.read"), false
	names := map[string]string{}
	name := func(id string) string {
		if _, ok := names[id]; !ok && id != "" {
			names[id] = memberName(db, r.Org, id)
		}
		return names[id]
	}
	for i := range lines {
		l := &lines[i]
		own = own || !blind && l.Over && l.By == a.ID
		l.By = name(l.By)
		if values && l.Variance != nil {
			v := *l.Variance * l.unit
			l.Value = &v
		}
		if blind {
			l.Expected, l.Variance, l.Value, l.Over = nil, nil, nil, false
		}
	}
	view := Object{"number": r.numberIn(db), "warehouseTitle": "", "aisle": str(r.Data, "aisle"), "due": str(r.Data, "due"), "by": name(firstNonEmpty(str(r.Data, "submittedBy"), str(r.Data, "owner"))), "approvedBy": name(str(r.Data, "approvedBy")),
		"recountReason": str(r.Data, "recountReason"), "blind": blind, "ownCount": own, "size": countSize(r), "counted": num(r.Data, "counted"), "differences": num(r.Data, "differences"), "over": num(r.Data, "over"), "lines": lines, "posted": []Object{}}
	if w, e := recordByID(db, r.Org, str(r.Data, "warehouse")); e == nil {
		view["warehouseTitle"] = lastPart(w.Title)
	}
	if len(lines) > 0 {
		return view, nil
	}
	// A count from before H38 has no lines, only what it posted.
	rows, e := db.Query(`SELECT m.batch,coalesce(p.number,''),coalesce(p.title,m.product),coalesce(json_extract(b.data,'$.bin'),''),m.quantity FROM movements m LEFT JOIN records b ON b.id=m.batch LEFT JOIN records p ON p.id=m.product WHERE m.org=? AND m.record=? AND m.kind='count' ORDER BY m.id`, r.Org, r.ID)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	posted := []Object{}
	for rows.Next() {
		var batch, sku, title, bin string
		var quantity int64
		if e = rows.Scan(&batch, &sku, &title, &bin, &quantity); e != nil {
			return nil, e
		}
		posted = append(posted, Object{"batch": batch, "sku": sku, "title": title, "bin": bin, "quantity": quantity})
	}
	view["posted"] = posted
	return view, rows.Err()
}

// countSize is how many lines a count has; one from before H38 only says how many were counted.
func countSize(r Record) int64 { return max(num(r.Data, "size"), num(r.Data, "counted")) }

type countRow struct {
	Row
	By          string `json:"by"`
	Counted     int64  `json:"counted"`
	Size        int64  `json:"size"`
	Differences int64  `json:"differences"`
}

func countRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := countRow{Row: item.(Row)}
		r, e := getRecord(db, a.Org, row.ID)
		if e != nil {
			return nil, e
		}
		row.By = memberName(db, a.Org, firstNonEmpty(str(r.Data, "submittedBy"), str(r.Data, "owner")))
		row.Counted, row.Size, row.Differences = num(r.Data, "counted"), countSize(r), num(r.Data, "differences")
		out = append(out, row)
	}
	return out, nil
}

// countMayApprove takes the approve button away from a person the server would refuse.
func countMayApprove(db DB, a Actor, r Record) bool {
	lines, e := countLines(db, r)
	if e != nil {
		return false
	}
	for _, l := range lines {
		if l.Over && (l.By == a.ID || !contains(roles(countApprovers), a.Role)) {
			return false
		}
	}
	return true
}
