package main

import (
	"bytes"
	"fmt"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// sampleLine is one line of the sample statement.
type sampleLine struct {
	day          time.Time
	text         string
	amount       int64
	reference    string
	kid          string
	counterparty string
}

// bankSample is GET /api/bank/sample.csv?variant=utf8|cp1252|iso: a statement for the last
// days that pays some open invoices, so step 2 of the import always has something to correct.
// It carries two equal card payments on one day (both must be kept) and a bank fee.
func bankSample(c *Ctx) (any, error) {
	variant := c.str("variant")
	if variant == "" {
		variant = "utf8"
	}
	if variant != "utf8" && variant != "cp1252" && variant != "iso" {
		c.badParam("variant", "Unknown value.", "Ukjent verdi.")
		return nil, c.refused()
	}
	today, _ := time.Parse("2006-01-02", c.today)
	rows, err := c.db.Query(`SELECT i.number,i.kid,i.gross-i.paid_amount,cu.name FROM invoices i JOIN customers cu ON cu.id=i.customer_id
 WHERE i.kind='invoice' AND i.status='issued' AND i.currency='NOK' AND i.gross-i.paid_amount>0 ORDER BY i.id DESC LIMIT 5`)
	if err != nil {
		return nil, err
	}
	var lines []sampleLine
	n := 0
	for rows.Next() {
		var number, kid, name string
		var amount int64
		if err := rows.Scan(&number, &kid, &amount, &name); err != nil {
			_ = rows.Close()
			return nil, err
		}
		n++
		lines = append(lines, sampleLine{today.AddDate(0, 0, -n), "Innbetaling " + number, amount, number, kid, name})
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close()
	card := today.AddDate(0, 0, -2)
	lines = append(lines,
		sampleLine{card, "Kortkjøp Telenor", -34900, "CARD-TELENOR", "", "Telenor Norge AS"},
		sampleLine{card, "Kortkjøp Telenor", -34900, "CARD-TELENOR", "", "Telenor Norge AS"},
		sampleLine{today.AddDate(0, 0, -3), "Innbetaling fra kunde", 125000, "", "", "Bjørnsgård Sjømat & Fiskeri AS"},
		sampleLine{today.AddDate(0, 0, -1), "Gebyr kontoføring", -35000, "", "", "Banken"})
	body := sampleBody(variant, lines)
	return klar.File{Name: "ledger-statement-" + variant + ".csv", Type: "text/csv; charset=utf-8", Body: body}, nil
}

func sampleBody(variant string, lines []sampleLine) []byte {
	var sb strings.Builder
	money := func(v int64, comma bool) string {
		s := decimal(v)
		if comma {
			s = strings.Replace(s, ".", ",", 1)
		}
		return s
	}
	switch variant {
	case "cp1252":
		sb.WriteString("Kontoutskrift Driftskonto\r\nKonto 1234.56.78903 Perioden til i dag\r\n")
		sb.WriteString("Bokføringsdato;Beskrivelse;Inn;Ut;Referanse;KID;Motpart\r\n")
		for _, l := range lines {
			in, out := "", ""
			if l.amount >= 0 {
				in = money(l.amount, true)
			} else {
				out = money(-l.amount, true)
			}
			fmt.Fprintf(&sb, "%s;%s;%s;%s;%s;%s;%s\r\n", l.day.Format("02.01.2006"), l.text, in, out, l.reference, l.kid, l.counterparty)
		}
		return encodeCP1252(sb.String())
	case "iso":
		sb.WriteString("date,text,amount,reference,kid\n")
		for _, l := range lines {
			fmt.Fprintf(&sb, "%s,\"%s, %s\",%s,%s,%s\n", l.day.Format("2006-01-02"), l.text, l.counterparty, money(l.amount, false), l.reference, l.kid)
		}
		return []byte(sb.String())
	}
	var buf bytes.Buffer
	buf.WriteString("Dato;Tekst;Beløp;Referanse;KID\r\n")
	for _, l := range lines {
		fmt.Fprintf(&buf, "%s;%s;%s;%s;%s\r\n", l.day.Format("02.01.2006"), l.text+" "+l.counterparty, money(l.amount, true), l.reference, l.kid)
	}
	return buf.Bytes()
}
