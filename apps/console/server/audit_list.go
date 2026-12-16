package main

import (
	"database/sql"
	"encoding/csv"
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

const auditColumns = `a.id,a.at,COALESCE(a.user_id,0),a.user_name,a.actor_kind,a.action,a.entity,COALESCE(a.entity_id,0),a.summary,COALESCE(a.tenant_id,0),
COALESCE((SELECT t.name FROM tenants t WHERE t.id=a.tenant_id),''),a.ip,a.user_agent,COALESCE(a.on_behalf_of_id,0),a.on_behalf_of_name,a.detail`

const auditFrom = `audit_log a`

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
func (c *Ctx) auditList(tenant int64) *listSpec {
	l := newList(auditColumns, auditFrom, `a.id`, map[string]string{
		"at": `a.at`, "user": `a.user_name COLLATE NOCASE`, "action": `a.action`, "entity": `a.entity`,
	}, "at", "desc")
	if tenant != 0 {
		l.and(`a.tenant_id = ?`, tenant)
	} else {
		c.intFilter(l, "tenant", "a.tenant_id", "=")
		if ip := c.str("ip"); ip != "" {
			l.and(`a.ip = ?`, ip)
		}
	}
	c.intFilter(l, "user", "a.user_id", "=")
	l.in(`a.entity`, c.values("entity"))
	l.in(`a.action`, c.values("action"))
	c.enumFilter(l, "actorKind", "a.actor_kind", auditActorKinds)
	switch c.str("impersonated") {
	case "":
	case "true":
		l.and(`a.on_behalf_of_id IS NOT NULL`)
	default:
		c.badValue(l, "impersonated")
	}
	l.like(c.str("q"), "a.summary", "a.user_name", "a.action", "a.ip", "a.on_behalf_of_name")
	c.dateFilter(l, "a.at")
	return l
}

// listAudit: GET /api/audit (audit.read).
func listAudit(c *Ctx) (any, error) {
	l := c.auditList(0)
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanAudit(rows, false) })
}

// getAudit: GET /api/audit/{id} (audit.read): one row with its detail.
func getAudit(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	it, err := scanAudit(c.db.QueryRow(`SELECT `+auditColumns+` FROM `+auditFrom+` WHERE a.id=?`, id), true)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	return it, err
}

// listTenantAudit: GET T/audit (org.audit): only the organisation's rows.
func listTenantAudit(c *Ctx) (any, error) {
	l := c.auditList(c.tenantID)
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanAudit(rows, true) })
}

// writeAuditCSV streams the rows of the list and audits the export (COMMON 1.18).
func (c *Ctx) writeAuditCSV(l *listSpec, name string, entity string, entityID int64) (any, error) {
	order := c.order(l)
	if err := l.errs.err(); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT `+auditColumns+` FROM `+l.from+l.clause()+order+" LIMIT "+strconv.Itoa(exportLimit+1), l.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	h := c.w.Header()
	h.Set("Content-Type", "text/csv; charset=utf-8")
	h.Set("Content-Disposition", `attachment; filename="console-`+name+`-`+c.now().UTC().Format("2006-01-02")+`.csv"`)
	c.streamed = true
	_, _ = c.w.Write([]byte{0xEF, 0xBB, 0xBF})
	out := csv.NewWriter(c.w)
	_ = out.Write([]string{"id", c.say("time", "tid"), c.say("user", "bruker"), c.say("actor", "aktør"), c.say("action", "handling"),
		c.say("entity", "enhet"), "entity_id", c.say("summary", "sammendrag"), c.say("organisation", "organisasjon"), "ip",
		c.say("on behalf of", "på vegne av")})
	n := 0
	for rows.Next() {
		it, err := scanAudit(rows, false)
		if err != nil {
			return nil, err
		}
		n++
		if n > exportLimit {
			_ = out.Write([]string{c.say("Cut at 100000 rows.", "Avkortet ved 100000 rader.")})
			break
		}
		at := ""
		if it.At != nil {
			at = time.UnixMilli(*it.At).UTC().Format(time.RFC3339)
		}
		_ = out.Write([]string{strconv.FormatInt(it.ID, 10), at, guardCell(it.UserName), it.ActorKind, it.Action, it.Entity,
			strconv.FormatInt(it.EntityID, 10), guardCell(it.Summary), guardCell(it.TenantName), it.IP, guardCell(it.OnBehalfOfName)})
	}
	out.Flush()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close() // the cursor closes before the audit row is written
	_ = c.audit("export.csv", entity, entityID, c.user.Name+" exported the audit log", map[string]any{"rows": min(n, exportLimit), "query": c.r.URL.RawQuery})
	return nil, nil
}

// exportAudit: GET /api/audit/export.csv (audit.export).
func exportAudit(c *Ctx) (any, error) { return c.writeAuditCSV(c.auditList(0), "audit", "audit", 0) }

// exportTenantAudit: GET T/audit/export.csv (org.audit): the tenant's rows only; the export row
// belongs to the tenant too, so the next export shows it.
func exportTenantAudit(c *Ctx) (any, error) {
	return c.writeAuditCSV(c.auditList(c.tenantID), "audit-"+strconv.FormatInt(c.tenantID, 10), "tenant", c.tenantID)
}

// latestAudit is the id of the newest audit row (0 for none).
func latestAudit(db DB) (int64, error) {
	var id int64
	err := db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM audit_log`).Scan(&id)
	return id, err
}

// getChanges: GET /api/changes?since= (COMMON 1.17): the newest audit id and the entities
// written after `since`. A member sees only the entities of the own organisation.
func getChanges(c *Ctx) (any, error) {
	since := int64(0)
	if raw := c.str("since"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 0 {
			return nil, fail(422, "invalid", c.say("since must be a whole number.", "since må være et helt tall."))
		}
		since = n
	}
	latest, err := latestAudit(c.db)
	if err != nil {
		return nil, err
	}
	entities := []string{}
	if since > 0 && latest > since {
		if latest-since > 2000 {
			since = latest - 2000
		}
		q, args := `SELECT DISTINCT entity FROM audit_log WHERE id > ?`, []any{since}
		if c.user.Kind == "member" {
			q, args = q+` AND tenant_id = ?`, append(args, c.user.TenantID)
		}
		rows, err := c.db.Query(q+` ORDER BY entity`, args...)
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
	return map[string]any{"latest": latest, "entities": entities}, nil
}
