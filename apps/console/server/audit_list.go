package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
	"strings"
	"time"
)

// auditItem is one row of an audit list. Detail is only filled by the single-row answer.
type auditItem struct {
	ID             int64           `json:"id"`
	At             *int64          `json:"at"`
	UserID         int64           `json:"userId"`
	UserName       string          `json:"userName"`
	ActorKind      string          `json:"actorKind"`
	Action         string          `json:"action"`
	Entity         string          `json:"entity"`
	EntityID       int64           `json:"entityId"`
	Summary        string          `json:"summary"`
	TenantID       int64           `json:"tenantId"`
	TenantName     string          `json:"tenantName"`
	IP             string          `json:"ip"`
	UserAgent      string          `json:"userAgent"`
	OnBehalfOfID   int64           `json:"onBehalfOfId"`
	OnBehalfOfName string          `json:"onBehalfOfName"`
	Detail         json.RawMessage `json:"detail,omitempty"`
}

// The facts of audit_context and the name of the organisation come from subqueries, not from the view
// audit_full: the count of the whole log then reads one index instead of two more tables per row.
const auditActorKind = `COALESCE((SELECT x.actor_kind FROM audit_context x WHERE x.audit_id=a.id),
CASE WHEN a.user_id IS NULL THEN 'system' WHEN (SELECT u.kind FROM users u WHERE u.id=a.user_id)='staff' THEN 'staff' ELSE 'user' END)`

const auditColumns = `a.id,a.at,COALESCE(a.user_id,0),a.user_name,` + auditActorKind + `,a.action,a.entity,COALESCE(a.entity_id,0),a.summary,COALESCE(a.tenant_id,0),
COALESCE((SELECT t.name FROM tenants t WHERE t.id=a.tenant_id),''),
COALESCE((SELECT x.ip FROM audit_context x WHERE x.audit_id=a.id),''),COALESCE((SELECT x.user_agent FROM audit_context x WHERE x.audit_id=a.id),''),
COALESCE((SELECT x.on_behalf_of_id FROM audit_context x WHERE x.audit_id=a.id),0),COALESCE((SELECT x.on_behalf_of_name FROM audit_context x WHERE x.audit_id=a.id),''),a.detail`

const auditFrom = `klar_audit a`

var auditActorKinds = []string{"user", "staff", "apiKey", "system"}

func scanAudit(rows interface{ Scan(...any) error }, withDetail bool) (auditItem, error) {
	var it auditItem
	var at, detail string
	if err := rows.Scan(&it.ID, &at, &it.UserID, &it.UserName, &it.ActorKind, &it.Action, &it.Entity, &it.EntityID, &it.Summary,
		&it.TenantID, &it.TenantName, &it.IP, &it.UserAgent, &it.OnBehalfOfID, &it.OnBehalfOfName, &detail); err != nil {
		return it, err
	}
	it.At = moment(at)
	if withDetail && json.Valid([]byte(detail)) {
		it.Detail = json.RawMessage(detail)
	}
	return it, nil
}

// auditList builds the filtered list shared by the platform log, the tenant log and both exports.
// tenant is the organisation the list is fixed to (0 for the platform log).
func (c *Ctx) auditList() *listSpec {
	l := newList(c, auditColumns, auditFrom, `a.id`, map[string]string{
		"at": `a.at`, "user": `a.user_name COLLATE NOCASE`, "action": `a.action`, "entity": `a.entity`,
	}, "at", "desc")
	l.Tenant = "a.tenant_id"
	if c.Tenant() == 0 {
		l.intFilter("tenant", "a.tenant_id", "=")
		if ip := c.Param("ip"); ip != "" {
			l.Where(`a.id IN (SELECT audit_id FROM audit_context WHERE ip = ?)`, ip)
		}
	}
	l.intFilter("user", "a.user_id", "=")
	l.in(`a.entity`, l.values("entity"))
	l.in(`a.action`, l.values("action"))
	l.enum("actorKind", auditActorKind, auditActorKinds)
	switch c.Param("impersonated") {
	case "":
	case "true":
		l.Where(`a.id IN (SELECT audit_id FROM audit_context WHERE on_behalf_of_id IS NOT NULL)`)
	default:
		l.bad("impersonated")
	}
	if q := c.Param("q"); q != "" {
		like := "%" + likeEscape(q) + "%"
		l.Where(`a.summary LIKE ? ESCAPE '\' OR a.user_name LIKE ? ESCAPE '\' OR a.action LIKE ? ESCAPE '\'
OR a.id IN (SELECT audit_id FROM audit_context WHERE ip LIKE ? ESCAPE '\' OR on_behalf_of_name LIKE ? ESCAPE '\')`, like, like, like, like, like)
	}
	l.dateFilter("a.at")
	return l
}

// listAudit: GET /api/audit (audit.read).
func listAudit(c *Ctx) (any, error) {
	l := c.auditList()
	return c.page(l, func(rows *sql.Rows) (any, error) { return scanAudit(rows, false) })
}

// getAudit: GET /api/audit/{id} (audit.read): one row with its detail.
func getAudit(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	it, err := scanAudit(c.DB.QueryRow(`SELECT `+auditColumns+` FROM `+auditFrom+` WHERE a.id=?`, id), true)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return it, err
}

// listTenantAudit: GET T/audit (org.audit): only the organisation's rows.
func listTenantAudit(c *Ctx) (any, error) {
	l := c.auditList()
	return c.page(l, func(rows *sql.Rows) (any, error) { return scanAudit(rows, true) })
}

// writeAuditCSV answers the rows of the list as a file and audits the export (COMMON 1.18).
func (c *Ctx) writeAuditCSV(l *listSpec, name string, entity string, entityID int64) (any, error) {
	file, n, err := c.csvExport(l, name, []string{"id", c.Say("time", "tid"), c.Say("user", "bruker"), c.Say("actor", "aktør"), c.Say("action", "handling"),
		c.Say("entity", "enhet"), "entity_id", c.Say("summary", "sammendrag"), c.Say("organisation", "organisasjon"), "ip",
		c.Say("on behalf of", "på vegne av")}, func(rows *sql.Rows) ([]string, error) {
		it, err := scanAudit(rows, false)
		if err != nil {
			return nil, err
		}
		at := ""
		if it.At != nil {
			at = time.UnixMilli(*it.At).UTC().Format(time.RFC3339)
		}
		return []string{strconv.FormatInt(it.ID, 10), at, guardCell(it.UserName), it.ActorKind, it.Action, it.Entity,
			strconv.FormatInt(it.EntityID, 10), guardCell(it.Summary), guardCell(it.TenantName), it.IP, guardCell(it.OnBehalfOfName)}, nil
	})
	if err != nil {
		return nil, err
	}
	return file, c.audit("export.csv", entity, entityID, c.User.Name+" exported the audit log", map[string]any{"rows": n, "query": c.R.URL.RawQuery})
}

// exportAudit: GET /api/audit/export.csv (audit.export).
func exportAudit(c *Ctx) (any, error) { return c.writeAuditCSV(c.auditList(), "audit", "audit", 0) }

// exportTenantAudit: GET T/audit/export.csv (org.audit): the tenant's rows only; the export row
// belongs to the tenant too, so the next export shows it.
func exportTenantAudit(c *Ctx) (any, error) {
	return c.writeAuditCSV(c.auditList(), "audit-"+strconv.FormatInt(c.Tenant(), 10), "tenant", c.Tenant())
}

// latestAudit is the id of the newest audit row (0 for none).
func latestAudit(db DB) (int64, error) {
	var id int64
	err := db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&id)
	return id, err
}

// getChanges: GET /api/changes?since= (COMMON 1.17): the newest audit id and the entities
// written after `since`. A member sees only the entities of the own organisation.
func getChanges(c *Ctx) (any, error) {
	since := int64(0)
	if raw := c.Param("since"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 0 {
			return nil, c.Fail(422, "invalid", "since must be a whole number.", "since må være et helt tall.")
		}
		since = n
	}
	latest, err := latestAudit(c.DB)
	if err != nil {
		return nil, err
	}
	entities := []string{}
	if since > 0 && latest > since {
		if latest-since > 2000 {
			since = latest - 2000
		}
		q, args := `SELECT DISTINCT entity FROM klar_audit WHERE id > ?`, []any{since}
		if c.User.Kind == "member" {
			q, args = q+` AND tenant_id = ?`, append(args, c.User.TenantID)
		}
		rows, err := c.DB.Query(q+` ORDER BY entity`, args...)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var e string
			if err := rows.Scan(&e); err != nil {
				return nil, err
			}
			entities = append(entities, strings.TrimSpace(e))
		}
		if err := rows.Err(); err != nil {
			return nil, err
		}
	}
	unread, newest, err := c.Unread()
	return map[string]any{"latest": latest, "entities": entities, "unread": unread, "newestNotification": newest}, err
}
