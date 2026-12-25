package main

import "strings"

// Every numbered record is titled as the seeded ones are: its number, then whom or what it is for
// ("ORD-100001 · Beacon Offices"). A title never repeats the title of the record it grew out of.

const between = " · "

// addNumbered adds a record under the next number of its kind, which stands first in its title.
func (o Operation) addNumbered(kind, about, status, parent, customer, supplier string, data Object) (Record, error) {
	number, e := nextNumber(o.db, o.actor.Org, kind)
	if e != nil {
		return Record{}, e
	}
	data["number"] = number
	return o.add(kind, joined(number, about), status, parent, customer, supplier, data)
}

// The first word of a title that names no record: what the record is, in both languages.
var (
	titleAppointment = say("Appointment", "Avtale")
	titleChange      = say("Change", "Endring")
	titleCredit      = say("Credit", "Kreditnota")
	titleReceipt     = say("Receipt", "Mottak")
	titleSettlement  = say("Settlement", "Oppgjør")
	titleInvoice     = say("Invoice", "Faktura")
	titleInstall     = say("Install", "Monter")
	titleDelivery    = say("Delivery", "Levering")
	titleProject     = say("Installation", "Montering")
	titlePreparation = say("Preparation", "Forberedelse")
	titleSuggestion  = say("Suggestion", "Forslag")
	titleRecovery    = say("Recovery suggestion", "Forslag til gjenoppretting")
	titleRun         = say("Run", "Kjøring")
	titleLate        = say("Supplier delay", "Forsinket leverandør")
	titleBill        = say("Supplier invoice", "Leverandørfaktura")
)

// joined puts the parts that say something behind each other.
func joined(parts ...string) string {
	said := []string{}
	for _, p := range parts {
		if p = strings.TrimSpace(p); p != "" {
			said = append(said, p)
		}
	}
	return strings.Join(said, between)
}

// nameOf is the title of another record: the customer, supplier or product a new one is for.
func (o Operation) nameOf(id string) string { return titleOf(o.db, o.actor.Org, id, "") }

// aboutOf is a record's title without its own number.
func aboutOf(r Record) string {
	if m := titleNumber.FindString(r.Title); m != "" {
		return strings.TrimPrefix(strings.TrimPrefix(r.Title, m), between)
	}
	return r.Title
}

// siteName is what the customer calls a delivery site, or its id when the site is gone.
func siteName(db DB, org, customer, site string) string {
	if c, e := recordByID(db, org, customer); e == nil {
		for _, s := range objects(c.Data, "sites") {
			if str(s, "id") == site {
				return firstNonEmpty(str(s, "name"), site)
			}
		}
	}
	return site
}

func (o Operation) siteName(r Record, site string) string {
	return siteName(o.db, r.Org, r.Customer, site)
}
