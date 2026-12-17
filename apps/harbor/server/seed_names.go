package main

import (
	"fmt"
	"strings"
)

// Name parts for the generated company. All names are synthetic; company names and addresses are
// Norwegian, the seed text is English.

var seriesNames = []string{"Fjord", "Nordic", "Alta", "Voss", "Lofoten", "Bris", "Skog", "Fjell", "Vik", "Sol"}
var finishNames = []struct{ Name, Code string }{{"oak", "OAK"}, {"white", "WHT"}, {"graphite", "GRA"}, {"birch", "BIR"}, {"black", "BLK"}}
var sizeNames = []struct{ Name, Code string }{{"120x60", "1206"}, {"140x70", "1407"}, {"160x80", "1608"}, {"180x90", "1809"}, {"standard", "STD"}, {"compact", "CMP"}}

// categoryTree: nine top categories, three middle ones each, two leaves each (90 rows with the
// tops). A leaf is "English|Norwegian|noun|SKU code|base price in NOK".
type categoryTop struct {
	EN, NB string
	Mids   []categoryMid
}
type categoryMid struct {
	EN, NB string
	Leaves []string
}

var categoryTree = []categoryTop{
	{"Workstations", "Arbeidsplasser", []categoryMid{
		{"Desks", "Skrivebord", []string{"Sit-stand desks|Hev-senk-bord|sit-stand desk|DSK|7900", "Fixed desks|Faste skrivebord|desk|DFX|3400"}},
		{"Chairs", "Stoler", []string{"Task chairs|Kontorstoler|task chair|CHR|3900", "Visitor chairs|Besøksstoler|visitor chair|CHV|1500"}},
		{"Pedestals", "Skuffeseksjoner", []string{"Mobile pedestals|Rullekontainere|mobile pedestal|PED|1700", "Desk drawers|Skuffer|desk drawer|DRW|900"}},
	}},
	{"Docks and hubs", "Dokker og huber", []categoryMid{
		{"Docking stations", "Dokkingstasjoner", []string{"USB-C docks|USB-C-dokker|USB-C dock|DCK|1900", "Thunderbolt docks|Thunderbolt-dokker|Thunderbolt dock|DTB|2900"}},
		{"Hubs", "Huber", []string{"USB hubs|USB-huber|USB hub|HUB|390", "Charging hubs|Ladehuber|charging hub|CHG|690"}},
		{"Cables", "Kabler", []string{"Display cables|Skjermkabler|display cable|CBD|290", "Power cables|Strømkabler|power cable|CBP|190"}},
	}},
	{"Screens", "Skjermer", []categoryMid{
		{"Monitors", "Monitorer", []string{"24 inch monitors|24-tommers monitorer|24 inch monitor|MON|2400", "27 inch monitors|27-tommers monitorer|27 inch monitor|MNL|3900"}},
		{"Monitor arms", "Skjermarmer", []string{"Single arms|Enkle armer|single monitor arm|ARM|890", "Dual arms|Doble armer|dual monitor arm|ARD|1590"}},
		{"Presentation", "Presentasjon", []string{"Wall displays|Veggskjermer|wall display|WDP|14900", "Mobile stands|Mobile stativ|mobile display stand|MDS|4900"}},
	}},
	{"Meeting rooms", "Møterom", []categoryMid{
		{"Tables", "Bord", []string{"Meeting tables|Møtebord|meeting table|MTB|8900", "Folding tables|Klappbord|folding table|FTB|2900"}},
		{"Seating", "Sittemøbler", []string{"Meeting chairs|Møtestoler|meeting chair|MCH|1900", "Stools|Krakker|stool|STL|790"}},
		{"Acoustics", "Akustikk", []string{"Wall panels|Veggpaneler|acoustic wall panel|APN|1400", "Ceiling baffles|Takabsorbenter|ceiling baffle|ABF|1900"}},
	}},
	{"Storage", "Oppbevaring", []categoryMid{
		{"Cabinets", "Skap", []string{"Filing cabinets|Arkivskap|filing cabinet|CAB|2900", "Lockers|Garderobeskap|locker|LCK|2400"}},
		{"Shelving", "Hyller", []string{"Open shelves|Åpne hyller|open shelf|SHL|1900", "Bookcases|Bokhyller|bookcase|BKC|2200"}},
		{"Boxes", "Esker", []string{"Archive boxes|Arkivbokser|archive box|BOX|90", "Crates|Kasser|crate|CRT|190"}},
	}},
	{"Lighting", "Belysning", []categoryMid{
		{"Desk lamps", "Skrivebordslamper", []string{"LED desk lamps|LED-bordlamper|LED desk lamp|LMP|690", "Clamp lamps|Klemmelamper|clamp lamp|LMC|590"}},
		{"Floor lamps", "Gulvlamper", []string{"Uplighters|Opplys|uplighter|UPL|1900", "Reading lamps|Leselamper|reading lamp|LRD|1400"}},
		{"Ceiling", "Tak", []string{"Panels|Paneler|ceiling light panel|CLP|1200", "Pendants|Pendler|pendant light|PND|1800"}},
	}},
	{"Reception", "Resepsjon", []categoryMid{
		{"Counters", "Skranker", []string{"Reception counters|Resepsjonsskranker|reception counter|RCN|14900", "Info stands|Infostativ|info stand|INF|2900"}},
		{"Lounge", "Lounge", []string{"Sofas|Sofaer|lounge sofa|SOF|9900", "Coffee tables|Salongbord|coffee table|CFT|1900"}},
		{"Signage", "Skilting", []string{"Door signs|Dørskilt|door sign|SGN|290", "Directories|Veivisere|directory board|DIR|1900"}},
	}},
	{"Safety", "Sikkerhet", []categoryMid{
		{"First aid", "Førstehjelp", []string{"First aid kits|Førstehjelpsskap|first aid kit|FAK|690", "Eye wash|Øyeskylling|eye wash station|EYW|490"}},
		{"Fire", "Brann", []string{"Extinguishers|Brannslokkere|fire extinguisher|FEX|590", "Fire blankets|Brannteppe|fire blanket|FBL|290"}},
		{"Ergonomics", "Ergonomi", []string{"Footrests|Fotstøtter|footrest|FTR|390", "Wrist supports|Håndleddsstøtter|wrist support|WRS|190"}},
	}},
	{"Services", "Tjenester", []categoryMid{
		{"Installation", "Montering", []string{"Desk installation|Monteringsbord|installation kit|INS|2900", "Room installation|Monteringsrom|room installation pack|INR|9900"}},
		{"Warranty", "Garanti", []string{"Extended warranty|Utvidet garanti|warranty pack|WAR|990", "Service plans|Serviceavtaler|service plan|SVC|2900"}},
		{"Training", "Opplæring", []string{"Ergonomics sessions|Ergonomikurs|ergonomics session|ERG|1900", "Onboarding packs|Introduksjonspakker|onboarding pack|ONB|490"}},
	}},
}

// A leaf of the tree with everything a product needs.
type categoryLeaf struct {
	ID, Path, NameEN, NameNB, Noun, Code string
	Base                                 int64
}

func categoryLeaves() []categoryLeaf {
	var out []categoryLeaf
	for ti, top := range categoryTree {
		for mi, mid := range top.Mids {
			for li, spec := range mid.Leaves {
				p := strings.Split(spec, "|")
				var base int64
				fmt.Sscanf(p[4], "%d", &base)
				out = append(out, categoryLeaf{ID: fmt.Sprintf("cat-%d-%d-%d", ti+1, mi+1, li+1), Path: top.EN + " / " + mid.EN + " / " + p[0], NameEN: p[0], NameNB: p[1], Noun: p[2], Code: p[3], Base: base})
			}
		}
	}
	return out
}

var namePrefix = []string{"Fjordbyen", "Nordlys", "Havnegata", "Bergens", "Lillestrøm", "Sørlandet", "Trollheim", "Skagerak", "Vestkant", "Østmarka", "Gudbrandsdal", "Hardanger", "Telemark", "Helgeland", "Namdal", "Romsdal", "Jæren", "Tyrifjord", "Mjøsa", "Vinterbro", "Kystgården", "Polar", "Midtbyen", "Elvekanten", "Solbakken", "Granlia", "Birkeland", "Strandsone", "Furuberget", "Lysefjord"}
var nameSuffix = []string{"Eiendom AS", "Kontor AS", "Bygg AS", "Regnskap AS", "Advokater DA", "Rådgivning AS", "Konsern AS", "Teknikk AS", "Helse AS", "Media AS", "Eiendomsutvikling AS", "Eiendomsforvaltning AS", "Fellesgoder AS", "Næringspark AS", "Logistikk AS", "Utvikling AS", "Holding AS", "Handel AS", "Service AS", "Partner AS"}
var publicSuffix = []string{"kommune", "videregående skole", "barneskole", "ungdomsskole", "bibliotek", "sykehjem", "fylkeskommune", "kulturhus"}
var cityNames = []string{"Oslo", "Bergen", "Trondheim", "Stavanger", "Drammen", "Kristiansand", "Tromsø", "Ålesund", "Fredrikstad", "Skien", "Bodø", "Hamar", "Lillehammer", "Moss", "Sandnes"}
var streetNames = []string{"Storgata", "Kirkeveien", "Strandgata", "Industriveien", "Fjordveien", "Skolegata", "Havnepromenaden", "Parkveien", "Nygata", "Verkstedveien"}
var warehouseNames = []struct{ Name, Region, City string }{{"Oslo central", "East", "Oslo"}, {"Bergen west", "West", "Bergen"}, {"Trondheim north", "Central", "Trondheim"}, {"Drammen", "East", "Drammen"}, {"Stavanger", "West", "Stavanger"}, {"Tromsø", "North", "Tromsø"}, {"Kristiansand", "South", "Kristiansand"}, {"Ålesund", "West", "Ålesund"}}
var supplierNames = []string{"Supplier North", "Supplier East", "Supplier West", "Nordvik Møbler", "Eikeland Industri", "Baltic Office Supply", "Hamar Stål og Tre", "Lund Elektronikk", "Rhein Büro GmbH", "Skåne Interiör", "Sunnmøre Trevare", "Dovre Lys", "Kjeller Kabel", "Tønsberg Plast", "Vestfold Tekstil", "Grenland Metall", "Oulu Furniture Oy", "Jutland Design", "Bratsberg Kontor"}
var contactNames = []string{"Ada Hansen", "Bjørn Berg", "Camilla Dahl", "Dag Nilsen", "Eva Lund", "Frode Moe", "Gro Haugen", "Henrik Strand", "Ida Solberg", "Jonas Aas"}
var siteNames = []string{"Head office", "Warehouse", "Branch", "Annex", "Floor", "Campus building", "Depot", "Clinic", "Studio", "Showroom", "Lab", "Library"}
var lostReasons = []string{"price", "delivery date", "chose competitor", "no decision"} // the reason codes of reject and decline (H14), "other" left out: it needs a text

// orgNumberFor gives a valid Norwegian organisation number (modulus 11) for an index.
func orgNumberFor(i int) string {
	weights := []int{3, 2, 7, 6, 5, 4, 3, 2}
	for n := 91000000 + i*7; ; n++ {
		digits := fmt.Sprintf("%08d", n)
		sum := 0
		for k, w := range weights {
			sum += int(digits[k]-'0') * w
		}
		check := 11 - sum%11
		if check == 11 {
			check = 0
		}
		if check < 10 {
			return fmt.Sprintf("%s%d", digits, check)
		}
	}
}

// ean13 completes a 12-digit body with its check digit.
func ean13(body string) string {
	sum := 0
	for i, c := range body {
		d := int(c - '0')
		if i%2 == 1 {
			d *= 3
		}
		sum += d
	}
	return fmt.Sprintf("%s%d", body, (10-sum%10)%10)
}
