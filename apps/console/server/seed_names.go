package main

import (
	"math/rand/v2"
	"strings"
)

// Synthetic names for the seed. Nothing here belongs to a real person or company.
var firstNamesNO = []string{"Anders", "Silje", "Henrik", "Camilla", "Tobias", "Nora", "Lars", "Ingeborg", "Magnus", "Hanne", "Sigurd", "Maria", "Jonas", "Thea", "Eirik", "Marit", "Vegard", "Kristine", "Ola", "Randi", "Bjorn", "Live", "Trond", "Astrid", "Håkon", "Åse", "Øyvind", "Mari", "Kjetil", "Sofie"}
var lastNamesNO = []string{"Hansen", "Johansen", "Olsen", "Larsen", "Andersen", "Pedersen", "Nilsen", "Kristiansen", "Jensen", "Karlsen", "Johnsen", "Pettersen", "Eriksen", "Berg", "Haugen", "Hagen", "Johannessen", "Andreassen", "Jacobsen", "Dahl", "Jørgensen", "Henriksen", "Lund", "Halvorsen", "Sørensen", "Moen", "Gundersen", "Strand", "Solberg", "Bakken"}
var firstNamesSE = []string{"Erik", "Lars", "Karin", "Anna", "Johan", "Maria", "Gustav", "Elin", "Oskar", "Astrid", "Per", "Ingrid", "Mats", "Sofia", "Nils", "Emma"}
var lastNamesSE = []string{"Andersson", "Johansson", "Karlsson", "Nilsson", "Eriksson", "Larsson", "Olsson", "Persson", "Svensson", "Gustafsson", "Lindqvist", "Öberg", "Bergström", "Lindgren"}
var firstNamesEN = []string{"James", "Emily", "Oliver", "Charlotte", "Harry", "Amelia", "George", "Isla", "Jack", "Grace", "Thomas", "Hannah", "William", "Lucy"}
var lastNamesEN = []string{"Smith", "Jones", "Taylor", "Brown", "Wilson", "Davies", "Evans", "Thomas", "Roberts", "Walker", "Wright", "Green", "Hall", "Wood"}
var firstNamesDE = []string{"Lukas", "Anna", "Felix", "Lena", "Jonas", "Marie", "Paul", "Laura", "Maximilian", "Julia", "Stefan", "Katrin", "Jürgen", "Sabine"}
var lastNamesDE = []string{"Müller", "Schmidt", "Schneider", "Fischer", "Weber", "Meyer", "Wagner", "Becker", "Hoffmann", "Schäfer", "Koch", "Bauer", "Richter", "Klein", "Groß"}

var nameSets = [][2][]string{{firstNamesNO, lastNamesNO}, {firstNamesSE, lastNamesSE}, {firstNamesEN, lastNamesEN}, {firstNamesDE, lastNamesDE}}

// personName draws a name from one of the four lists (Norwegian most often).
func personName(rng *rand.Rand) (string, string) {
	set := nameSets[0]
	switch n := rng.IntN(10); {
	case n >= 8:
		set = nameSets[1+n-8]
	case n == 7:
		set = nameSets[3]
	}
	return set[0][rng.IntN(len(set[0]))], set[1][rng.IntN(len(set[1]))]
}

var companyPrefixes = []string{"Nordlys", "Fjord", "Vestkyst", "Bergen", "Oslo", "Stavanger", "Tromsø", "Trondheim", "Kystlinjen", "Fjellheim", "Polar", "Havbris", "Skogen", "Elvedal", "Granitt", "Blank", "Aurora", "Viking", "Midnatt", "Lyngen", "Hardanger", "Telemark", "Sunnmøre", "Nøtterøy", "Drammen", "Kristiansand", "Lofoten", "Svalbard", "Solsiden", "Bryggen", "Mjøsa", "Rondane", "Atlantic", "Baltic", "Alpine", "Harbour", "Summit", "Meridian", "Copper", "Lantern"}
var companyCores = []string{"Logistikk", "Energi", "Data", "Software", "Maritim", "Bygg", "Mat", "Reiser", "Kraft", "Media", "Finans", "Helse", "Tekstil", "Verksted", "Konsult", "Analyse", "Eiendom", "Industri", "Transport", "Fisk", "Skog", "Foto", "Bank", "Forsikring", "Utdanning", "Bioteknologi", "Robotikk", "Design", "Handel", "Systems"}
var companyEndings = []string{"", " Gruppen", " Nord", " Norge", " Partner", " Solutions", " Holding", " Service", " Teknikk", " Digital", " Labs", " International"}

var legalForm = map[string]string{"NO": "AS", "SE": "AB", "DK": "A/S", "DE": "GmbH", "GB": "Ltd", "US": "Inc", "NL": "BV", "FI": "Oy"}

var industries = []string{"Energy", "Logistics", "Retail", "Healthcare", "Finance", "Public sector", "Media", "Software", "Manufacturing", "Education", "Seafood", "Travel"}

var streets = []string{"Storgata", "Kirkeveien", "Strandgata", "Industriveien", "Fjordveien", "Parkveien", "Havnegata", "Skolegata", "Bryggeveien", "Nordre gate", "High Street", "Hauptstrasse", "Main Street"}

type cityInfo struct{ City, Zone string }

var citiesByCountry = map[string][]string{
	"NO": {"Oslo", "Bergen", "Trondheim", "Stavanger", "Tromsø", "Kristiansand", "Drammen", "Ålesund", "Bodø", "Hamar"},
	"SE": {"Stockholm", "Göteborg", "Malmö", "Uppsala"},
	"DK": {"København", "Aarhus", "Odense"},
	"DE": {"Berlin", "Hamburg", "München", "Köln"},
	"GB": {"London", "Manchester", "Edinburgh"},
	"US": {"Seattle", "Austin", "Boston"},
	"NL": {"Amsterdam", "Rotterdam", "Utrecht"},
	"FI": {"Helsinki", "Tampere", "Turku"},
}

var zoneByCountry = map[string]string{"NO": "Europe/Oslo", "SE": "Europe/Stockholm", "DK": "Europe/Copenhagen", "DE": "Europe/Berlin", "GB": "Europe/London", "US": "America/New_York", "NL": "Europe/Amsterdam", "FI": "Europe/Helsinki"}
var currencyByCountry = map[string]string{"NO": "NOK", "SE": "SEK", "DK": "DKK", "DE": "EUR", "GB": "GBP", "US": "USD", "NL": "EUR", "FI": "EUR"}

var tagPool = []string{"beta", "partner", "reseller", "nonprofit", "public-sector", "internal-test"}

var staffExtra = []struct{ Name, Email, Role string }{
	{"Silje Haugen", "silje@fjordbase.example", "support"},
	{"Henrik Moe", "henrik@fjordbase.example", "engineer"},
	{"Camilla Dahl", "camilla@fjordbase.example", "billing"},
	{"Tobias Strand", "tobias@fjordbase.example", "support"},
	{"Nora Vik", "nora@fjordbase.example", "viewer"},
	{"Anders Bakken", "anders@fjordbase.example", "engineer"},
	{"Lise Johansen", "lise@fjordbase.example", "admin"},
}

var folder = strings.NewReplacer("æ", "ae", "ø", "o", "å", "a", "Å", "A", "Ø", "O", "Æ", "AE",
	"ä", "a", "ö", "o", "ü", "u", "ß", "ss", "é", "e", "Ä", "A", "Ö", "O", "Ü", "U", " ", "-", "'", "")

// asciiLower makes the local part of an address from a name.
func asciiLower(s string) string { return strings.ToLower(folder.Replace(s)) }

// slugOf makes a slug from a company name: ascii, lower case, digits and hyphens only.
func slugOf(name string) string {
	s := asciiLower(name)
	var b strings.Builder
	dash := false
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
			dash = false
		} else if !dash && b.Len() > 0 {
			b.WriteByte('-')
			dash = true
		}
	}
	return strings.Trim(b.String(), "-")
}
