package main

import (
	"fmt"
	"math"
)

type areaSeed struct {
	code, name, kind, from, to string
	cx, cy, radius             int
	residential                bool
	small                      bool // part of the small seed
}

type depotSeed struct {
	code, name, city string
	bays             int
	areas            []areaSeed
	postalBase       int // for generated areas
	urban, regional  int // generated areas of the other depots
}

var depotSeeds = []depotSeed{
	{code: "OSL", name: "Oslo Central", city: "Oslo", bays: 3, areas: []areaSeed{
		{"OSL-S", "Oslo sentrum", "urban", "0150", "0299", 0, 2200, 2000, false, true},
		{"OSL-V", "Oslo vest", "urban", "0300", "0599", -5000, 3000, 3500, true, true},
		{"OSL-O", "Oslo øst", "urban", "0600", "0899", 6000, 3500, 4000, true, true},
		{"OSL-N", "Oslo nord", "urban", "0900", "1299", 1000, 8000, 4000, true, true},
		{"OSL-L", "Lillestrøm", "regional", "2000", "2099", 14000, 12000, 4000, true, false},
		{"OSL-D", "Drammen", "regional", "3000", "3099", -30000, -20000, 5000, true, false},
	}},
	{code: "BGO", name: "Bergen Harbour", city: "Bergen", bays: 2, areas: []areaSeed{
		{"BGO-S", "Bergen sentrum", "urban", "5003", "5099", 0, 1500, 1500, false, true},
		{"BGO-Z", "Bergen sør", "urban", "5100", "5199", -2000, -6000, 3500, true, true},
		{"BGO-F", "Fana", "urban", "5200", "5299", -6000, -2500, 3000, true, false},
		{"BGO-N", "Bergen nord", "urban", "5300", "5399", 2000, 7000, 3500, true, false},
		{"BGO-A", "Åsane", "urban", "5400", "5499", 6000, 5000, 3000, true, false},
		{"BGO-V", "Voss", "regional", "5700", "5799", 70000, 20000, 6000, true, true},
	}},
	{code: "TRD", name: "Trondheim North", city: "Trondheim", bays: 2, postalBase: 7000, urban: 5, regional: 2},
	{code: "SVG", name: "Stavanger West", city: "Stavanger", bays: 3, postalBase: 4000, urban: 5, regional: 1},
	{code: "KRS", name: "Kristiansand South", city: "Kristiansand", bays: 2, postalBase: 4600, urban: 5, regional: 1},
	{code: "TOS", name: "Tromsø Arctic", city: "Tromsø", bays: 2, postalBase: 9000, urban: 6, regional: 2},
}

var urbanNames = []string{"sentrum", "nord", "sør", "vest", "øst", "havn"}
var regionalNames = []string{"Indre", "Ytre"}

type sArea struct {
	id               int64
	code, name, kind string
	from, to         int
	cx, cy, radius   int
	residential      bool
}

type sDepot struct {
	idx   int
	id    int64
	code  string
	city  string
	areas []*sArea
}

func (d *sDepot) regional() *sArea {
	for _, a := range d.areas {
		if a.kind == "regional" {
			return a
		}
	}
	return nil
}

func (d *sDepot) urbanAreas() []*sArea {
	var out []*sArea
	for _, a := range d.areas {
		if a.kind == "urban" {
			out = append(out, a)
		}
	}
	return out
}

type sDriver struct {
	id    int64
	depot int
	rank  int // licence rank: B 0, C1 1, C 2, CE 3
	cold  bool
	name  string
}

type sVehicle struct {
	id                      int64
	depot                   int
	kind                    string
	capG, capL              int
	cooled, tailLift, regul bool
	rank                    int
	fixed                   bool
}

var licenceNames = []string{"B", "C1", "C", "CE"}

type kindSpec struct {
	model               string
	capG, capL          int
	licence             int
	cooled, regul, tail bool
	rangeMin, rangeMax  int
	kmMinor, dayMinor   int
}

var kindSpecs = map[string]kindSpec{
	"cargo_bike":   {"Urban cargo bike", 120000, 400, 0, false, false, false, 0, 0, 90, 20000},
	"van":          {"Panel van 3.0 t", 1100000, 9000, 0, false, false, false, 0, 0, 520, 85000},
	"electric_van": {"Electric van 3.1 t", 800000, 6500, 0, false, false, false, 180, 260, 310, 90000},
	"box_truck":    {"Box truck 7.5 t", 4500000, 28000, 1, false, true, true, 0, 0, 800, 130000},
	"truck":        {"Truck 12 t", 9000000, 45000, 2, false, true, true, 0, 0, 1100, 180000},
	"reefer_van":   {"Reefer van 3.5 t", 900000, 6000, 0, true, false, false, 0, 0, 640, 110000},
	"reefer_truck": {"Reefer truck 12 t", 5000000, 25000, 2, true, true, true, 0, 0, 1250, 210000},
}

var vehicleBase = []string{"electric_van", "reefer_truck", "reefer_truck", "van", "truck"}
var vehicleOSL = []string{"electric_van", "electric_van", "truck", "reefer_truck", "reefer_van", "van"}
var vehicleExtra = []string{"van", "van", "box_truck", "van", "reefer_van", "electric_van", "van", "truck", "cargo_bike"}

var firstNames = []string{"Ola", "Kari", "Nils", "Ingrid", "Lars", "Mona", "Erik", "Silje", "Per", "Anne", "Jonas", "Hanne", "Tor", "Maja", "Even", "Ida", "Bjørn", "Sara", "Knut", "Lise", "Anders", "Tuva", "Ruben", "Elin", "Åse", "Øyvind", "Mohammed", "Anna", "Piotr", "Sofia"}
var lastNames = []string{"Hansen", "Johansen", "Olsen", "Larsen", "Andersen", "Pedersen", "Nilsen", "Kristiansen", "Jensen", "Karlsen", "Johnsen", "Pettersen", "Eriksen", "Berg", "Haugen", "Hagen", "Moen", "Lund", "Solberg", "Dahl", "Bakken", "Øien", "Nowak", "Haddad"}

// seedFleet writes depots, areas, drivers, vehicles and shifts' inputs (shifts are written with
// the routes they belong to, in seedHistory).
func (sd *seeder) seedFleet() {
	n := sd.spec.depots
	for i := 0; i < n; i++ {
		ds := depotSeeds[i]
		d := &sDepot{idx: i, code: ds.code, city: ds.city}
		d.id = sd.exec(`INSERT INTO depots(code,name,city,opens_min,closes_min,cutoff_min,loading_bays,created_at,updated_at) VALUES(?,?,?,300,1320,900,?,?,?)`,
			ds.code, ds.name, ds.city, ds.bays, sd.created, sd.created)
		as := ds.areas
		if as == nil { // generated areas of the other depots
			for u := 0; u < ds.urban; u++ {
				ang := float64(u) * 2 * math.Pi / float64(ds.urban)
				as = append(as, areaSeed{fmt.Sprintf("%s-%d", ds.code, u+1), ds.city + " " + urbanNames[u%len(urbanNames)], "urban",
					fmt.Sprintf("%04d", ds.postalBase+u*20), fmt.Sprintf("%04d", ds.postalBase+u*20+19),
					int(math.Cos(ang) * float64(2000+400*u)), int(math.Sin(ang) * float64(2000+400*u)), 2500, u%2 == 1, false})
			}
			for r := 0; r < ds.regional; r++ {
				as = append(as, areaSeed{fmt.Sprintf("%s-R%d", ds.code, r+1), regionalNames[r%2] + " " + ds.city, "regional",
					fmt.Sprintf("%04d", ds.postalBase+300+r*20), fmt.Sprintf("%04d", ds.postalBase+300+r*20+19),
					25000 + 20000*r, 12000 - 15000*r, 5000, true, false})
			}
		}
		for _, a := range as {
			if n == 2 && !a.small {
				continue
			}
			sa := &sArea{code: a.code, name: a.name, kind: a.kind, cx: a.cx, cy: a.cy, radius: a.radius, residential: a.residential}
			fmt.Sscanf(a.from, "%d", &sa.from)
			fmt.Sscanf(a.to, "%d", &sa.to)
			sa.id = sd.exec(`INSERT INTO areas(depot_id,code,name,kind,postal_from,postal_to,cx_m,cy_m,radius_m,residential,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`,
				d.id, a.code, a.name, a.kind, a.from, a.to, a.cx, a.cy, a.radius, b2i(a.residential), sd.created, sd.created)
			d.areas = append(d.areas, sa)
		}
		sd.depots = append(sd.depots, d)
	}
	for i, d := range sd.depots {
		sd.seedDrivers(i, d)
	}
	for i, d := range sd.depots {
		sd.seedVehicles(i, d)
	}
}

func b2i(b bool) int {
	if b {
		return 1
	}
	return 0
}

func (sd *seeder) seedDrivers(i int, d *sDepot) {
	fixed := []struct {
		name string
		rank int
	}{{"Ola Hansen", 1}, {"Kari Olsen", 1}, {"Jonas Lie", 2}, {"Silje Dahl", 2}}
	cycle := []int{2, 1, 0, 3}
	for j := 0; j < sd.spec.drivers[i]; j++ {
		name, rank, cold := "", cycle[j%4], j%2 == 0
		if i == 0 && j < len(fixed) {
			name, rank, cold = fixed[j].name, fixed[j].rank, true
		} else {
			name = sd.rng.pick(firstNames) + " " + sd.rng.pick(lastNames)
		}
		id := int64(len(sd.drivers) + 1)
		expires := addDays(sd.today, 200+sd.rng.IntN(1300))
		if id == 9 {
			expires = addDays(sd.today, 5) // the edge case of the README: a licence about to expire
		}
		active := 1
		if sd.spec.name == "full" && j > 4 && sd.rng.chance(3) {
			active = 0
		}
		got := sd.exec(`INSERT INTO drivers(employee_no,name,phone,depot_id,licence,licence_expires_on,cold_chain,contract_min_week,hourly_minor,active,created_at,updated_at)
			VALUES(?,?,?,?,?,?,?,2250,?,?,?,?)`, fmt.Sprint(1000+id), name, fmt.Sprintf("+47 9%07d", sd.rng.IntN(10000000)), d.id,
			licenceNames[rank], expires, b2i(cold), 21000+100*sd.rng.IntN(80), active, sd.created, sd.created)
		sd.drivers = append(sd.drivers, &sDriver{id: got, depot: i, rank: rank, cold: cold, name: name})
	}
}

func (sd *seeder) seedVehicles(i int, d *sDepot) {
	list := vehicleBase
	if i == 0 {
		list = vehicleOSL
	}
	letters := "ABCDEFHJKLNPRSTUVXZ"
	for j := 0; j < sd.spec.vehicles[i]; j++ {
		kind := ""
		if j < len(list) {
			kind = list[j]
		} else {
			kind = vehicleExtra[(j-len(list))%len(vehicleExtra)]
		}
		if j >= sd.spec.vehicles[i] {
			break
		}
		plate := fmt.Sprintf("%c%c %05d", letters[sd.rng.IntN(len(letters))], letters[sd.rng.IntN(len(letters))], 30000+len(sd.vehicles)*37+sd.rng.IntN(30))
		fixed := false
		if i == 0 && j == 0 {
			plate, fixed = "EL 10001", true
		} else if i == 0 && j == 1 {
			plate, fixed = "EL 10002", true
		} else if i == 0 && j == 2 {
			plate, fixed = "TR 20001", true
		}
		ks := kindSpecs[kind]
		var rangeKm any
		if ks.rangeMax > 0 {
			rangeKm = sd.rng.between(ks.rangeMin, ks.rangeMax)
			if plate == "EL 10002" {
				rangeKm = 200
			}
		}
		odometer := 8000 + sd.rng.IntN(240000)
		id := sd.exec(`INSERT INTO vehicles(plate,depot_id,kind,model,capacity_g,capacity_l,min_licence,cooled,regulated,range_km,tail_lift,status,odometer_km,km_minor,day_minor,registered_on,created_at,updated_at)
			VALUES(?,?,?,?,?,?,?,?,?,?,?,'in_service',?,?,?,?,?,?)`, plate, d.id, kind, ks.model, ks.capG, ks.capL, licenceNames[ks.licence],
			b2i(ks.cooled), b2i(ks.regul), rangeKm, b2i(ks.tail), odometer, ks.kmMinor, ks.dayMinor, addDays(sd.today, -400-sd.rng.IntN(1800)), sd.created, sd.created)
		sd.vehicles = append(sd.vehicles, &sVehicle{id: id, depot: i, kind: kind, capG: ks.capG, capL: ks.capL, cooled: ks.cooled,
			tailLift: ks.tail, regul: ks.regul, rank: ks.licence, fixed: fixed})
	}
}
