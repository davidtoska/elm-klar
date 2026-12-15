package main

import "database/sql"

// splitGross splits an amount that includes VAT: net = round(gross * 10000 / (10000 + rate)),
// rounded half away from zero, and tax = gross - net (plan 3.4). Amounts are minor units and
// may be negative.
func splitGross(gross, rateBp int64) (net, tax int64) {
	neg := gross < 0
	g := gross
	if neg {
		g = -g
	}
	den := 10000 + rateBp
	net = (g*10000 + den/2) / den
	if neg {
		net = -net
	}
	return net, gross - net
}

// taxOnNet is the tax on a net amount (reverse-charge codes): round(net * rate / 10000),
// half away from zero.
func taxOnNet(net, rateBp int64) int64 {
	if net < 0 {
		return -((-net*rateBp + 5000) / 10000)
	}
	return (net*rateBp + 5000) / 10000
}

// vatInfo is what the posting rules need to know about a VAT code.
type vatInfo struct {
	Code      string
	RateBp    int64
	Direction string // output, input, reverse, none
	Account   int64  // the VAT account, 0 for none
	Reverse   int64  // the account that carries the reverse-charge output, 0 for none
}

// loadVat reads an active VAT code; found is false when it does not exist.
func loadVat(db DB, code string) (v vatInfo, found bool, err error) {
	var acc, rev *int64
	err = db.QueryRow(`SELECT code,rate_bp,direction,account_id,reverse_account_id FROM vat_codes WHERE code=? AND active=1`, code).
		Scan(&v.Code, &v.RateBp, &v.Direction, &acc, &rev)
	if err != nil {
		if err == sql.ErrNoRows {
			return v, false, nil
		}
		return v, false, err
	}
	if acc != nil {
		v.Account = *acc
	}
	if rev != nil {
		v.Reverse = *rev
	}
	return v, true, nil
}

// fitsAccount says whether a VAT code may be put on an account of the kind: output VAT on
// revenue, input VAT and reverse charge on costs and assets. Codes without tax fit anywhere.
func (v vatInfo) fitsAccount(kind string) bool {
	switch v.Direction {
	case "output":
		return kind == "revenue"
	case "input":
		return kind == "expense" || kind == "asset"
	case "reverse":
		return kind == "expense" || kind == "asset"
	}
	return true
}
