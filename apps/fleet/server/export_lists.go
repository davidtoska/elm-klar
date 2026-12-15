package main

import (
	"fmt"
	"strconv"
)

// streamed is the result of a handler that has already written its own answer (a CSV file):
// respond writes nothing more.
type streamed struct{}

const exportPageSize = 200

// exportList writes the whole answer of a list, as the list handler would filter, search and
// sort it, without paging, as CSV (COMMON 1.18). The first page is read before anything is
// written, so a bad filter is still a 422 Problem and not a half file. Rows past maxCSVRows
// are cut and the file says so.
func (c *Ctx) exportList(list string, header []string, fetch func() (any, error), cells func(any) []string) (any, error) {
	var out *csvOut
	for page := 1; ; page++ {
		q := c.r.URL.Query()
		q.Set("page", strconv.Itoa(page))
		q.Set("pageSize", strconv.Itoa(exportPageSize))
		c.r.URL.RawQuery = q.Encode()
		result, err := fetch()
		if err != nil {
			return nil, err
		}
		p, ok := result.(*Page)
		if !ok {
			return nil, fmt.Errorf("export of %s: unexpected list result", list)
		}
		if out == nil {
			out = c.csvStart(list, header)
		}
		items, _ := p.Items.([]any)
		for _, item := range items {
			if !out.row(cells(item)...) {
				out.finish()
				return streamed{}, nil
			}
		}
		if page*exportPageSize >= p.Total || len(items) == 0 {
			break
		}
	}
	out.finish()
	return streamed{}, nil
}

func clockText(minutes int) string { return fmt.Sprintf("%02d:%02d", minutes/60, minutes%60) }

// orderExport is GET /api/orders/export.csv: the orders list as the query describes it.
func (s *Server) orderExport(c *Ctx) (any, error) {
	lang := languageOf(c.r)
	header := []string{
		pick(lang, "Number", "Nummer"), pick(lang, "Customer", "Kunde"), pick(lang, "City", "Sted"), pick(lang, "Depot", "Depot"),
		pick(lang, "Due", "Leveringsdato"), pick(lang, "Window from", "Vindu fra"), pick(lang, "Window to", "Vindu til"),
		pick(lang, "Weight (kg)", "Vekt (kg)"), pick(lang, "Priority", "Prioritet"), pick(lang, "Status", "Status"),
	}
	return c.exportList("orders", header, func() (any, error) { return s.orderList(c) }, func(item any) []string {
		o := item.(order)
		return []string{o.Number, o.Customer, o.City, o.DepotName, o.DueOn, clockText(o.WindowFromMin), clockText(o.WindowToMin),
			strconv.Itoa(o.WeightG / 1000), o.Priority, o.Status}
	})
}

// routeExport is GET /api/routes/export.csv: the routes list as the query describes it.
func (s *Server) routeExport(c *Ctx) (any, error) {
	lang := languageOf(c.r)
	header := []string{
		pick(lang, "Code", "Kode"), pick(lang, "Date", "Dato"), pick(lang, "Depot", "Depot"), pick(lang, "Driver", "Sjåfør"),
		pick(lang, "Vehicle", "Kjøretøy"), pick(lang, "Status", "Status"), pick(lang, "Stops", "Stopp"), pick(lang, "Done", "Utført"),
		pick(lang, "Distance (km)", "Distanse (km)"), pick(lang, "Rule violations", "Regelbrudd"), pick(lang, "Late stops", "Forsinkede stopp"),
	}
	text := func(p *string) string {
		if p == nil {
			return ""
		}
		return *p
	}
	return c.exportList("routes", header, func() (any, error) { return s.routeList(c) }, func(item any) []string {
		r := item.(routeRow)
		return []string{r.Code, r.PlannedOn, r.DepotName, text(r.DriverName), text(r.Plate), r.Status, strconv.Itoa(r.StopsTotal), strconv.Itoa(r.StopsDone),
			fmt.Sprintf("%.1f", float64(r.PlannedKmX10)/10), strconv.Itoa(r.HardViol), strconv.Itoa(r.LateStops)}
	})
}

// vehicleExport is GET /api/vehicles/export.csv.
func (s *Server) vehicleExport(c *Ctx) (any, error) {
	lang := languageOf(c.r)
	header := []string{
		pick(lang, "Plate", "Registreringsnummer"), pick(lang, "Depot", "Depot"), pick(lang, "Kind", "Type"),
		pick(lang, "Capacity (kg)", "Kapasitet (kg)"), pick(lang, "Odometer (km)", "Kilometerstand (km)"),
		pick(lang, "Next service", "Neste service"), pick(lang, "Status", "Status"),
	}
	return c.exportList("vehicles", header, func() (any, error) { return s.vehicleList(c) }, func(item any) []string {
		v := item.(vehicle)
		due := ""
		if v.NextDueOn != nil {
			due = *v.NextDueOn
		}
		return []string{v.Plate, v.DepotName, v.Kind, strconv.Itoa(v.CapacityG / 1000), strconv.Itoa(v.OdometerKm), due, v.Status}
	})
}
