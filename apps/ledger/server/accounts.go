package main

import (
	"database/sql"
	"regexp"
	"strings"
	"unicode/utf8"
)

// Account is one node of the chart of accounts.
type Account struct {
	ID         int64  `json:"id"`
	Code       string `json:"code"`
	Name       string `json:"name"`
	Kind       string `json:"kind"`
	ParentID   *int64 `json:"parentId"`
	ParentName string `json:"parentName"`
	Postable   bool   `json:"postable"`
	Active     bool   `json:"active"`
	Revision   int    `json:"version"`
	Balance    int64  `json:"balance"` // base currency, debit minus credit
	Children   int    `json:"children"`
	NameNb     string `json:"nameNb"`
	VatCode    string `json:"vatCode"`
	SystemKey  string `json:"systemKey"`
}

const accountExtra = `,a.name_nb,a.vat_code,a.system_key`

// accountCols selects an account with its balance; dated adds a placeholder for "up to and
// including this date".
func accountCols(dated bool) string {
	cond := ""
	if dated {
		cond = " AND l.entry_date<=?"
	}
	return `a.id,a.code,a.name,a.kind,a.parent_id,COALESCE(p.name,''),a.postable,a.active,a.version,
  COALESCE((SELECT SUM(l.base_debit-l.base_credit) FROM journal_lines l WHERE l.account_id=a.id` + cond + `),0),
  (SELECT COUNT(*) FROM accounts k WHERE k.parent_id=a.id)` + accountExtra
}

var accountColumns = accountCols(false)

const accountFrom = `accounts a LEFT JOIN accounts p ON p.id=a.parent_id`

func scanAccount(rows interface{ Scan(...any) error }) (*Account, error) {
	var a Account
	var postable, active int
	if err := rows.Scan(&a.ID, &a.Code, &a.Name, &a.Kind, &a.ParentID, &a.ParentName, &postable, &active, &a.Revision, &a.Balance, &a.Children, &a.NameNb, &a.VatCode, &a.SystemKey); err != nil {
		return nil, err
	}
	a.Postable, a.Active = postable == 1, active == 1
	return &a, nil
}

func listAccounts(c *Ctx) (any, error) {
	l := &listSpec{
		columns:     `a.id,a.code,a.name,a.kind,a.parent_id,COALESCE(p.name,''),a.postable,a.active,a.version,0,0` + accountExtra,
		from:        accountFrom,
		sorts:       map[string]string{"code": "a.code", "name": "a.name COLLATE NOCASE", "kind": "a.kind"},
		defaultSort: "code", defaultDir: "asc",
	}
	l.like(c.str("q"), "a.code", "a.name")
	if c.oneOf("kind", accountKinds...) {
		l.and("a.kind = ?", c.str("kind"))
	}
	if c.oneOf("active", "true", "false") {
		l.and("a.active = ?", boolInt(c.str("active") == "true"))
	}
	if c.oneOf("postable", "true", "false") {
		l.and("a.postable = ?", boolInt(c.str("postable") == "true"))
	}
	return c.paged(l, func(r *sql.Rows) (any, error) { return scanAccount(r) })
}

// accountTree returns every account with its balance; the client builds the tree from parentId.
func accountTree(c *Ctx) (any, error) {
	var args []any
	dated := false
	if at := c.str("at"); at != "" {
		if !validDate(at) {
			c.badParam("at", "Enter a date as YYYY-MM-DD.", "Skriv datoen som ÅÅÅÅ-MM-DD.")
		} else {
			dated = true
			args = append(args, at)
		}
	}
	if err := c.bad.err(); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT `+accountCols(dated)+` FROM `+accountFrom+` ORDER BY a.code`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []*Account{}
	for rows.Next() {
		a, err := scanAccount(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return map[string]any{"items": out}, rows.Err()
}

func loadAccount(db DB, id int64) (*Account, error) {
	a, err := scanAccount(db.QueryRow(`SELECT `+accountColumns+` FROM `+accountFrom+` WHERE a.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That account does not exist.")
	}
	return a, err
}

func getAccount(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadAccount(c.db, id)
}

type accountInput struct {
	Code     string `json:"code"`
	Name     string `json:"name"`
	Kind     string `json:"kind"`
	ParentID *int64 `json:"parentId"`
	Postable *bool  `json:"postable"`
	Active   *bool  `json:"active"`
	Revision int    `json:"version"`
}

var codePattern = regexp.MustCompile(`^[0-9]{4,6}$`)

// validateAccount checks the input against the other accounts; self is 0 for a new account.
func validateAccount(db DB, in *accountInput, self int64) (fieldErrors, error) {
	v := fieldErrors{}
	in.Code, in.Name = strings.TrimSpace(in.Code), strings.TrimSpace(in.Name)
	if !codePattern.MatchString(in.Code) {
		v.add("code", "Use 4 to 6 digits.")
	} else {
		var other int64
		err := db.QueryRow(`SELECT id FROM accounts WHERE code=? AND id<>?`, in.Code, self).Scan(&other)
		if err == nil {
			v.add("code", "Another account already uses this code.")
		} else if err != sql.ErrNoRows {
			return nil, err
		}
	}
	if in.Name == "" {
		v.add("name", "Enter a name.")
	} else if utf8.RuneCountInString(in.Name) > 80 {
		v.add("name", "Use at most 80 characters.")
	}
	switch in.Kind {
	case "asset", "liability", "equity", "revenue", "expense":
	default:
		v.add("kind", "Choose asset, liability, equity, revenue or expense.")
	}
	if in.ParentID != nil {
		var kind string
		var postable int
		err := db.QueryRow(`SELECT kind,postable FROM accounts WHERE id=?`, *in.ParentID).Scan(&kind, &postable)
		switch {
		case err == sql.ErrNoRows:
			v.add("parentId", "The parent account does not exist.")
		case err != nil:
			return nil, err
		case postable == 1:
			v.add("parentId", "A parent must be a header account that cannot be posted to.")
		case in.Kind != "" && kind != in.Kind:
			v.add("kind", "The kind must match the parent account ("+kind+").")
		}
		if self != 0 && err == nil {
			// Walk up from the parent; reaching self would make a cycle.
			for cur := in.ParentID; cur != nil; {
				if *cur == self {
					v.add("parentId", "An account cannot sit below itself.")
					break
				}
				var next *int64
				if err := db.QueryRow(`SELECT parent_id FROM accounts WHERE id=?`, *cur).Scan(&next); err != nil {
					break
				}
				cur = next
			}
		}
	}
	return v, nil
}

func createAccount(c *Ctx) (any, error) {
	var in accountInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v, err := validateAccount(c.db, &in, 0)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	postable := in.Postable == nil || *in.Postable
	res, err := c.db.Exec(`INSERT INTO accounts(code,name,kind,parent_id,postable,active,created_at) VALUES(?,?,?,?,?,1,?)`,
		in.Code, in.Name, in.Kind, in.ParentID, boolInt(postable), c.stamp())
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("account.create", "account", id, in.Code+" "+in.Name); err != nil {
		return nil, err
	}
	c.status = 201
	return loadAccount(c.db, id)
}

func updateAccount(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in accountInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadAccount(c.db, id)
	if err != nil {
		return nil, err
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this account. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	v, err := validateAccount(c.db, &in, id)
	if err != nil {
		return nil, err
	}
	postable := cur.Postable
	if in.Postable != nil {
		postable = *in.Postable
	}
	if postable && cur.Children > 0 {
		v.add("postable", "An account with children is a header and cannot be posted to.")
	}
	if !postable && cur.Postable {
		var lines int
		if err := c.db.QueryRow(`SELECT COUNT(*) FROM journal_lines WHERE account_id=?`, id).Scan(&lines); err != nil {
			return nil, err
		}
		if lines > 0 {
			v.add("postable", "This account has postings and must stay postable.")
		}
	}
	active := cur.Active
	if in.Active != nil {
		active = *in.Active
	}
	if cur.SystemKey != "" && (!active || !postable) {
		return nil, fail(409, "systemAccount", "This account is used by the system and cannot be deactivated or made a header.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	if _, err := c.db.Exec(`UPDATE accounts SET code=?,name=?,kind=?,parent_id=?,postable=?,active=?,version=version+1 WHERE id=?`,
		in.Code, in.Name, in.Kind, in.ParentID, boolInt(postable), boolInt(active), id); err != nil {
		return nil, err
	}
	if err := c.audit("account.update", "account", id, in.Code+" "+in.Name); err != nil {
		return nil, err
	}
	return loadAccount(c.db, id)
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}
