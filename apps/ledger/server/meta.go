package main

// currencies and VAT rates the client offers; the server validates against the same lists.
// accountKinds are the five kinds of account, in the order of the chart.
var accountKinds = []string{"asset", "liability", "equity", "revenue", "expense"}

var currencies = []string{"NOK", "EUR", "USD", "SEK", "GBP", "DKK"}
var vatRatesBp = []int{0, 1200, 1500, 2500}

func validCurrency(code string) bool {
	for _, c := range currencies {
		if c == code {
			return true
		}
	}
	return false
}

func meta(c *Ctx) (any, error) {
	type vatRow struct {
		Code      string `json:"code"`
		Name      string `json:"name"`
		NameNb    string `json:"nameNb"`
		RateBp    int    `json:"rateBp"`
		Direction string `json:"direction"`
		Account   string `json:"account"`
		Reverse   string `json:"reverseAccount"`
		Group     string `json:"returnGroup"`
		Active    bool   `json:"active"`
	}
	vrows, err := c.db.Query(`SELECT v.code,v.name,v.name_nb,v.rate_bp,v.direction,COALESCE(a.code,''),COALESCE(r.code,''),v.return_group,v.active
FROM vat_codes v LEFT JOIN accounts a ON a.id=v.account_id LEFT JOIN accounts r ON r.id=v.reverse_account_id ORDER BY CAST(v.code AS INTEGER)`)
	if err != nil {
		return nil, err
	}
	defer vrows.Close()
	codes := []vatRow{}
	for vrows.Next() {
		var v vatRow
		var active int
		if err := vrows.Scan(&v.Code, &v.Name, &v.NameNb, &v.RateBp, &v.Direction, &v.Account, &v.Reverse, &v.Group, &active); err != nil {
			return nil, err
		}
		v.Active = active == 1
		codes = append(codes, v)
	}
	if err := vrows.Err(); err != nil {
		return nil, err
	}
	type chartRow struct {
		ID       int64  `json:"id"`
		Code     string `json:"code"`
		Name     string `json:"name"`
		NameNb   string `json:"nameNb"`
		Kind     string `json:"kind"`
		ParentID *int64 `json:"parentId"`
		Postable bool   `json:"postable"`
		Active   bool   `json:"active"`
		System   bool   `json:"system"`
		VatCode  string `json:"vatCode"`
	}
	arows, err := c.db.Query(`SELECT id,code,name,name_nb,kind,parent_id,postable,active,system_key<>'',vat_code FROM accounts ORDER BY code`)
	if err != nil {
		return nil, err
	}
	defer arows.Close()
	accounts := []chartRow{}
	for arows.Next() {
		var a chartRow
		var postable, active, system int
		if err := arows.Scan(&a.ID, &a.Code, &a.Name, &a.NameNb, &a.Kind, &a.ParentID, &postable, &active, &system, &a.VatCode); err != nil {
			return nil, err
		}
		a.Postable, a.Active, a.System = postable == 1, active == 1, system == 1
		accounts = append(accounts, a)
	}
	if err := arows.Err(); err != nil {
		return nil, err
	}
	co, err := loadCompany(c.db)
	if err != nil {
		return nil, err
	}
	return map[string]any{"company": co, "baseCurrency": "NOK", "currencies": currencies, "vatRatesBp": vatRatesBp,
		"accountKinds": accountKinds, "vatCodes": codes, "roles": roles, "today": c.today, "chart": accounts}, nil
}
