package platform

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"hash/fnv"
	"net/http"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Plan defines a subscription tier with resource limits and allowed mounted apps.
type Plan struct {
	Key        string           `json:"key"`
	Name       string           `json:"name"`
	Limits     map[string]int64 `json:"limits"`
	Apps       []string         `json:"apps"`
	PriceMinor int64            `json:"priceMinor"`
	Currency   string           `json:"currency"`
}

// FeatureFlag defines an app-scoped feature flag with deterministic percentage rollout.
type FeatureFlag struct {
	AppName     string `json:"appName"`
	Key         string `json:"key"`
	Description string `json:"description"`
	RolloutPct  int    `json:"rolloutPct"`
	DefaultOn   bool   `json:"defaultOn"`
}

// FlagOverride defines an explicit per-tenant boolean override for a feature flag.
type FlagOverride struct {
	AppName  string `json:"appName"`
	Key      string `json:"key"`
	TenantID int64  `json:"tenantId"`
	Enabled  bool   `json:"enabled"`
}

// UpsertPlan creates or updates a plan in platform_plans.
func (p *Platform) UpsertPlan(plan Plan) error {
	if plan.Name == "" {
		return fmt.Errorf("platform: plan name is required")
	}
	if plan.Currency == "" {
		plan.Currency = "NOK"
	}
	if plan.Limits == nil {
		plan.Limits = map[string]int64{}
	}
	if plan.Apps == nil {
		plan.Apps = []string{}
	}
	limitsJSON, err := json.Marshal(plan.Limits)
	if err != nil {
		return err
	}
	appsJSON, err := json.Marshal(plan.Apps)
	if err != nil {
		return err
	}
	_, err = p.db.Exec(
		`INSERT INTO platform_plans(key, name, limits_json, apps_json, price_minor, currency)
		 VALUES(?, ?, ?, ?, ?, ?)
		 ON CONFLICT(key) DO UPDATE SET name=excluded.name, limits_json=excluded.limits_json,
		   apps_json=excluded.apps_json, price_minor=excluded.price_minor, currency=excluded.currency`,
		plan.Key, plan.Name, string(limitsJSON), string(appsJSON), plan.PriceMinor, plan.Currency,
	)
	return err
}

// GetPlan fetches a plan by key.
func (p *Platform) GetPlan(key string) (Plan, error) {
	var pl Plan
	var limitsRaw, appsRaw string
	err := p.db.QueryRow(
		`SELECT key, name, limits_json, apps_json, price_minor, currency FROM platform_plans WHERE key=?`,
		key,
	).Scan(&pl.Key, &pl.Name, &limitsRaw, &appsRaw, &pl.PriceMinor, &pl.Currency)
	if err != nil {
		return Plan{}, err
	}
	pl.Limits = map[string]int64{}
	_ = json.Unmarshal([]byte(limitsRaw), &pl.Limits)
	pl.Apps = []string{}
	_ = json.Unmarshal([]byte(appsRaw), &pl.Apps)
	return pl, nil
}

// ListPlans returns all defined plans.
func (p *Platform) ListPlans() ([]Plan, error) {
	rows, err := p.db.Query(`SELECT key, name, limits_json, apps_json, price_minor, currency FROM platform_plans ORDER BY price_minor, key`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Plan{}
	for rows.Next() {
		var pl Plan
		var limitsRaw, appsRaw string
		if err := rows.Scan(&pl.Key, &pl.Name, &limitsRaw, &appsRaw, &pl.PriceMinor, &pl.Currency); err != nil {
			return nil, err
		}
		pl.Limits = map[string]int64{}
		_ = json.Unmarshal([]byte(limitsRaw), &pl.Limits)
		pl.Apps = []string{}
		_ = json.Unmarshal([]byte(appsRaw), &pl.Apps)
		out = append(out, pl)
	}
	return out, rows.Err()
}

// planAllowsApp reports whether the tenant's plan allows appName.
// An empty plan Apps list means all enabled apps are allowed (no plan restriction).
func (p *Platform) planAllowsApp(tenantID int64, appName string) (bool, error) {
	return p.planAllowsAppDB(p.db, tenantID, appName)
}

func (p *Platform) planAllowsAppDB(db klar.DB, tenantID int64, appName string) (bool, error) {
	if db == nil {
		db = p.db
	}
	var appsRaw string
	err := db.QueryRow(
		`SELECT COALESCE(pl.apps_json, '[]')
		 FROM platform_tenants t
		 LEFT JOIN platform_plans pl ON pl.key = t.plan_key
		 WHERE t.id = ?`,
		tenantID,
	).Scan(&appsRaw)
	if err != nil {
		return false, err
	}
	var apps []string
	if err := json.Unmarshal([]byte(appsRaw), &apps); err != nil {
		return false, fmt.Errorf("platform: invalid plan apps configuration: %w", err)
	}
	if len(apps) == 0 {
		return true, nil
	}
	for _, a := range apps {
		if a == appName || a == "*" {
			return true, nil
		}
	}
	return false, nil
}

// CheckEntitlement verifies that currentUsage is strictly below the tenant's plan limit for limitKey
// (or <= if limit is not set / <= 0). When the limit is reached or exceeded, it returns a 403
// *klar.Problem with code "planLimitExceeded".
func (p *Platform) CheckEntitlement(tenantID int64, limitKey string, currentUsage int64) error {
	return p.checkEntitlementDB(p.db, tenantID, limitKey, currentUsage)
}

func (p *Platform) checkEntitlementDB(db klar.DB, tenantID int64, limitKey string, currentUsage int64) error {
	if db == nil {
		db = p.db
	}
	var limitsRaw string
	err := db.QueryRow(
		`SELECT COALESCE(pl.limits_json, '{}')
		 FROM platform_tenants t
		 LEFT JOIN platform_plans pl ON pl.key = t.plan_key
		 WHERE t.id = ?`,
		tenantID,
	).Scan(&limitsRaw)
	if errors.Is(err, sql.ErrNoRows) {
		return &klar.Problem{
			Status:  http.StatusNotFound,
			Code:    "notFound",
			Message: "Tenant not found.",
			Fields:  map[string]string{},
		}
	}
	if err != nil {
		return err
	}
	var limits map[string]int64
	if err := json.Unmarshal([]byte(limitsRaw), &limits); err != nil {
		return fmt.Errorf("platform: invalid plan limits configuration: %w", err)
	}
	limit, has := limits[limitKey]
	if !has || limit <= 0 {
		return nil
	}
	if currentUsage >= limit {
		return &klar.Problem{
			Status:  http.StatusForbidden,
			Code:    "planLimitExceeded",
			Message: fmt.Sprintf("Plan limit exceeded for %s (%d/%d).", limitKey, currentUsage, limit),
			Fields:  map[string]string{},
		}
	}
	return nil
}

// UpsertFlag creates or updates a feature flag definition.
func (p *Platform) UpsertFlag(flag FeatureFlag) error {
	if flag.AppName == "" || flag.Key == "" {
		return fmt.Errorf("platform: flag appName and key are required")
	}
	if flag.RolloutPct < 0 || flag.RolloutPct > 100 {
		return fmt.Errorf("platform: rolloutPct must be between 0 and 100")
	}
	def := 0
	if flag.DefaultOn {
		def = 1
	}
	_, err := p.db.Exec(
		`INSERT INTO platform_flags(app_name, key, description, rollout_pct, default_on)
		 VALUES(?, ?, ?, ?, ?)
		 ON CONFLICT(app_name, key) DO UPDATE SET description=excluded.description, rollout_pct=excluded.rollout_pct, default_on=excluded.default_on`,
		flag.AppName, flag.Key, flag.Description, flag.RolloutPct, def,
	)
	return err
}

// SetFlagOverride sets an explicit per-tenant boolean override for a feature flag.
func (p *Platform) SetFlagOverride(appName, key string, tenantID int64, enabled bool) error {
	en := 0
	if enabled {
		en = 1
	}
	_, err := p.db.Exec(
		`INSERT INTO platform_flag_overrides(app_name, key, tenant_id, enabled)
		 VALUES(?, ?, ?, ?)
		 ON CONFLICT(app_name, key, tenant_id) DO UPDATE SET enabled=excluded.enabled`,
		appName, key, tenantID, en,
	)
	return err
}

// DeleteFlagOverride removes an explicit per-tenant override so the flag falls back to rollout/default.
func (p *Platform) DeleteFlagOverride(appName, key string, tenantID int64) error {
	_, err := p.db.Exec(
		`DELETE FROM platform_flag_overrides WHERE app_name=? AND key=? AND tenant_id=?`,
		appName, key, tenantID,
	)
	return err
}

// EvaluateFlag evaluates a feature flag for a tenant:
//  1. Explicit tenant override in platform_flag_overrides wins.
//  2. If rollout_pct > 0, deterministic FNV-1a 64-bit hash of (appName + ":" + key + ":" + tenantID) % 100 < rollout_pct.
//  3. Otherwise default_on (or false if the flag does not exist).
func (p *Platform) EvaluateFlag(appName, key string, tenantID int64) (bool, error) {
	var override int
	err := p.db.QueryRow(
		`SELECT enabled FROM platform_flag_overrides WHERE app_name=? AND key=? AND tenant_id=?`,
		appName, key, tenantID,
	).Scan(&override)
	if err == nil {
		return override != 0, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return false, err
	}

	var rolloutPct, defaultOn int
	err = p.db.QueryRow(
		`SELECT rollout_pct, default_on FROM platform_flags WHERE app_name=? AND key=?`,
		appName, key,
	).Scan(&rolloutPct, &defaultOn)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	if rolloutPct > 0 {
		h := fnv.New64a()
		_, _ = fmt.Fprintf(h, "%s:%s:%d", appName, key, tenantID)
		return (h.Sum64() % 100) < uint64(rolloutPct), nil
	}
	return defaultOn != 0, nil
}
