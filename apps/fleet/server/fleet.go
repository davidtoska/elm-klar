package main

import (
	"database/sql"
	"strings"
)

var vehicleKinds = []string{"van", "truck", "refrigerated", "cargo-bike"}
var vehicleStatuses = []string{"available", "maintenance", "retired"}
var maintenanceKinds = []string{"service", "inspection", "repair", "tires"}

type vehicle struct {
	ID            int64  `json:"id"`
	Plate         string `json:"plate"`
	DepotID       int64  `json:"depotId"`
	DepotName     string `json:"depotName"`
	Kind          string `json:"kind"`
	CapacityKg    int    `json:"capacityKg"`
	Status        string `json:"status"`
	OdometerKm    int    `json:"odometerKm"`
	NextServiceOn string `json:"nextServiceOn"`
	Version       int    `json:"version"`
	UpdatedAt     string `json:"updatedAt"`
}

const vehicleColumns = `v.id,v.plate,v.depot_id,d.name,v.kind,v.capacity_kg,v.status,v.odometer_km,v.next_service_on,v.version,v.updated_at`
const vehicleFrom = `vehicles v JOIN depots d ON d.id=v.depot_id`

var vehicleSorts = map[string]string{
	"plate": "v.plate", "depot": "d.name", "kind": "v.kind", "capacity": "v.capacity_kg", "status": "v.status",
	"odometer": "v.odometer_km", "service": "v.next_service_on", "id": "v.id",
}

func scanVehicle(row scanner) (vehicle, error) {
	var v vehicle
	err := row.Scan(&v.ID, &v.Plate, &v.DepotID, &v.DepotName, &v.Kind, &v.CapacityKg, &v.Status, &v.OdometerKm, &v.NextServiceOn, &v.Version, &v.UpdatedAt)
	return v, err
}

func (s *Server) vehicleList(c *Ctx) (any, error) {
	l := &listSpec{columns: vehicleColumns, from: vehicleFrom, pk: "v.id", sorts: vehicleSorts, defaultSort: "plate", defaultDir: "asc"}
	v := c.r.URL.Query()
	l.like(strings.TrimSpace(v.Get("q")), "v.plate")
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
		l.and("v.status<>'retired' AND v.next_service_on<=?", s.now().UTC().AddDate(0, 0, 14).Format("2006-01-02"))
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanVehicle(rows) })
}
