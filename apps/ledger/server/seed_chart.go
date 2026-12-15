package main

import (
	"fmt"
	"strings"
)

// chartAccount is one row of the chart of accounts in two languages (NS 4102 pattern).
type chartAccount struct {
	code, en, nb, kind, parent string
	header                     bool
}

// chart lists parents before children. Migration 7 inserts it with INSERT OR IGNORE, so a
// database that already has an account of the same code keeps it; fresh and migrated
// databases agree on every code that this table names.
var chart = []chartAccount{
	{"1000", "Assets", "Eiendeler", "asset", "", true},
	{"1100", "Fixed assets", "Anleggsmidler", "asset", "1000", true},
	{"1110", "Equipment", "Inventar og utstyr", "asset", "1100", false},
	{"1120", "Vehicles", "Kjøretøyer", "asset", "1100", false},
	{"1130", "Buildings", "Bygninger", "asset", "1100", false},
	{"1140", "Land", "Tomter", "asset", "1100", false},
	{"1150", "Intangible assets", "Immaterielle eiendeler", "asset", "1100", false},
	{"1180", "Accumulated depreciation", "Akkumulerte avskrivninger", "asset", "1100", false},
	{"1400", "Current assets", "Omløpsmidler", "asset", "1000", true},
	{"1440", "Inventory of goods", "Varelager", "asset", "1400", false},
	{"1460", "Work in progress", "Varer under tilvirkning", "asset", "1400", false},
	{"1500", "Accounts receivable", "Kundefordringer", "asset", "1400", false},
	{"1510", "Other receivables", "Andre fordringer", "asset", "1400", false},
	{"1530", "Receivables from employees", "Fordringer på ansatte", "asset", "1400", false},
	{"1570", "Prepaid expenses", "Forskuddsbetalte kostnader", "asset", "1400", false},
	{"1580", "Accrued income", "Opptjent, ikke fakturert inntekt", "asset", "1400", false},
	{"1900", "Cash and bank", "Kontanter og bank", "asset", "1400", true},
	{"1910", "Cash", "Kontanter", "asset", "1900", false},
	{"1920", "Operating bank account", "Driftskonto", "asset", "1900", false},
	{"1930", "Savings account", "Sparekonto", "asset", "1900", false},
	{"1950", "Tax withholding account", "Skattetrekkskonto", "asset", "1900", false},
	{"1960", "Foreign currency account", "Valutakonto", "asset", "1900", false},
	{"1999", "Suspense", "Mellomkonto", "asset", "1400", false},

	{"2000", "Equity", "Egenkapital", "equity", "", true},
	{"2050", "Share capital", "Aksjekapital", "equity", "2000", false},
	{"2060", "Share premium", "Overkurs", "equity", "2000", false},
	{"2080", "Retained earnings", "Annen egenkapital", "equity", "2000", false},
	{"2090", "Profit or loss for the year", "Årsresultat", "equity", "2000", false},

	{"2300", "Liabilities", "Gjeld", "liability", "", true},
	{"2210", "Bank loan", "Banklån", "liability", "2300", false},
	{"2230", "Other long-term debt", "Annen langsiktig gjeld", "liability", "2300", false},
	{"2400", "Accounts payable", "Leverandørgjeld", "liability", "2300", false},
	{"2500", "Tax payable", "Betalbar skatt", "liability", "2300", false},
	{"2600", "Payroll liabilities", "Skyldig lønn og avgifter", "liability", "2300", true},
	{"2610", "Employer's tax payable", "Skyldig arbeidsgiveravgift", "liability", "2600", false},
	{"2620", "Withheld tax payable", "Skyldig skattetrekk", "liability", "2600", false},
	{"2630", "Holiday pay liability", "Skyldig feriepenger", "liability", "2600", false},
	{"2640", "Pension liability", "Skyldig pensjon", "liability", "2600", false},
	{"2700", "Output VAT 25 %", "Utgående merverdiavgift 25 %", "liability", "2300", false},
	{"2702", "Output VAT 15 %", "Utgående merverdiavgift 15 %", "liability", "2300", false},
	{"2703", "Output VAT 12 %", "Utgående merverdiavgift 12 %", "liability", "2300", false},
	{"2710", "Input VAT 25 %", "Inngående merverdiavgift 25 %", "liability", "2300", false},
	{"2712", "Input VAT 15 %", "Inngående merverdiavgift 15 %", "liability", "2300", false},
	{"2713", "Input VAT 12 %", "Inngående merverdiavgift 12 %", "liability", "2300", false},
	{"2720", "Output VAT, reverse charge", "Utgående mva, omvendt avgiftsplikt", "liability", "2300", false},
	{"2740", "VAT settlement", "Oppgjørskonto merverdiavgift", "liability", "2300", false},
	{"2800", "Dividends payable", "Avsatt utbytte", "liability", "2300", false},
	{"2900", "Customer advances", "Forskudd fra kunder", "liability", "2300", false},
	{"2910", "Accrued expenses", "Påløpte kostnader", "liability", "2300", false},
	{"2920", "Other current liabilities", "Annen kortsiktig gjeld", "liability", "2300", false},

	{"3000", "Operating revenue", "Driftsinntekter", "revenue", "", true},
	{"3100", "Sales of services", "Salg av tjenester", "revenue", "3000", false},
	{"3110", "Consulting", "Konsulentinntekter", "revenue", "3000", false},
	{"3120", "Licences", "Lisensinntekter", "revenue", "3000", false},
	{"3130", "Support and maintenance", "Support og vedlikehold", "revenue", "3000", false},
	{"3200", "Sales of goods", "Salg av varer", "revenue", "3000", false},
	{"3300", "Export sales", "Eksportsalg", "revenue", "3000", false},
	{"3400", "Sales outside the VAT act", "Salg utenfor avgiftsområdet", "revenue", "3000", false},
	{"3600", "Rental income", "Leieinntekter", "revenue", "3000", false},
	{"3700", "Discounts given", "Gitte rabatter", "revenue", "3000", false},
	{"3800", "Gains on disposals", "Gevinst ved salg av driftsmidler", "revenue", "3000", false},
	{"3900", "Other revenue", "Annen driftsinntekt", "revenue", "3000", false},
	{"3950", "Reminder fees", "Purregebyr", "revenue", "3000", false},

	{"4000", "Cost of goods sold", "Varekostnad", "expense", "", true},
	{"4100", "Cost of materials", "Materialkostnad", "expense", "4000", false},
	{"4300", "Purchase of goods", "Varekjøp", "expense", "4000", false},
	{"4400", "Freight on purchases", "Frakt ved varekjøp", "expense", "4000", false},
	{"4500", "Subcontractors", "Underleverandører", "expense", "4000", false},
	{"4600", "Customs and import duties", "Toll og innførselsavgifter", "expense", "4000", false},
	{"4900", "Change in inventory", "Beholdningsendring", "expense", "4000", false},

	{"5000", "Payroll expenses", "Lønnskostnader", "expense", "", true},
	{"5010", "Salaries", "Lønn", "expense", "5000", false},
	{"5020", "Overtime", "Overtid", "expense", "5000", false},
	{"5090", "Holiday pay", "Feriepenger", "expense", "5000", false},
	{"5400", "Employer's tax", "Arbeidsgiveravgift", "expense", "5000", false},
	{"5420", "Pension costs", "Pensjonskostnader", "expense", "5000", false},
	{"5900", "Other staff costs", "Andre personalkostnader", "expense", "5000", false},

	{"6000", "Operating expenses", "Driftskostnader", "expense", "", true},
	{"6010", "Depreciation", "Avskrivninger", "expense", "6000", false},
	{"6100", "Freight and shipping", "Frakt og transport", "expense", "6000", false},
	{"6200", "Fuel and energy", "Drivstoff", "expense", "6000", false},
	{"6300", "Rent", "Leie lokaler", "expense", "6000", false},
	{"6320", "Cleaning", "Renhold", "expense", "6000", false},
	{"6340", "Electricity", "Lys og varme", "expense", "6000", false},
	{"6400", "Equipment lease", "Leie maskiner og utstyr", "expense", "6000", false},
	{"6500", "Tools and small equipment", "Verktøy og småutstyr", "expense", "6000", false},
	{"6540", "Software subscriptions", "Programvare og abonnementer", "expense", "6000", false},
	{"6600", "Repairs and maintenance", "Reparasjon og vedlikehold", "expense", "6000", false},
	{"6700", "Accounting and audit", "Regnskap og revisjon", "expense", "6000", false},
	{"6720", "Consulting fees", "Honorar for konsulenter", "expense", "6000", false},
	{"6790", "Other external services", "Andre fremmede tjenester", "expense", "6000", false},
	{"6800", "Office supplies", "Kontorrekvisita", "expense", "6000", false},
	{"6860", "Meetings and courses", "Møter og kurs", "expense", "6000", false},
	{"6900", "Telephone and internet", "Telefon og internett", "expense", "6000", false},
	{"7000", "Vehicle costs", "Kjøretøykostnader", "expense", "6000", false},
	{"7140", "Travel", "Reisekostnader", "expense", "6000", false},
	{"7160", "Per diem and allowances", "Diett og godtgjørelser", "expense", "6000", false},
	{"7320", "Advertising", "Reklamekostnader", "expense", "6000", false},
	{"7350", "Representation", "Representasjon", "expense", "6000", false},
	{"7400", "Dues and subscriptions", "Kontingenter og gaver", "expense", "6000", false},
	{"7500", "Insurance", "Forsikringer", "expense", "6000", false},
	{"7745", "Rounding differences", "Øreavrunding", "expense", "6000", false},
	{"7770", "Bank and card fees", "Bank- og kortgebyrer", "expense", "6000", false},
	{"7790", "Other operating expenses", "Annen driftskostnad", "expense", "6000", false},
	{"7830", "Losses on receivables", "Tap på fordringer", "expense", "6000", false},

	{"8000", "Financial items", "Finansposter", "expense", "", true},
	{"8050", "Interest income", "Renteinntekter", "expense", "8000", false},
	{"8060", "Currency gain", "Valutagevinst", "expense", "8000", false},
	{"8150", "Interest expense", "Rentekostnader", "expense", "8000", false},
	{"8160", "Currency loss", "Valutatap", "expense", "8000", false},
	{"8300", "Income tax expense", "Skattekostnad", "expense", "8000", false},
	{"8320", "Deferred tax", "Endring i utsatt skatt", "expense", "8000", false},
}

// systemKeys names the accounts the server posts to (section 3.1 of the plan).
var systemKeys = [][2]string{
	{"ar", "1500"}, {"ap", "2400"}, {"bank", "1920"}, {"vat_settlement", "2740"}, {"fx_gain", "8060"},
	{"fx_loss", "8160"}, {"rounding", "7745"}, {"bad_debt", "7830"}, {"customer_advance", "2900"},
	{"bank_fees", "7770"}, {"reminder_income", "3950"}, {"suspense", "1999"},
}

type vatCodeRow struct {
	code, en, nb string
	rateBp       int
	direction    string
	account      string // code of the VAT account, empty for none
	reverse      string
	group        string
}

// vatCodes follow the Norwegian standard tax code list.
var vatCodes = []vatCodeRow{
	{"0", "No VAT", "Ingen mva", 0, "none", "", "", ""},
	{"3", "Output VAT 25 %", "Utgående mva 25 %", 2500, "output", "2700", "", "sales"},
	{"31", "Output VAT 15 %", "Utgående mva 15 %", 1500, "output", "2702", "", "sales"},
	{"33", "Output VAT 12 %", "Utgående mva 12 %", 1200, "output", "2703", "", "sales"},
	{"5", "Zero-rated domestic sales", "Omsetning med 0 % mva", 0, "output", "", "", "sales"},
	{"52", "Export of goods and services", "Eksport av varer og tjenester", 0, "output", "", "", "sales"},
	{"6", "Outside the VAT act", "Utenfor mva-loven", 0, "none", "", "", ""},
	{"1", "Input VAT 25 %", "Inngående mva 25 %", 2500, "input", "2710", "", "purchases"},
	{"11", "Input VAT 15 %", "Inngående mva 15 %", 1500, "input", "2712", "", "purchases"},
	{"13", "Input VAT 12 %", "Inngående mva 12 %", 1200, "input", "2713", "", "purchases"},
	{"7", "Input without right of deduction", "Inngående uten fradragsrett", 0, "input", "", "", "purchases"},
	{"81", "Import of goods, reverse charge 25 %", "Import av varer, omvendt avgiftsplikt 25 %", 2500, "reverse", "2710", "2720", "reverse"},
	{"86", "Services bought abroad, reverse charge 25 %", "Tjenester kjøpt fra utlandet, omvendt avgiftsplikt 25 %", 2500, "reverse", "2710", "2720", "reverse"},
}

func sqlText(s string) string { return "'" + strings.ReplaceAll(s, "'", "''") + "'" }

// defaultVatCode is the code a new line on the account starts with.
func defaultVatCode(a chartAccount) string {
	if a.header {
		return ""
	}
	switch a.code {
	case "3300":
		return "52"
	case "3400":
		return "6"
	case "3950", "3700", "3800", "6010", "7745", "7770", "7830":
		return ""
	}
	switch a.code[0] {
	case '3':
		return "3"
	case '4', '6', '7':
		return "1"
	}
	return ""
}

// foundationSQL is migration 7: columns, the chart, system keys, VAT codes, fiscal year,
// line additions and period balances (plan S8). Every reference-data insert is INSERT OR
// IGNORE and every backfill is an UPDATE or INSERT ... SELECT, so a database that already
// holds data is never reset.
func foundationSQL() string {
	var b strings.Builder
	b.WriteString(`
ALTER TABLE accounts ADD COLUMN name_nb TEXT NOT NULL DEFAULT '';
ALTER TABLE accounts ADD COLUMN vat_code TEXT NOT NULL DEFAULT '';
ALTER TABLE accounts ADD COLUMN system_key TEXT NOT NULL DEFAULT '';
`)
	for _, a := range chart {
		parent := "NULL"
		if a.parent != "" {
			parent = "(SELECT id FROM accounts WHERE code=" + sqlText(a.parent) + ")"
		}
		fmt.Fprintf(&b, "INSERT OR IGNORE INTO accounts(code,name,name_nb,kind,parent_id,postable,created_at) VALUES(%s,%s,%s,%s,%s,%d,strftime('%%Y-%%m-%%dT%%H:%%M:%%SZ','now'));\n",
			sqlText(a.code), sqlText(a.en), sqlText(a.nb), sqlText(a.kind), parent, boolInt(!a.header))
		fmt.Fprintf(&b, "UPDATE accounts SET name_nb=%s WHERE code=%s;\n", sqlText(a.nb), sqlText(a.code))
		if v := defaultVatCode(a); v != "" {
			fmt.Fprintf(&b, "UPDATE accounts SET vat_code=%s WHERE code=%s;\n", sqlText(v), sqlText(a.code))
		}
	}
	for _, k := range systemKeys {
		fmt.Fprintf(&b, "UPDATE accounts SET system_key=%s WHERE code=%s;\n", sqlText(k[0]), sqlText(k[1]))
	}
	b.WriteString(`
CREATE UNIQUE INDEX accounts_system_key ON accounts(system_key) WHERE system_key<>'';
CREATE TABLE vat_codes(
  code TEXT PRIMARY KEY, name TEXT NOT NULL, name_nb TEXT NOT NULL, rate_bp INTEGER NOT NULL,
  direction TEXT NOT NULL CHECK(direction IN ('output','input','reverse','none')),
  account_id INTEGER REFERENCES accounts(id), reverse_account_id INTEGER REFERENCES accounts(id),
  return_group TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1);
`)
	acc := func(code string) string {
		if code == "" {
			return "NULL"
		}
		return "(SELECT id FROM accounts WHERE code=" + sqlText(code) + ")"
	}
	for _, v := range vatCodes {
		fmt.Fprintf(&b, "INSERT OR IGNORE INTO vat_codes(code,name,name_nb,rate_bp,direction,account_id,reverse_account_id,return_group) VALUES(%s,%s,%s,%d,%s,%s,%s,%s);\n",
			sqlText(v.code), sqlText(v.en), sqlText(v.nb), v.rateBp, sqlText(v.direction), acc(v.account), acc(v.reverse), sqlText(v.group))
	}
	b.WriteString(`
ALTER TABLE periods ADD COLUMN fiscal_year INTEGER NOT NULL DEFAULT 0;
UPDATE periods SET fiscal_year = CAST(substr(start_date,1,4) AS INTEGER);
ALTER TABLE journal_lines ADD COLUMN entry_date TEXT NOT NULL DEFAULT '';
ALTER TABLE journal_lines ADD COLUMN vat_code TEXT NOT NULL DEFAULT '';
ALTER TABLE journal_lines ADD COLUMN vat_base INTEGER NOT NULL DEFAULT 0;
ALTER TABLE journal_lines ADD COLUMN generated INTEGER NOT NULL DEFAULT 0;
ALTER TABLE journal_lines ADD COLUMN customer_id INTEGER REFERENCES customers(id);
UPDATE journal_lines SET entry_date=(SELECT e.entry_date FROM journal_entries e WHERE e.id=journal_lines.entry_id);
UPDATE journal_lines SET customer_id=(
  SELECT CASE e.source
    WHEN 'invoice' THEN (SELECT i.customer_id FROM invoices i WHERE i.id=e.source_id)
    WHEN 'credit_note' THEN (SELECT i.customer_id FROM invoices i WHERE i.id=e.source_id)
    WHEN 'payment' THEN (SELECT i.customer_id FROM payments p JOIN invoices i ON i.id=p.invoice_id WHERE p.id=e.source_id)
  END FROM journal_entries e WHERE e.id=journal_lines.entry_id)
WHERE account_id=(SELECT id FROM accounts WHERE system_key='ar');
CREATE INDEX journal_lines_account_date ON journal_lines(account_id, entry_date, id);
CREATE INDEX journal_lines_vat ON journal_lines(vat_code, entry_date) WHERE vat_code<>'';
CREATE INDEX journal_lines_customer ON journal_lines(customer_id) WHERE customer_id IS NOT NULL;
CREATE TABLE period_balances(
  account_id INTEGER NOT NULL REFERENCES accounts(id), period_id INTEGER NOT NULL REFERENCES periods(id),
  debit INTEGER NOT NULL DEFAULT 0, credit INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(account_id, period_id));
CREATE INDEX period_balances_period ON period_balances(period_id);
INSERT INTO period_balances(account_id,period_id,debit,credit)
  SELECT l.account_id,e.period_id,SUM(l.base_debit),SUM(l.base_credit)
  FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id GROUP BY l.account_id,e.period_id;
`)
	return b.String()
}
