package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type depotRow struct {
	ID          int64  `json:"id"`
	Code        string `json:"code"`
	Name        string `json:"name"`
	City        string `json:"city"`
	OpensMin    int    `json:"opensMin"`
	ClosesMin   int    `json:"closesMin"`
	CutoffMin   int    `json:"cutoffMin"`
	LoadingBays int    `json:"loadingBays"`
}

// depotList is GET /api/depots: the six depots, small enough to send whole.
func (s *Server) depotList(c *Ctx) (any, error) {
	rows, err := c.db.Query("SELECT id,code,name,city,opens_min,closes_min,cutoff_min,loading_bays FROM depots ORDER BY id")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []depotRow{}
	for rows.Next() {
		var d depotRow
		if err := rows.Scan(&d.ID, &d.Code, &d.Name, &d.City, &d.OpensMin, &d.ClosesMin, &d.CutoffMin, &d.LoadingBays); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return map[string]any{"items": out}, rows.Err()
}

type areaRow struct {
	ID          int64  `json:"id"`
	DepotID     int64  `json:"depotId"`
	Code        string `json:"code"`
	Name        string `json:"name"`
	Kind        string `json:"kind"`
	PostalFrom  string `json:"postalFrom"`
	PostalTo    string `json:"postalTo"`
	CxM         int    `json:"cxM"`
	CyM         int    `json:"cyM"`
	RadiusM     int    `json:"radiusM"`
	Residential bool   `json:"residential"`
}

// areaList is GET /api/areas?depot=.
func (s *Server) areaList(c *Ctx) (any, error) {
	l := &klar.List{Columns: "a.id,a.depot_id,a.code,a.name,a.kind,a.postal_from,a.postal_to,a.cx_m,a.cy_m,a.radius_m,a.residential", From: "areas a", Key: "a.id"}
	if err := c.idFilter(l, "depot", "a.depot_id"); err != nil {
		return nil, err
	}
	out := []areaRow{}
	_, err := c.All(l, 1000, func(rows *sql.Rows) error {
		var a areaRow
		err := rows.Scan(&a.ID, &a.DepotID, &a.Code, &a.Name, &a.Kind, &a.PostalFrom, &a.PostalTo, &a.CxM, &a.CyM, &a.RadiusM, &a.Residential)
		out = append(out, a)
		return err
	})
	return map[string]any{"items": out}, err
}

type customerHit struct {
	ID           int64  `json:"id"`
	Number       string `json:"number"`
	Name         string `json:"name"`
	Segment      string `json:"segment"`
	AddressID    *int64 `json:"addressId"`
	Street       string `json:"street"`
	PostalCode   string `json:"postalCode"`
	City         string `json:"city"`
	WindowFrom   *int   `json:"windowFromMin"`
	WindowTo     *int   `json:"windowToMin"`
	ServiceClass string `json:"serviceClass"`
}

// customerSearch is GET /api/customers/search?q=: at most 25 active customers for Select.serverSearch,
// each with the latest address and window it used.
func (s *Server) customerSearch(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `c.id,c.number,c.name,c.segment,c.service_class,
		(SELECT o.address_id FROM orders o WHERE o.customer_id=c.id ORDER BY o.id DESC LIMIT 1),
		(SELECT o.window_from_min FROM orders o WHERE o.customer_id=c.id ORDER BY o.id DESC LIMIT 1),
		(SELECT o.window_to_min FROM orders o WHERE o.customer_id=c.id ORDER BY o.id DESC LIMIT 1)`,
		From: "customers c", Sorts: map[string]string{"name": "c.name"}, Sort: "name", Key: "c.id",
	}
	l.Where("c.active=1")
	l.Search(c.Param("q"), "c.name", "c.number")
	var hits []customerHit
	_, err := c.All(l, 25, func(rows *sql.Rows) error {
		var h customerHit
		var addr, wf, wt sql.NullInt64
		if err := rows.Scan(&h.ID, &h.Number, &h.Name, &h.Segment, &h.ServiceClass, &addr, &wf, &wt); err != nil {
			return err
		}
		if addr.Valid {
			h.AddressID = &addr.Int64
			f, t := int(wf.Int64), int(wt.Int64)
			h.WindowFrom, h.WindowTo = &f, &t
		}
		hits = append(hits, h)
		return nil
	})
	if err != nil {
		return nil, err
	}
	out := []customerHit{}
	for _, h := range hits {
		if h.AddressID != nil {
			var opens, closes int
			if err := c.db.QueryRow("SELECT a.street,a.postal_code,a.city,d.opens_min,d.closes_min FROM addresses a JOIN depots d ON d.id=a.depot_id WHERE a.id=?", *h.AddressID).
				Scan(&h.Street, &h.PostalCode, &h.City, &opens, &closes); err != nil {
				return nil, err
			}
			h.WindowFrom, h.WindowTo = insideHours(*h.WindowFrom, *h.WindowTo, opens, closes)
		}
		out = append(out, h)
	}
	return map[string]any{"items": out}, nil
}

// insideHours is the part of a window that the depot is open; a window the order rules would refuse
// (shorter than 30 minutes) is no suggestion at all.
func insideHours(from, to, opens, closes int) (*int, *int) {
	from, to = max(from, opens), min(to, closes)
	if to-from < 30 {
		return nil, nil
	}
	return &from, &to
}

type addressRow struct {
	ID         int64  `json:"id"`
	CustomerID int64  `json:"customerId"`
	Kind       string `json:"kind"`
	Label      string `json:"label"`
	Street     string `json:"street"`
	PostalCode string `json:"postalCode"`
	City       string `json:"city"`
	DepotID    int64  `json:"depotId"`
	AreaID     int64  `json:"areaId"`
	AccessNote string `json:"accessNote"`
}

// addressList is GET /api/addresses?customer=&kind=: at most 200 active addresses.
func (s *Server) addressList(c *Ctx) (any, error) {
	l := &klar.List{Columns: "a.id,a.customer_id,a.kind,a.label,a.street,a.postal_code,a.city,a.depot_id,a.area_id,a.access_note", From: "addresses a", Key: "a.id"}
	l.Where("a.active=1")
	if err := c.idFilter(l, "customer", "a.customer_id"); err != nil {
		return nil, err
	}
	if err := c.enumFilter(l, "kind", "a.kind", []string{"site", "recipient"}); err != nil {
		return nil, err
	}
	out := []addressRow{}
	_, err := c.All(l, 200, func(rows *sql.Rows) error {
		var a addressRow
		err := rows.Scan(&a.ID, &a.CustomerID, &a.Kind, &a.Label, &a.Street, &a.PostalCode, &a.City, &a.DepotID, &a.AreaID, &a.AccessNote)
		out = append(out, a)
		return err
	})
	return map[string]any{"items": out}, err
}
