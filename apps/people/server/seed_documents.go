package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
)

// seedDocuments writes readable text files made from each person's own record: a contract
// for everyone in the full seed (the first 28 people in the small one), certificates with an
// issuer and an expiry, proof of identity and signed policies. Employee 20 also has a note
// that is not for the employee.
func seedDocuments(tx *sql.Tx, today string) error {
	full := count(tx, `SELECT COUNT(*) FROM employees`) > 1000
	insert, err := tx.Prepare(`INSERT INTO documents(employee_id,category,title,file_name,mime,size,sha256,content,expires_on,for_employee,uploaded_by,uploaded_at) VALUES(?,?,?,?,'text/plain; charset=utf-8',?,?,?,?,?,23,?)`)
	if err != nil {
		return err
	}
	defer insert.Close()
	rows, err := tx.Query(`SELECT e.id,e.number,e.first_name||' '||e.last_name,e.title,d.name,e.location,e.hire_date,e.notice_months,e.fte_percent,e.employment_type
		FROM employees e JOIN departments d ON d.id=e.department_id ORDER BY e.id`)
	if err != nil {
		return err
	}
	type person struct {
		id                                                     int64
		number, name, title, department, location, hired, kind string
		notice, fte                                            int
	}
	var people []person
	for rows.Next() {
		var p person
		if err := rows.Scan(&p.id, &p.number, &p.name, &p.title, &p.department, &p.location, &p.hired, &p.notice, &p.fte, &p.kind); err != nil {
			rows.Close()
			return err
		}
		people = append(people, p)
	}
	rows.Close()
	add := func(p person, category, title, file, text, expires, day string, mine bool) error {
		if day > today {
			day = dayShift(today, -7)
		}
		sum := sha256.Sum256([]byte(text))
		_, err := insert.Exec(p.id, category, title, file, len(text), hex.EncodeToString(sum[:]), []byte(text), expires, boolInt(mine), day+"T08:00:00Z")
		return err
	}
	for _, p := range people {
		if !full && p.id > 28 {
			break
		}
		contract := fmt.Sprintf("EMPLOYMENT CONTRACT\n\nBetween Nordvik Group AS and %s (employee number %s).\n\nPosition: %s\nDepartment: %s\nPlace of work: %s\nEmployment type: %s, %d %% of full time\nStart date: %s\nNotice period: %d months\n\nThe employee handbook is part of this contract.\n\nFor Nordvik Group AS: ____________________\n%s: ____________________\n",
			p.name, p.number, p.title, p.department, p.location, p.kind, p.fte, p.hired, p.notice, p.name)
		if err := add(p, "contract", "Employment contract", "employment-contract-"+p.number+".txt", contract, "", p.hired, true); err != nil {
			return err
		}
		if (full && p.id%2 == 0) || p.id == 20 || p.id == 11 {
			// 20 expires inside the 60-day filter, 11 has expired; the full seed spreads three years.
			issued, expires := dayShift(today, -int(p.id*37%700)-30), ""
			expires = dayShift(issued, 1095)
			switch p.id {
			case 20:
				issued, expires = dayShift(today, -690), dayShift(today, 40)
			case 11:
				issued, expires = dayShift(today, -740), dayShift(today, -10)
			}
			text := fmt.Sprintf("CERTIFICATE\n\nFirst aid at work, 12 hours\n\nIssued to: %s\nIssued by: Nordvik Safety Training\nIssued on: %s\nValid until: %s\n", p.name, issued, expires)
			if err := add(p, "certificate", "First aid at work", "first-aid-"+p.number+".txt", text, expires, issued, true); err != nil {
				return err
			}
		}
		if full && p.id%3 == 0 {
			text := fmt.Sprintf("IDENTITY CHECK\n\nThe passport of %s was shown in person at %s and checked against the national register.\nNo copy of the passport is kept.\n", p.name, p.location)
			if err := add(p, "identity", "Identity check", "identity-check-"+p.number+".txt", text, "", p.hired, true); err != nil {
				return err
			}
		}
		if full && p.id%14 < 5 {
			text := fmt.Sprintf("CODE OF CONDUCT\n\n%s has read the code of conduct of Nordvik Group AS and agrees to follow it.\n\nSigned: %s\n", p.name, p.name)
			if err := add(p, "policy", "Code of conduct, signed", "code-of-conduct-"+p.number+".txt", text, "", p.hired, true); err != nil {
				return err
			}
		}
		if p.id == 20 {
			text := fmt.Sprintf("REFERENCE CHECK\n\nTwo former managers of %s were called. Both would hire again.\n", p.name)
			if err := add(p, "other", "Reference check", "reference-check-"+p.number+".txt", text, "", p.hired, false); err != nil {
				return err
			}
		}
	}
	return nil
}
