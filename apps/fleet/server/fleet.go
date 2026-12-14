package main

import (
	"database/sql"
	"strings"
)

var vehicleKinds = []string{"cargo_bike", "van", "electric_van", "box_truck", "truck", "reefer_van", "reefer_truck"}
var vehicleStatuses = []string{"in_service", "workshop", "retired"}

type vehicle struct {
	ID         int64   `json:"id"`
	Plate      string  `json:"plate"`
	DepotID    int64   `json:"depotId"`
	DepotName  string  `json:"depotName"`
	Kind       string  `json:"kind"`
	Model      string  `json:"model"`
	CapacityG  int     `json:"capacityG"`
	CapacityL  int     `json:"capacityL"`
	MinLicence string  `json:"minLicence"`
	Cooled     bool    `json:"cooled"`
	Regulated  bool    `json:"regulated"`
	RangeKm    *int    `json:"rangeKm"`
	TailLift   bool    `json:"tailLift"`
	Status     string  `json:"status"`
	OdometerKm int     `json:"odometerKm"`
	NextDueOn  *string `json:"nextDueOn"`
	Version    int     `json:"version"`
	UpdatedAt  int64   `json:"updatedAt"`
}

const vehicleColumns = `v.id,v.plate,v.depot_id,d.name,v.kind,v.model,v.capacity_g,v.capacity_l,v.min_licence,v.cooled,v.regulated,v.range_km,v.tail_lift,
	v.status,v.odometer_km,(SELECT MIN(p.next_due_on) FROM maintenance_plans p WHERE p.vehicle_id=v.id AND p.active=1),v.version,v.updated_at`
const vehicleFrom = `vehicles v JOIN depots d ON d.id=v.depot_id`

var vehicleSorts = map[string]string{
	"plate": "v.plate", "depot": "d.name", "kind": "v.kind", "capacity": "v.capacity_g", "status": "v.status",
	"odometer": "v.odometer_km", "id": "v.id",
}

func scanVehicle(row scanner) (vehicle, error) {
	var v vehicle
	var rng sql.NullInt64
	var due sql.NullString
	var updated string
	err := row.Scan(&v.ID, &v.Plate, &v.DepotID, &v.DepotName, &v.Kind, &v.Model, &v.CapacityG, &v.CapacityL, &v.MinLicence, &v.Cooled, &v.Regulated,
		&rng, &v.TailLift, &v.Status, &v.OdometerKm, &due, &v.Version, &updated)
	if rng.Valid {
		n := int(rng.Int64)
		v.RangeKm = &n
	}
	if due.Valid {
		v.NextDueOn = &due.String
	}
	v.UpdatedAt = millis(updated)
	return v, err
}

func (s *Server) vehicleList(c *Ctx) (any, error) {
	l := &listSpec{columns: vehicleColumns, from: vehicleFrom, pk: "v.id", sorts: vehicleSorts, defaultSort: "plate", defaultDir: "asc"}
	v := c.r.URL.Query()
	l.like(strings.TrimSpace(v.Get("q")), "v.plate", "v.model")
	if err := c.enumFilter(l, "status", "v.status", vehicleStatuses); err != nil {
		return nil, err
	}
	if err := c.enumFilter(l, "kind", "v.kind", vehicleKinds); err != nil {
		return nil, err
	}
	if err := c.idFilter(l, "depot", "v.depot_id"); err != nil {
		return nil, err
	}
	if v.Get("serviceDue") == "1" {
		l.and(`v.status<>'retired' AND EXISTS(SELECT 1 FROM maintenance_plans p WHERE p.vehicle_id=v.id AND p.active=1 AND p.next_due_on<=?)`, addDays(s.today(), 14))
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanVehicle(rows) })
}
