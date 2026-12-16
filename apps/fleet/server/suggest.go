package main

import (
	"math"
	"sort"
)

// suggestRoutes of plan section 5.1: pure, deterministic. The unplanned orders are sorted by
// angle around the depot and filled into the free vehicles, largest first, until weight,
// volume, 16 stops or a hard violation stops the vehicle; every route gets the first driver
// with a fitting licence and a shift that day, and is ordered as `proposal` orders it.

const maxSuggestStops = 16

// suggestOrder is one unplanned order with what the grouping needs.
type suggestOrder struct {
	PlanStop
	Regional bool
}

// suggestDriver is a free driver with a shift on the day (minutes of the day).
type suggestDriver struct {
	PlanDriver
	ShiftStart, ShiftEnd int
}

type suggestInput struct {
	Day         string
	Rules       rules
	DepotCloses int
	Orders      []suggestOrder
	Vehicles    []PlanVehicle
	Drivers     []suggestDriver
}

type suggestRoute struct {
	Vehicle PlanVehicle
	Driver  *PlanDriver
	Stops   []PlanStop
}

type suggestLeft struct {
	Order  PlanStop
	Reason string // noVehicle, tooHeavy, noCooledVehicle, noTailLiftVehicle, noRegionalTruck, noRoom
}

type suggestResult struct {
	Routes []suggestRoute
	Left   []suggestLeft
}

func angleOf(p point) float64 { return math.Atan2(float64(p.Y), float64(p.X)) }

func suggestRoutes(in suggestInput) suggestResult {
	orders := append([]suggestOrder{}, in.Orders...)
	sort.SliceStable(orders, func(i, j int) bool {
		a, b := angleOf(orders[i].At), angleOf(orders[j].At)
		if a != b {
			return a < b
		}
		return orders[i].OrderID < orders[j].OrderID
	})
	vehicles := append([]PlanVehicle{}, in.Vehicles...)
	sort.SliceStable(vehicles, func(i, j int) bool {
		if vehicles[i].CapG != vehicles[j].CapG {
			return vehicles[i].CapG > vehicles[j].CapG
		}
		return vehicles[i].ID < vehicles[j].ID
	})
	used := map[int64]bool{}
	taken := map[int64]bool{}
	var out suggestResult
	for _, v := range vehicles {
		v := v
		drv := pickDriver(in, v, used)
		var driver *PlanDriver
		shiftStart, shiftEnd := -1, -1
		if drv != nil {
			d := drv.PlanDriver
			driver = &d
			shiftStart, shiftEnd = drv.ShiftStart, drv.ShiftEnd
		}
		var stops []PlanStop
		for _, o := range orders {
			if taken[o.OrderID] || len(stops) >= maxSuggestStops || o.Regional != v.Regulated {
				continue
			}
			if (o.Cooled && !v.Cooled) || (o.TailLift && !v.TailLift) {
				continue
			}
			try := append(append([]PlanStop{}, stops...), o.PlanStop)
			p := computeSchedule(PlanInput{Day: in.Day, Rules: in.Rules, DepartMin: -1, ShiftStart: shiftStart, ShiftEnd: shiftEnd,
				DepotCloses: in.DepotCloses, Vehicle: &v, Driver: driver, Stops: try})
			if p.Hard > 0 {
				continue
			}
			stops = try
			taken[o.OrderID] = true
		}
		if len(stops) == 0 {
			continue
		}
		if drv != nil {
			used[drv.ID] = true
		}
		pin := PlanInput{Day: in.Day, Rules: in.Rules, DepartMin: -1, ShiftStart: shiftStart, ShiftEnd: shiftEnd,
			DepotCloses: in.DepotCloses, Vehicle: &v, Driver: driver, Stops: stops}
		out.Routes = append(out.Routes, suggestRoute{Vehicle: v, Driver: driver, Stops: proposal(pin)})
	}
	for _, o := range orders {
		if !taken[o.OrderID] {
			out.Left = append(out.Left, suggestLeft{Order: o.PlanStop, Reason: leftReason(o, in.Vehicles)})
		}
	}
	return out
}

// pickDriver is the free driver with the lowest sufficient licence (so the heavy licences stay
// for the trucks), a cold-chain card when the vehicle is cooled, and a valid licence on the day.
func pickDriver(in suggestInput, v PlanVehicle, used map[int64]bool) *suggestDriver {
	var best *suggestDriver
	for i := range in.Drivers {
		d := &in.Drivers[i]
		if used[d.ID] || licenceRank(d.Licence) < licenceRank(v.MinLicence) || d.ExpiresOn < in.Day || (v.Cooled && !d.ColdChain) {
			continue
		}
		if best == nil || licenceRank(d.Licence) < licenceRank(best.Licence) {
			best = d
		}
	}
	return best
}

func leftReason(o suggestOrder, vehicles []PlanVehicle) string {
	if len(vehicles) == 0 {
		return "noVehicle"
	}
	regional, cooled, lift, heavy := false, false, false, false
	for _, v := range vehicles {
		if v.Regulated {
			regional = true
		}
		if v.Cooled {
			cooled = true
		}
		if v.TailLift {
			lift = true
		}
		if v.CapG >= o.WeightG && v.CapL >= o.VolumeL {
			heavy = true
		}
	}
	switch {
	case o.Regional && !regional:
		return "noRegionalTruck"
	case o.Cooled && !cooled:
		return "noCooledVehicle"
	case o.TailLift && !lift:
		return "noTailLiftVehicle"
	case !heavy:
		return "tooHeavy"
	}
	return "noRoom"
}
