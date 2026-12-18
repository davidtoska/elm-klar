package klar

import (
	"fmt"
	"math/rand/v2"
	"strings"
	"time"
	"unicode"
)

// Address is a postal address produced by Demo generators.
type Address struct {
	Street     string `json:"street"`
	PostalCode string `json:"postalCode"`
	City       string `json:"city"`
	Country    string `json:"country"`
}

// Demo generates 100% deterministic, realistic Norwegian and English SaaS seed
// data backed by math/rand/v2 PCG. Two Demo instances created with the same seed
// always emit identical sequences across runs and platforms.
type Demo struct {
	rng *rand.Rand
}

// NewDemo returns a deterministic Demo generator initialized from seed.
func NewDemo(seed int64) *Demo {
	s1 := uint64(seed)
	s2 := s1 ^ 0x9e3779b97f4a7c15
	return &Demo{rng: rand.New(rand.NewPCG(s1, s2))}
}

var (
	nbFirstNames = []string{
		"Ingrid", "Henrik", "Nora", "Oskar", "Astrid", "Magnus", "Sofie", "Jakob",
		"Maja", "Emil", "Hanna", "Sander", "Kari", "Jonas", "Sigrid", "Lars",
		"Frida", "Anders", "Thea", "Eirik", "Silje", "Kristian", "Linnea", "Tobias",
		"Vilde", "Mikkel", "Oda", "Håkon", "Tuva", "Øyvind",
	}
	nbLastNames = []string{
		"Hansen", "Johansen", "Olsen", "Larsen", "Andersen", "Pedersen", "Nilsen", "Kristiansen",
		"Jensen", "Karlsen", "Johnsen", "Pettersen", "Eriksen", "Berg", "Haugen", "Hagen",
		"Johannessen", "Andreassen", "Jacobsen", "Dahl", "Jørgensen", "Halvorsen", "Lund", "Solberg",
		"Bakken", "Moen", "Strand", "Sørensen", "Nygård", "Løvlie",
	}
	enFirstNames = []string{
		"Clara", "Arthur", "Eleanor", "Oliver", "Hannah", "James", "Grace", "Henry",
		"Alice", "Thomas", "Charlotte", "Samuel", "Lucy", "Daniel", "Emily", "Edward",
		"Sophia", "George", "Amelia", "Benjamin", "Rachel", "Nathan", "Laura", "Owen",
		"Martha", "Peter", "Beatrice", "Simon", "Naomi", "David",
	}
	enLastNames = []string{
		"Smith", "Jones", "Taylor", "Brown", "Williams", "Wilson", "Johnson", "Davies",
		"Robinson", "Wright", "Thompson", "Evans", "Walker", "White", "Roberts", "Green",
		"Hall", "Wood", "Jackson", "Clarke", "Patel", "Turner", "Cooper", "Ward",
		"Morris", "Mitchell", "Carter", "Bennett", "Parker", "Hughes",
	}
	nbCompanyPrefix = []string{
		"Nordlys", "Fjord", "Vestkyst", "Skog", "Berg", "Solberg", "Kyst", "Hav",
		"Midtnorsk", "Polar", "Viken", "Brevik", "Lyse", "Sogne", "Trønder", "Romsdal",
	}
	nbCompanySector = []string{
		"Logistikk", "Teknisk", "Bygg", "Energi", "Systemer", "Handel", "Rådgivning",
		"Industri", "Maritim", "Data", "Mekanikk", "Transport", "Finans", "Service",
	}
	nbCompanySuffix = []string{"AS", "AS", "AS", "Norge AS", "Gruppen AS", "ASA"}

	enCompanyPrefix = []string{
		"Northstar", "Harbor", "Summit", "Clearwater", "Redwood", "Beacon", "Crest", "Meridian",
		"Alder", "Bridge", "Vanguard", "Silverline", "Oakridge", "Keystone", "Atlas", "Cobalt",
	}
	enCompanySector = []string{
		"Logistics", "Systems", "Engineering", "Energy", "Advisory", "Industries", "Analytics",
		"Supply", "Cloud", "Operations", "Trading", "Manufacturing", "Financial", "Solutions",
	}
	enCompanySuffix = []string{"Ltd", "Inc", "Group", "Partners", "Corp", "PLC"}

	nbStreets = []string{
		"Storgata", "Karl Johans gate", "Dronningens gate", "Kongens gate", "Torggata",
		"Bogstadveien", "Bryggen", "Munkegata", "Kirkegata", "Strandgata", "Nygårdsgaten",
		"Parkveien", "Fjordveien", "Industriveien", "Havnegata", "Skolegata",
	}
	nbCities = []struct {
		postal string
		city   string
	}{
		{"0150", "Oslo"},
		{"0250", "Oslo"},
		{"5003", "Bergen"},
		{"5020", "Bergen"},
		{"7010", "Trondheim"},
		{"7030", "Trondheim"},
		{"4006", "Stavanger"},
		{"9008", "Tromsø"},
		{"3015", "Drammen"},
		{"4611", "Kristiansand"},
		{"6002", "Ålesund"},
		{"8006", "Bodø"},
		{"1607", "Fredrikstad"},
	}

	enStreets = []string{
		"High Street", "Station Road", "King Street", "Queen Street", "Church Lane",
		"Victoria Road", "Market Square", "Park Avenue", "Mill Lane", "London Road",
		"Bridge Street", "Harbour Way", "Oxford Road", "Castle Street",
	}
	enCities = []struct {
		postal string
		city   string
	}{
		{"EC2A 4BX", "London"},
		{"SW1A 2AA", "London"},
		{"M1 1AE", "Manchester"},
		{"BS1 4DJ", "Bristol"},
		{"EH1 1YZ", "Edinburgh"},
		{"LS1 4AP", "Leeds"},
		{"B1 1BB", "Birmingham"},
		{"OX1 1DP", "Oxford"},
		{"CB2 1TN", "Cambridge"},
	}
)

func isNorwegianLang(lang string) bool {
	l := strings.ToLower(strings.TrimSpace(lang))
	return strings.HasPrefix(l, "nb") || strings.HasPrefix(l, "no") || strings.HasPrefix(l, "nn")
}

// PersonName returns a realistic full name in Norwegian ("nb", "no", "nn") or English.
func (d *Demo) PersonName(lang string) string {
	if isNorwegianLang(lang) {
		return Pick(d, nbFirstNames) + " " + Pick(d, nbLastNames)
	}
	return Pick(d, enFirstNames) + " " + Pick(d, enLastNames)
}

// Email builds a lowercase ASCII email address from a person or company name
// and domain (defaulting to "example.com" if domain is empty).
func (d *Demo) Email(name, domain string) string {
	domain = strings.ToLower(strings.TrimSpace(domain))
	if domain == "" {
		domain = "example.com"
	}
	replacer := strings.NewReplacer(
		"æ", "ae", "Æ", "ae",
		"ø", "o", "Ø", "o",
		"å", "a", "Å", "a",
		"é", "e", "É", "e",
		"è", "e", "È", "e",
		"ü", "u", "Ü", "u",
		"ö", "o", "Ö", "o",
		"ä", "a", "Ä", "a",
	)
	normalized := strings.ToLower(replacer.Replace(name))
	var b strings.Builder
	lastDot := true
	for _, r := range normalized {
		switch {
		case (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9'):
			b.WriteRune(r)
			lastDot = false
		case unicode.IsSpace(r) || r == '.' || r == '-' || r == '_':
			if !lastDot {
				b.WriteByte('.')
				lastDot = true
			}
		}
	}
	local := strings.Trim(b.String(), ".")
	if local == "" {
		local = "user"
	}
	return local + "@" + domain
}

// CompanyName returns a realistic Norwegian or English business name.
func (d *Demo) CompanyName(lang string) string {
	if isNorwegianLang(lang) {
		return Pick(d, nbCompanyPrefix) + " " + Pick(d, nbCompanySector) + " " + Pick(d, nbCompanySuffix)
	}
	return Pick(d, enCompanyPrefix) + " " + Pick(d, enCompanySector) + " " + Pick(d, enCompanySuffix)
}

// NorwegianAddress returns a realistic Norwegian street address, postal code, and city.
func (d *Demo) NorwegianAddress() Address {
	loc := Pick(d, nbCities)
	num := 1 + d.rng.IntN(140)
	return Address{
		Street:     fmt.Sprintf("%s %d", Pick(d, nbStreets), num),
		PostalCode: loc.postal,
		City:       loc.city,
		Country:    "NO",
	}
}

// EnglishAddress returns a realistic UK street address, postcode, and city.
func (d *Demo) EnglishAddress() Address {
	loc := Pick(d, enCities)
	num := 1 + d.rng.IntN(180)
	return Address{
		Street:     fmt.Sprintf("%d %s", num, Pick(d, enStreets)),
		PostalCode: loc.postal,
		City:       loc.city,
		Country:    "GB",
	}
}

// Phone returns a realistic Norwegian or UK mobile phone number.
func (d *Demo) Phone(lang string) string {
	if isNorwegianLang(lang) {
		lead := 4
		if d.rng.IntN(2) == 1 {
			lead = 9
		}
		return fmt.Sprintf("+47 %d%02d %02d %03d", lead, d.rng.IntN(100), d.rng.IntN(100), d.rng.IntN(1000))
	}
	return fmt.Sprintf("+44 7%03d %06d", d.rng.IntN(1000), d.rng.IntN(1000000))
}

// Money returns a deterministic Money value in [minMinor, maxMinor] with the
// uppercased ISO currency code (defaulting to "NOK").
func (d *Demo) Money(minMinor, maxMinor int64, currency string) Money {
	currency = strings.ToUpper(strings.TrimSpace(currency))
	if currency == "" {
		currency = "NOK"
	}
	if maxMinor <= minMinor {
		return Money{Amount: minMinor, Currency: currency}
	}
	span := uint64(maxMinor-minMinor) + 1
	amount := minMinor + int64(d.rng.Uint64N(span))
	return Money{Amount: amount, Currency: currency}
}

// TimeBetween returns a deterministic UTC timestamp between start and end
// (inclusive). If end is not after start, start.UTC() is returned.
func (d *Demo) TimeBetween(start, end time.Time) time.Time {
	s := start.UTC()
	e := end.UTC()
	if !e.After(s) {
		return s
	}
	diff := e.Sub(s)
	offset := time.Duration(d.rng.Int64N(int64(diff) + 1))
	return s.Add(offset).Truncate(time.Second)
}

// Pick returns a deterministic element from items, or the zero value if items is empty.
func Pick[T any](d *Demo, items []T) T {
	if len(items) == 0 {
		var zero T
		return zero
	}
	return items[d.rng.IntN(len(items))]
}

// Chance returns true approximately pct percent of the time (0..100).
func (d *Demo) Chance(pct int) bool {
	if pct <= 0 {
		return false
	}
	if pct >= 100 {
		return true
	}
	return d.rng.IntN(100) < pct
}
