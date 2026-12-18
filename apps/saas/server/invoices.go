package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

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

			scopeList := platform.ResourceScopeList("invoice.read", "owner_id", "", "")
			scopeRecord := platform.ResourceScopeRecord[Invoice]("invoice.read", "invoice.write")
			opts := klar.ResourceOptions[*platform.Account, Invoice]{
				ReadPermission:  "invoice.read",
				WritePermission: "invoice.write",
				DefaultSort:     "id",
				DefaultDesc:     true,
				DefaultStatus:   "draft",
				ExposeContract:  true,
				ScopeList:       scopeList,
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

			app.Route("GET /api/invoices/export", "invoice.read", func(c *klar.Ctx[*platform.Account]) (any, error) {
				l := klar.List{
					Columns: "id, owner_id, status, archived_at, number, customer, total_amount, total_currency, due_date",
					From:    "invoices",
					Sorts: map[string]string{
						"id":       "id",
						"number":   "number",
						"customer": "customer",
						"total":    "total_amount",
						"dueDate":  "due_date",
					},
					Sort: "id",
					Desc: true,
					Key:  "id",
				}
				if c.Param("archived") != "true" {
					l.Where("archived_at IS NULL")
				}
				l.Search(c.Param("q"), "number", "customer")
				if err := scopeList(c, &l); err != nil {
					return nil, err
				}
				return klar.ExportListCSV(c, &l, "invoices.csv",
					[]string{"Number", "Customer", "Status", "TotalAmount", "Currency", "DueDate"},
					1000,
					func(rows *sql.Rows) ([]string, error) {
						var id, ownerID, amount int64
						var status, number, customer, currency, dueDate string
						var archAt sql.NullString
						if err := rows.Scan(&id, &ownerID, &status, &archAt, &number, &customer, &amount, &currency, &dueDate); err != nil {
							return nil, err
						}
						return []string{number, customer, status, fmt.Sprintf("%d", amount), currency, dueDate}, nil
					},
				)
			})

			app.Route("GET /api/history/invoice/{id}", "invoice.read", func(c *klar.Ctx[*platform.Account]) (any, error) {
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
				limit := 50
				if v := c.Param("limit"); v != "" {
					n, err := strconv.Atoi(v)
					if err != nil || n < 1 || n > 500 {
						return nil, c.Invalid("limit", "Must be 1 to 500.", "Må være 1 til 500.")
					}
					limit = n
				}
				entries, err := klar.ReadHistory(c.DB, c.Tenant(), "invoice", id, limit)
				if err != nil {
					return nil, err
				}
				return map[string]any{"items": entries}, nil
			})

			app.Route("GET /api/comments/invoice/{id}", "invoice.read", func(c *klar.Ctx[*platform.Account]) (any, error) {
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
				rows, err := c.DB.Query(
					`SELECT id, entity, entity_id, parent_id, user_id, author_name, body, edited_at, deleted_at, created_at
					 FROM klar_comments
					 WHERE tenant_id = ? AND entity = 'invoice' AND entity_id = ?
					 ORDER BY created_at ASC, id ASC
					 LIMIT 500`,
					c.Tenant(), fmt.Sprintf("%d", id),
				)
				if err != nil {
					return nil, err
				}
				defer rows.Close()
				items := []klar.Comment{}
				for rows.Next() {
					var cm klar.Comment
					var parentID sql.NullInt64
					var editedAt, deletedAt sql.NullString
					if err := rows.Scan(&cm.ID, &cm.Entity, &cm.EntityID, &parentID, &cm.UserID, &cm.AuthorName, &cm.Body, &editedAt, &deletedAt, &cm.CreatedAt); err != nil {
						return nil, err
					}
					if parentID.Valid {
						v := parentID.Int64
						cm.ParentID = &v
					}
					if editedAt.Valid {
						v := editedAt.String
						cm.EditedAt = &v
					}
					if deletedAt.Valid {
						v := deletedAt.String
						cm.DeletedAt = &v
						cm.Deleted = true
						cm.Body = ""
					}
					items = append(items, cm)
				}
				if err := rows.Err(); err != nil {
					return nil, err
				}
				return map[string]any{"items": items}, nil
			})

			app.Route("POST /api/comments/invoice/{id}", "invoice.write", func(c *klar.Ctx[*platform.Account]) (any, error) {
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
					Body     string `json:"body"`
					ParentID *int64 `json:"parentId"`
				}
				if err := c.Decode(&in); err != nil {
					return nil, err
				}
				body := strings.TrimSpace(in.Body)
				if body == "" {
					return nil, c.Invalid("body", "Enter a comment.", "Skriv en kommentar.")
				}
				if utf8.RuneCountInString(body) > 10000 {
					return nil, c.Invalid("body", "Comment must be at most 10 000 characters.", "Kommentaren kan være høyst 10 000 tegn.")
				}
				var uid int64
				if c.User != nil {
					uid = c.User.User.ID
				}
				authorName := c.User.AuditName()
				now := c.Now().UTC().Format("2006-01-02T15:04:05Z")
				entityIDStr := fmt.Sprintf("%d", id)
				var parentArg any
				if in.ParentID != nil {
					if *in.ParentID <= 0 {
						return nil, c.Invalid("parentId", "Unknown parent comment.", "Ukjent overordnet kommentar.")
					}
					var exists int
					if err := c.DB.QueryRow(`SELECT count(*) FROM klar_comments WHERE id=? AND tenant_id=? AND entity='invoice' AND entity_id=?`, *in.ParentID, c.Tenant(), entityIDStr).Scan(&exists); err != nil {
						return nil, err
					}
					if exists == 0 {
						return nil, c.Invalid("parentId", "Unknown parent comment.", "Ukjent overordnet kommentar.")
					}
					parentArg = *in.ParentID
				}
				res, err := c.DB.Exec(
					`INSERT INTO klar_comments(tenant_id, entity, entity_id, parent_id, user_id, author_name, body, created_at)
					 VALUES(?, 'invoice', ?, ?, ?, ?, ?, ?)`,
					c.Tenant(), entityIDStr, parentArg, uid, authorName, body, now,
				)
				if err != nil {
					return nil, err
				}
				cid, err := res.LastInsertId()
				if err != nil {
					return nil, err
				}
				if err := c.Audit("comment.create", "invoice", entityIDStr, "Comment added", map[string]any{"commentId": cid}); err != nil {
					return nil, err
				}
				c.Status = http.StatusCreated
				return klar.Comment{
					ID:         cid,
					Entity:     "invoice",
					EntityID:   entityIDStr,
					ParentID:   in.ParentID,
					UserID:     uid,
					AuthorName: authorName,
					Body:       body,
					CreatedAt:  now,
				}, nil
			})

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
				if curMeta.ArchivedAt != "" {
					return nil, c.Fail(http.StatusConflict, "archived", "Archived invoices cannot change status. Restore first.", "Arkiverte fakturaer kan ikke endre status. Gjenopprett først.")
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
