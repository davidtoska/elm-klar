package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"fmt"
	"strconv"
	"strings"
)

// ---- passwords: PBKDF2-HMAC-SHA256 from the standard library ----

// pbkdf2Rounds is the cost; test files set it to 1000.
var pbkdf2Rounds = 100_000

func hashPassword(password string) string {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		panic(err)
	}
	return hashWithSalt(password, salt, pbkdf2Rounds)
}

func hashWithSalt(password string, salt []byte, iterations int) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, iterations, 32)
	if err != nil {
		panic(err)
	}
	return fmt.Sprintf("pbkdf2$%d$%s$%s", iterations, hex.EncodeToString(salt), hex.EncodeToString(key))
}

func verifyPassword(password, stored string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) != 4 || parts[0] != "pbkdf2" {
		return false
	}
	iterations, err := strconv.Atoi(parts[1])
	if err != nil {
		return false
	}
	salt, err := hex.DecodeString(parts[2])
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(hashWithSalt(password, salt, iterations)), []byte(stored)) == 1
}

// dummyHash is verified for unknown users so the response time does not tell
// whether an account exists.
func dummyHash() string {
	return hashWithSalt("not-a-password", []byte("0123456789abcdef"), pbkdf2Rounds)
}

// ---- roles and permissions ----

const (
	roleEmployee = "employee"
	roleManager  = "manager"
	roleHR       = "hr"
)

type permission struct {
	Key      string   `json:"key"`
	Resource string   `json:"resource"`
	Action   string   `json:"action"`
	Label    string   `json:"label"`
	Roles    []string `json:"roles"`
}

var allRoles = []string{roleEmployee, roleManager, roleHR}
var managerUp = []string{roleManager, roleHR}
var hrOnly = []string{roleHR}

// permissionTable is the single source of truth for authorization. Some
// permissions are further limited to the person's own record or team by the handlers.
var permissionTable = []permission{
	{"directory.view", "Directory", "view", "See the employee directory and departments", allRoles},
	{"profile.edit", "Employees", "edit", "Edit an employee record (employees: own contact details only)", allRoles},
	{"employees.create", "Employees", "create", "Create employees", hrOnly},
	{"compensation.view", "Compensation", "view", "See compensation (own for everyone, all for HR)", allRoles},
	{"leave.request", "Leave", "create", "Request and cancel own leave", allRoles},
	{"leave.view", "Leave", "view", "See own leave; managers their team; HR all", allRoles},
	{"leave.approve", "Leave", "approve", "Approve or reject leave of direct reports", managerUp},
	{"calendar.view", "Team calendar", "view", "See the team calendar", managerUp},
	{"reviews.view", "Reviews", "view", "See own reviews; managers their team; HR all", allRoles},
	{"reviews.write", "Reviews", "create", "Write and submit reviews", managerUp},
	{"onboarding.view", "Onboarding", "view", "See onboarding checklists", allRoles},
	{"onboarding.edit", "Onboarding", "edit", "Tick onboarding tasks of the team", managerUp},
	{"departments.edit", "Departments", "edit", "Create, change and delete departments", hrOnly},
	{"dashboard.view", "Dashboard", "view", "See the dashboard", managerUp},
	{"audit.view", "Audit log", "view", "See the audit log", hrOnly},
}

func can(role, key string) bool {
	for _, p := range permissionTable {
		if p.Key == key {
			for _, r := range p.Roles {
				if r == role {
					return true
				}
			}
			return false
		}
	}
	return false
}

func permissionsOf(role string) []string {
	out := []string{}
	for _, p := range permissionTable {
		if can(role, p.Key) {
			out = append(out, p.Key)
		}
	}
	return out
}

func (s *Server) permissionsHandler(q *req, db DB) (any, error) {
	roles := []map[string]string{
		{"id": roleEmployee, "label": "Employee"},
		{"id": roleManager, "label": "Manager"},
		{"id": roleHR, "label": "HR admin"},
	}
	return map[string]any{"roles": roles, "permissions": permissionTable}, nil
}
