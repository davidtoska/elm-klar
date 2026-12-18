package platform

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// AccessScope is the record-level visibility scope for a single permission (Level 3).
// Scopes are ordered from narrowest to widest: own < team < department < all.
type AccessScope string

const (
	ScopeNone       AccessScope = ""
	ScopeOwn        AccessScope = "own"
	ScopeTeam       AccessScope = "team"
	ScopeDepartment AccessScope = "department"
	ScopeAll        AccessScope = "all"
)

// ValidScope reports whether s is a valid record-level scope.
func ValidScope(s AccessScope) bool {
	switch s {
	case ScopeOwn, ScopeTeam, ScopeDepartment, ScopeAll:
		return true
	default:
		return false
	}
}

func scopeRank(s AccessScope) int {
	switch s {
	case ScopeOwn:
		return 1
	case ScopeTeam:
		return 2
	case ScopeDepartment:
		return 3
	case ScopeAll:
		return 4
	default:
		return 0
	}
}

func maxScope(a, b AccessScope) AccessScope {
	if scopeRank(b) > scopeRank(a) {
		return b
	}
	return a
}

// Access is the resolved 3-level authorization context for one (user, tenant, app) request.
type Access struct {
	UserID       int64                  `json:"userId"`
	TenantID     int64                  `json:"tenantId"`
	AppName      string                 `json:"appName"`
	HasAppAccess bool                   `json:"hasAppAccess"`
	IsAdmin      bool                   `json:"isAdmin"`
	Department   string                 `json:"department"`
	Team         string                 `json:"team"`
	Roles        []string               `json:"roles"`
	Permissions  map[string]AccessScope `json:"permissions"`
}

// Can reports whether the user holds permission in this (tenant, app).
func (a *Access) Can(permission string) bool {
	if a == nil || !a.HasAppAccess {
		return false
	}
	if a.IsAdmin && len(a.Permissions) == 0 {
		return true
	}
	scope, ok := a.Permissions[permission]
	return ok && scopeRank(scope) > 0
}

// ScopeOf returns the effective record-level scope for permission, or ScopeNone if denied.
func (a *Access) ScopeOf(permission string) AccessScope {
	if a == nil || !a.HasAppAccess {
		return ScopeNone
	}
	if a.IsAdmin && len(a.Permissions) == 0 {
		return ScopeAll
	}
	return a.Permissions[permission]
}

// PermissionList returns the sorted list of granted permission names.
func (a *Access) PermissionList() []string {
	if a == nil {
		return nil
	}
	out := make([]string, 0, len(a.Permissions))
	for k := range a.Permissions {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// ResolveAccess computes the 3-level effective access for (tenantID, userID, appName):
//   - Level 1: tenant has appName enabled AND tenant's plan allows appName AND user has active
//     membership and at least one role applicable to appName (direct, via group, or wildcard admin).
//   - Level 2: union of permissions from user's direct roles and group roles in (tenant, app),
//     bounded by the mounted app's declared permissions.
//   - Level 3: record-level scope per permission (own < team < department < all; widest wins).
func (p *Platform) ResolveAccess(tenantID, userID int64, appName string) (*Access, error) {
	return p.resolveAccess(tenantID, userID, appName, false, nil)
}

func (p *Platform) resolveAccess(tenantID, userID int64, appName string, isAPIKey bool, keyScopes []string) (*Access, error) {
	return p.resolveAccessDB(p.db, tenantID, userID, appName, isAPIKey, keyScopes)
}

func (p *Platform) resolveAccessDB(db klar.DB, tenantID, userID int64, appName string, isAPIKey bool, keyScopes []string) (*Access, error) {
	if db == nil {
		db = p.db
	}
	acc := &Access{
		UserID:      userID,
		TenantID:    tenantID,
		AppName:     appName,
		Roles:       []string{},
		Permissions: map[string]AccessScope{},
	}

	if isAPIKey && len(keyScopes) == 0 {
		return acc, nil
	}

	// Level 1a: verify active membership.
	var status, dept, team string
	err := db.QueryRow(
		`SELECT status, department, team FROM platform_memberships WHERE tenant_id=? AND user_id=?`,
		tenantID, userID,
	).Scan(&status, &dept, &team)
	if errors.Is(err, sql.ErrNoRows) {
		return acc, nil
	}
	if err != nil {
		return nil, err
	}
	if status != "active" {
		return acc, nil
	}
	acc.Department = dept
	acc.Team = team

	// Level 1b: verify tenant has app enabled and plan allows it.
	var enabled int
	err = db.QueryRow(
		`SELECT enabled FROM platform_tenant_apps WHERE tenant_id=? AND app_name=?`,
		tenantID, appName,
	).Scan(&enabled)
	if errors.Is(err, sql.ErrNoRows) || enabled == 0 {
		return acc, nil
	}
	if err != nil {
		return nil, err
	}
	allowedByPlan, err := p.planAllowsAppDB(db, tenantID, appName)
	if err != nil {
		return nil, err
	}
	if !allowedByPlan {
		return acc, nil
	}

	// Declared permissions of mounted app (if mounted and non-empty).
	declaredPerms := p.declaredAppPermissions(appName)
	declaredSet := map[string]bool{}
	for _, perm := range declaredPerms {
		declaredSet[perm] = true
	}

	// Fetch all roles assigned to user directly OR via groups for this (tenant, app) or wildcard '*'.
	rows, err := db.Query(`
		SELECT DISTINCT r.id, r.app_name, r.name, r.permissions_json, r.scopes_json, r.is_admin
		FROM platform_roles r
		WHERE r.tenant_id = ?
		  AND (r.app_name = ? OR (r.app_name = '*' AND r.is_admin = 1))
		  AND (
		    r.id IN (SELECT role_id FROM platform_member_roles WHERE tenant_id = ? AND user_id = ?)
		    OR r.id IN (
		      SELECT gr.role_id
		      FROM platform_group_roles gr
		      JOIN platform_group_members gm ON gm.group_id = gr.group_id
		      JOIN platform_groups g ON g.id = gm.group_id
		      WHERE g.tenant_id = ? AND gm.user_id = ?
		    )
		  )
		ORDER BY r.id`,
		tenantID, appName, tenantID, userID, tenantID, userID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	roleCount := 0
	for rows.Next() {
		var roleID int64
		var roleApp, roleName, permsRaw, scopesRaw string
		var isAdmin int
		if err := rows.Scan(&roleID, &roleApp, &roleName, &permsRaw, &scopesRaw, &isAdmin); err != nil {
			return nil, err
		}
		roleCount++
		acc.Roles = append(acc.Roles, roleName)

		var perms []string
		_ = json.Unmarshal([]byte(permsRaw), &perms)
		var scopes map[string]string
		_ = json.Unmarshal([]byte(scopesRaw), &scopes)

		if isAdmin != 0 {
			acc.IsAdmin = true
			// Admin role grants every declared permission of the app with ScopeAll.
			for _, dp := range declaredPerms {
				acc.Permissions[dp] = ScopeAll
			}
		}

		for _, perm := range perms {
			if len(declaredSet) > 0 && !declaredSet[perm] {
				continue
			}
			sc := AccessScope(scopes[perm])
			if !ValidScope(sc) {
				if wild, ok := scopes["*"]; ok && ValidScope(AccessScope(wild)) {
					sc = AccessScope(wild)
				} else if isAdmin != 0 {
					sc = ScopeAll
				} else {
					sc = ScopeOwn
				}
			}
			acc.Permissions[perm] = maxScope(acc.Permissions[perm], sc)
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	if roleCount == 0 {
		return acc, nil
	}

	// If authenticated via a scoped API key, fail closed on empty scopes and intersect permissions with keyScopes.
	if isAPIKey {
		if len(keyScopes) == 0 {
			return &Access{
				UserID:       userID,
				TenantID:     tenantID,
				AppName:      appName,
				HasAppAccess: false,
				Roles:        []string{},
				Permissions:  map[string]AccessScope{},
			}, nil
		}
		keySet := map[string]bool{}
		hasWildcard := false
		for _, ks := range keyScopes {
			if ks == "*" {
				hasWildcard = true
				break
			}
			keySet[ks] = true
		}
		if !hasWildcard {
			acc.IsAdmin = false
			for perm := range acc.Permissions {
				if !keySet[perm] {
					delete(acc.Permissions, perm)
				}
			}
			acc.HasAppAccess = len(acc.Permissions) > 0
			return acc, nil
		}
	}

	acc.HasAppAccess = true
	return acc, nil
}

// IsTenantAdmin reports whether userID is an active tenant administrator in tenantID.
func (p *Platform) IsTenantAdmin(tenantID, userID int64) (bool, error) {
	var count int
	err := p.db.QueryRow(`
		SELECT COUNT(*)
		FROM platform_memberships m
		JOIN platform_roles r ON r.tenant_id = m.tenant_id
		WHERE m.tenant_id = ? AND m.user_id = ? AND m.status = 'active'
		  AND r.is_admin = 1
		  AND (r.app_name = '*' OR r.app_name = 'account')
		  AND (
		    r.id IN (SELECT role_id FROM platform_member_roles WHERE tenant_id = ? AND user_id = ?)
		    OR r.id IN (
		      SELECT gr.role_id
		      FROM platform_group_roles gr
		      JOIN platform_group_members gm ON gm.group_id = gr.group_id
		      JOIN platform_groups g ON g.id = gm.group_id
		      WHERE g.tenant_id = ? AND gm.user_id = ?
		    )
		  )`,
		tenantID, userID, tenantID, userID, tenantID, userID,
	).Scan(&count)
	if err != nil {
		return false, err
	}
	return count > 0, nil
}

// activeTenantAdminIDs returns the set of active user IDs who hold a tenant admin role in tenantID.
func (p *Platform) activeTenantAdminIDs(db klar.DB, tenantID int64) ([]int64, error) {
	return p.activeAdminIDsQuery(db, tenantID, `(r.app_name = '*' OR r.app_name = 'account')`)
}

// activeWildcardAdminIDs returns the set of active user IDs who hold a full wildcard '*' admin role in tenantID.
func (p *Platform) activeWildcardAdminIDs(db klar.DB, tenantID int64) ([]int64, error) {
	return p.activeAdminIDsQuery(db, tenantID, `r.app_name = '*'`)
}

func (p *Platform) activeAdminIDsQuery(db klar.DB, tenantID int64, appFilter string) ([]int64, error) {
	if db == nil {
		db = p.db
	}
	rows, err := db.Query(`
		SELECT DISTINCT m.user_id
		FROM platform_memberships m
		JOIN platform_users u ON u.id = m.user_id
		JOIN platform_roles r ON r.tenant_id = m.tenant_id
		WHERE m.tenant_id = ? AND m.status = 'active'
		  AND u.disabled_at IS NULL AND u.locked_at IS NULL
		  AND r.is_admin = 1
		  AND `+appFilter+`
		  AND (
		    r.id IN (SELECT role_id FROM platform_member_roles WHERE tenant_id = ? AND user_id = m.user_id)
		    OR r.id IN (
		      SELECT gr.role_id
		      FROM platform_group_roles gr
		      JOIN platform_group_members gm ON gm.group_id = gr.group_id
		      JOIN platform_groups g ON g.id = gm.group_id
		      WHERE g.tenant_id = ? AND gm.user_id = m.user_id
		    )
		  )
		ORDER BY m.user_id`,
		tenantID, tenantID, tenantID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

var safeColRe = regexp.MustCompile(`^[a-zA-Z_][a-zA-Z0-9_]*(\.[a-zA-Z_][a-zA-Z0-9_]*)?$`)

func isSafeCol(col string) bool {
	return col == "" || safeColRe.MatchString(col)
}

// ScopeFilter returns a SQL WHERE clause fragment and bind arguments implementing Level-3
// record-level access control for permission, plugging straight into klar.List.Where(...)
// and single-record SQL lookups.
//
// Column names must be simple SQL identifiers (e.g. "owner_id" or "o.owner_id").
// When allowed is false, whereSQL is "1=0" so even an unchecked caller fails closed.
func ScopeFilter(access *Access, permission, ownerCol, teamCol, deptCol string) (whereSQL string, args []any, allowed bool) {
	if access == nil || !access.HasAppAccess || !access.Can(permission) {
		return "1=0", nil, false
	}
	if !isSafeCol(ownerCol) || !isSafeCol(teamCol) || !isSafeCol(deptCol) {
		return "1=0", nil, false
	}
	switch access.ScopeOf(permission) {
	case ScopeAll:
		return "1=1", nil, true
	case ScopeDepartment:
		if deptCol != "" && access.Department != "" {
			if ownerCol != "" && access.UserID > 0 {
				return fmt.Sprintf("(%s = ? OR %s = ?)", deptCol, ownerCol), []any{access.Department, access.UserID}, true
			}
			return fmt.Sprintf("%s = ?", deptCol), []any{access.Department}, true
		}
		if ownerCol != "" && access.UserID > 0 {
			return fmt.Sprintf("%s = ?", ownerCol), []any{access.UserID}, true
		}
		return "1=0", nil, false
	case ScopeTeam:
		if teamCol != "" && access.Team != "" {
			if ownerCol != "" && access.UserID > 0 {
				return fmt.Sprintf("(%s = ? OR %s = ?)", teamCol, ownerCol), []any{access.Team, access.UserID}, true
			}
			return fmt.Sprintf("%s = ?", teamCol), []any{access.Team}, true
		}
		if ownerCol != "" && access.UserID > 0 {
			return fmt.Sprintf("%s = ?", ownerCol), []any{access.UserID}, true
		}
		return "1=0", nil, false
	case ScopeOwn:
		if ownerCol != "" && access.UserID > 0 {
			return fmt.Sprintf("%s = ?", ownerCol), []any{access.UserID}, true
		}
		return "1=0", nil, false
	default:
		return "1=0", nil, false
	}
}

// ApplyScopeFilter adds ScopeFilter's WHERE condition directly to a klar.List.
// It returns whether the user is allowed to perform permission at all.
func ApplyScopeFilter(l *klar.List, access *Access, permission, ownerCol, teamCol, deptCol string) bool {
	where, args, ok := ScopeFilter(access, permission, ownerCol, teamCol, deptCol)
	l.Where(where, args...)
	return ok
}
