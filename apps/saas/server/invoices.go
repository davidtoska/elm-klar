package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
	"github.com/davidtoska/elm-klar/klar-go/platform"
)

// Invoice is the flagship domain entity mounted into the multi-tenant platform under /apps/invoices.
type Invoice struct {
	Number   string     `klar:"number,readonly,sort,search" json:"number"`
	Customer string     `klar:"customer,required,max=120,sort,search" json:"customer"`
	Notes    string     `klar:"notes,detail,max=2000" json:"notes"`
	Total    klar.Money `klar:"total,sort" json:"total"`
	DueDate  string     `klar:"dueDate,sort,filter" json:"dueDate"`
}

var invoicePermissions = []string{
	"invoice.read",
	"invoice.write",
	"invoice.send",
	"invoice.pay",
	"invoice.void",
}

var invoiceMigrations = []klar.Migration{
	{
		Version: 1,
		Name:    "create_invoices",
		SQL: `CREATE TABLE invoices (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			version INTEGER NOT NULL DEFAULT 1,
			owner_id INTEGER NOT NULL DEFAULT 0,
			status TEXT NOT NULL DEFAULT 'draft',
			created_at TEXT NOT NULL DEFAULT '',
			created_by TEXT NOT NULL DEFAULT '',
			updated_at TEXT NOT NULL DEFAULT '',
			updated_by TEXT NOT NULL DEFAULT '',
			archived_at TEXT,
			archived_by TEXT NOT NULL DEFAULT '',
			number TEXT NOT NULL DEFAULT '',
			customer TEXT NOT NULL,
			notes TEXT NOT NULL DEFAULT '',
			total_amount INTEGER NOT NULL DEFAULT 0,
			total_currency TEXT NOT NULL DEFAULT 'NOK',
			due_date TEXT NOT NULL DEFAULT ''
		);`,
	},
}

func mountInvoices(p *platform.Platform) error {
	sm, err := klar.NewStateMachine("invoice", []klar.Transition{
		{From: "draft", To: "sent", Action: "invoice.send", Permission: "invoice.send"},
		{From: "sent", To: "paid", Action: "invoice.pay", Permission: "invoice.pay"},
		{From: "draft", To: "void", Action: "invoice.void", Permission: "invoice.void"},
	})
	if err != nil {
		return err
	}

	return p.MountKlarApp(platform.KlarAppSpec{
		Name:        "invoices",
		Permissions: invoicePermissions,
		Migrations:  invoiceMigrations,
		Register: func(app *klar.App[*platform.Account]) error {
			if err := klar.EnsureCounters(app.DB()); err != nil {
				return err
			}
			outbox, err := app.EnableOutbox("invoice.read")
			if err != nil {
				return err
			}
			if err := app.EnableHistory(func(entity string) string {
				if entity == "invoice" {
					return "invoice.read"
				}
				return ""
			}); err != nil {
				return err
			}
			if err := app.EnableComments("invoice.read", "invoice.write", "invoice.write"); err != nil {
				return err
			}

			spec, err := klar.NewResource[Invoice](
				"invoices",
				"/api/invoices",
				klar.TraitVersioned,
				klar.TraitTimestamps,
				klar.TraitOwned,
				klar.TraitStatus,
				klar.TraitArchivable,
			)
			if err != nil {
				return err
			}

			scopeRecord := platform.ResourceScopeRecord[Invoice]("invoice.read")
			opts := klar.ResourceOptions[*platform.Account, Invoice]{
				ReadPermission:  "invoice.read",
				WritePermission: "invoice.write",
				DefaultSort:     "id",
				DefaultDesc:     true,
				DefaultStatus:   "draft",
				ExposeContract:  true,
				ScopeList:       platform.ResourceScopeList("invoice.read", "owner_id", "", ""),
				ScopeRecord:     scopeRecord,
				BeforeSave: func(c *klar.Ctx[*platform.Account], isCreate bool, meta *klar.Meta, fields *Invoice) error {
					if isCreate && strings.TrimSpace(fields.Number) == "" {
						num, err := c.NextNumber("INV-2026", 4)
						if err != nil {
							return err
						}
						fields.Number = num
					}
					if fields.Total.Currency == "" {
						fields.Total.Currency = "NOK"
					}
					return nil
				},
			}
			if err := klar.MountResource(app, spec, opts); err != nil {
				return err
			}

			app.Route("POST /api/invoices/{id}/transition", "invoice.write", func(c *klar.Ctx[*platform.Account]) (any, error) {
				id, err := c.PathID("id")
				if err != nil {
					return nil, err
				}
				curMeta, curInv, err := loadInvoiceByID(c.DB, id)
				if errors.Is(err, sql.ErrNoRows) {
					return nil, c.NotFound()
				}
				if err != nil {
					return nil, err
				}
				if err := scopeRecord(c, id, curMeta, curInv); err != nil {
					return nil, err
				}

				var in struct {
					Event   string `json:"event"`
					Version int64  `json:"version"`
				}
				if err := c.Decode(&in); err != nil {
					return nil, err
				}

				currentEntity := klar.Entity[Invoice]{Meta: curMeta, Fields: curInv}
				if err := c.CheckVersion(in.Version, curMeta.Version, currentEntity); err != nil {
					return nil, err
				}

				var targetStatus string
				switch strings.TrimSpace(in.Event) {
				case "send":
					targetStatus = "sent"
				case "pay":
					targetStatus = "paid"
				case "void":
					targetStatus = "void"
				default:
					return nil, c.Invalid("event", "Choose send, pay, or void.", "Velg send, pay eller void.")
				}

				now := c.Now().UTC().Format("2006-01-02T15:04:05Z")
				actor := c.User.AuditName()
				summary := fmt.Sprintf("Invoice %s -> %s", curMeta.Status, targetStatus)

				if err := klar.Apply(sm, c, "invoice", id, curMeta.Status, targetStatus, summary, func() error {
					ok, err := klar.UpdateVersioned(
						c.DB, "invoices", "id", id, in.Version, "", 0,
						"status = ?, updated_at = ?, updated_by = ?",
						targetStatus, now, actor,
					)
					if err != nil {
						return err
					}
					if !ok {
						freshMeta, freshInv, _ := loadInvoiceByID(c.DB, id)
						return c.Conflict(klar.Entity[Invoice]{Meta: freshMeta, Fields: freshInv})
					}
					if targetStatus == "sent" {
						slug := "tenant"
						if c.User != nil && c.User.Tenant.Slug != "" {
							slug = c.User.Tenant.Slug
						}
						if _, err := outbox.QueueEmail(
							c.DB, 0,
							"billing@"+slug+".test",
							"Invoice "+curInv.Number+" sent",
							fmt.Sprintf("Invoice %s for %s (%d %s) was sent.", curInv.Number, curInv.Customer, curInv.Total.Amount, curInv.Total.Currency),
						); err != nil {
							return err
						}
					}
					return nil
				}); err != nil {
					return nil, err
				}

				updatedMeta, updatedInv, err := loadInvoiceByID(c.DB, id)
				if err != nil {
					return nil, err
				}
				return klar.Entity[Invoice]{Meta: updatedMeta, Fields: updatedInv}, nil
			})

			return nil
		},
	})
}

func loadInvoiceByID(db klar.DB, id int64) (klar.Meta, Invoice, error) {
	var m klar.Meta
	var inv Invoice
	var archAt sql.NullString
	err := db.QueryRow(`
		SELECT id, version, owner_id, status, created_at, created_by, updated_at, updated_by,
		       archived_at, archived_by, number, customer, notes, total_amount, total_currency, due_date
		FROM invoices WHERE id = ?`, id,
	).Scan(
		&m.ID, &m.Version, &m.OwnerID, &m.Status, &m.CreatedAt, &m.CreatedBy, &m.UpdatedAt, &m.UpdatedBy,
		&archAt, &m.ArchivedBy, &inv.Number, &inv.Customer, &inv.Notes, &inv.Total.Amount, &inv.Total.Currency, &inv.DueDate,
	)
	if archAt.Valid {
		m.ArchivedAt = archAt.String
	}
	return m, inv, err
}
