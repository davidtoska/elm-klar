package main

import (
	stdcsv "encoding/csv"
	"strings"
	"testing"
)

// The customer list's filters, sorts, counts and the detail's stats agree with the ticket list.
func TestCustomerListContract(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()

	var all Page[Customer]
	if c.get("/api/customers?pageSize=10&sort=lastContact&dir=desc", &all) != 200 || len(all.Items) != 10 || all.Total < 10 {
		t.Fatal("customer list")
	}
	for i := 1; i < len(all.Items); i++ {
		if all.Items[i-1].LastContactAt < all.Items[i].LastContactAt {
			t.Fatal("last contact sort is not descending")
		}
	}
	var open Page[Customer]
	if c.get("/api/customers?pageSize=100&hasOpen=true", &open) != 200 || open.Total == 0 || open.Total >= all.Total {
		t.Fatalf("hasOpen filter: %d of %d", open.Total, all.Total)
	}
	for _, cu := range open.Items {
		if cu.Open == 0 {
			t.Fatalf("customer %d has no open ticket", cu.ID)
		}
	}
	var nb Page[Customer]
	if c.get("/api/customers?pageSize=100&language=nb", &nb) != 200 {
		t.Fatal("language filter")
	}
	for _, cu := range nb.Items {
		if cu.Language != "nb" {
			t.Fatalf("language filter returned %s", cu.Language)
		}
	}
	var ent Page[Customer]
	if c.get("/api/customers?pageSize=100&plan=enterprise", &ent) != 200 || ent.Total == 0 {
		t.Fatal("plan filter")
	}
	var blocked Page[Customer]
	if c.get("/api/customers?blocked=true", &blocked) != 200 || blocked.Total >= all.Total {
		t.Fatal("blocked filter")
	}
	if c.get("/api/customers?blocked=maybe", nil) != 422 || c.get("/api/customers?hasOpen=x", nil) != 422 || c.get("/api/customers?language=fr", nil) != 422 {
		t.Fatal("bad filters are not refused")
	}
	if c.get("/api/customers?sort=nonsense", nil) == 200 {
		t.Fatal("unknown sort accepted")
	}

	// The detail agrees with the ticket list and carries its stats.
	cu := open.Items[0]
	var d CustomerDetail
	if c.get("/api/customers/"+itoa(cu.ID), &d) != 200 || d.Tickets != cu.Tickets || d.ReopenRate < 0 || d.ReopenRate > 1 {
		t.Fatalf("detail %+v", d)
	}
	var tickets Page[Ticket]
	c.get("/api/tickets?pageSize=1&customer="+itoa(cu.ID), &tickets)
	if tickets.Total != d.Tickets {
		t.Fatalf("detail says %d tickets, list %d", d.Tickets, tickets.Total)
	}

	// Counts follow visibility: nobody sees more tickets than the admin.
	var adm Page[Customer]
	e.admin().get("/api/customers?pageSize=100&sort=tickets&dir=desc", &adm)
	var ag Page[Customer]
	c.get("/api/customers?pageSize=100&sort=tickets&dir=desc", &ag)
	if len(adm.Items) == 0 || adm.Items[0].Tickets < ag.Items[0].Tickets {
		t.Fatal("agent sees more tickets than the admin")
	}
}

func TestOrganisationListContract(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	var all Page[Organisation]
	if c.get("/api/organisations?pageSize=100&sort=mrr&dir=desc", &all) != 200 || all.Total < 2 {
		t.Fatal("organisation list")
	}
	for i := 1; i < len(all.Items); i++ {
		if all.Items[i-1].MrrMinor < all.Items[i].MrrMinor {
			t.Fatal("mrr sort is not descending")
		}
	}
	if all.Items[0].MrrMinor == 0 || all.Items[0].Currency == "" {
		t.Fatalf("no MRR on the top organisation: %+v", all.Items[0])
	}
	var breached Page[Organisation]
	if c.get("/api/organisations?pageSize=100&breached=true", &breached) != 200 || breached.Total == 0 || breached.Total >= all.Total {
		t.Fatalf("breached filter: %d of %d", breached.Total, all.Total)
	}
	for _, o := range breached.Items {
		var tk Page[Ticket]
		c.get("/api/tickets?pageSize=1&sla=breached&org="+itoa(o.ID), &tk)
		if tk.Total == 0 {
			t.Fatalf("organisation %d has no breached ticket", o.ID)
		}
	}
	var managed Page[Organisation]
	var withManager *Organisation
	for i := range all.Items {
		if all.Items[i].AccountManagerID != nil {
			withManager = &all.Items[i]
			break
		}
	}
	if withManager == nil || withManager.AccountManager == nil {
		t.Fatal("no organisation has an account manager")
	}
	if c.get("/api/organisations?pageSize=100&manager="+itoa(*withManager.AccountManagerID), &managed) != 200 || managed.Total == 0 {
		t.Fatal("manager filter")
	}
	for _, o := range managed.Items {
		if o.AccountManagerID == nil || *o.AccountManagerID != *withManager.AccountManagerID {
			t.Fatal("manager filter returned another manager")
		}
	}
	if c.get("/api/organisations?breached=no", nil) != 422 || c.get("/api/organisations?manager=x", nil) != 422 {
		t.Fatal("bad filters are not refused")
	}
	var one Organisation
	if c.get("/api/organisations/"+itoa(withManager.ID), &one) != 200 || one.MrrMinor != withManager.MrrMinor || one.Breached != withManager.Breached {
		t.Fatal("detail disagrees with the list")
	}
}

func TestCustomerExportCsv(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	if _, err := e.store.db.Exec(`UPDATE customers SET name='=SUM(A1)' WHERE id=3`); err != nil {
		t.Fatal(err)
	}
	status, body := lead.do("GET", "/api/customers/export.csv?language=nb&sort=id&dir=asc", nil, "")
	if status != 200 {
		t.Fatalf("export: %d %.200s", status, body)
	}
	rows, err := stdcsv.NewReader(strings.NewReader(string(body))).ReadAll()
	if err != nil {
		t.Fatal(err)
	}
	var list Page[Customer]
	lead.get("/api/customers?language=nb&pageSize=1", &list)
	if len(rows)-1 != list.Total || rows[0][0] != "id" || list.Total == 0 {
		t.Fatalf("csv rows %d, list total %d", len(rows)-1, list.Total)
	}
	_, body = lead.do("GET", "/api/customers/export.csv?org=0&q=SUM", nil, "")
	_, body = lead.do("GET", "/api/customers/export.csv?q=SUM(A1)", nil, "")
	if !strings.Contains(string(body), `'=SUM(A1)`) {
		t.Fatalf("a formula cell is not guarded: %.300s", body)
	}
	if status, _ := e.observer().do("GET", "/api/customers/export.csv", nil, ""); status != 403 {
		t.Fatalf("observer export: %d", status)
	}
	res, _ := lead.raw("GET", "/api/customers/export.csv", nil, nil)
	if ct := res.Header.Get("Content-Type"); !strings.HasPrefix(ct, "text/csv") || !strings.Contains(res.Header.Get("Content-Disposition"), "customers.csv") {
		t.Fatalf("headers %q %q", ct, res.Header.Get("Content-Disposition"))
	}
}
