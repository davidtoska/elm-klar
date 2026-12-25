package main

import (
	"fmt"
	"time"
)

// Messages to the recipient (plan section 5.4). Nothing is sent: recordMessage writes one
// order_messages row, in the order's language, in the transaction of its cause. The templates
// are Go constants in both languages.

// msgArgs are the facts a template may use.
type msgArgs struct {
	EstimateMin int    // outForDelivery: the stop's estimate as a minute of the day, -1 = use the window
	Minutes     int    // delayed
	NewAttempt  string // failed: the date of the new attempt, "" when there is none yet
	Recipient   string // delivered: who received it
	Reattempt   bool   // failed: the order already has its new date and window (F14 newAttempt)
	Rest        bool   // failed: some of the parcels were delivered, the message is about the others
}

// outMessage is a message as it is written: nothing is sent.
type outMessage struct{ Channel, To, Body string }

func clock(min int) string { return fmt.Sprintf("%02d:%02d", min/60, min%60) }

// dayWord names a due date relative to today.
func dayWord(day, today, lang string) string {
	switch day {
	case today:
		return pick(lang, "today", "i dag")
	case nextDay(today):
		return pick(lang, "tomorrow", "i morgen")
	}
	return messageDay(day, lang) + ","
}

// recordMessage writes the message of a template for an order. The delivery code is part of
// planned and outForDelivery when the order has one.
func recordMessage(db querier, orderID int64, template string, now time.Time, cause string, a msgArgs) error {
	m, err := messageFor(db, orderID, template, now, a)
	if err != nil {
		return err
	}
	_, err = db.Exec("INSERT INTO order_messages(order_id,at,channel,template,recipient,body,cause) VALUES(?,?,?,?,?,?,?)",
		orderID, stamp(now), m.Channel, template, m.To, m.Body, cause)
	return err
}

// messageFor makes the text of a template for an order without writing it (the resolution
// "inform the recipient" shows it first).
func messageFor(db querier, orderID int64, template string, now time.Time, a msgArgs) (outMessage, error) {
	var number, lang, dueOn, phone, name, email string
	var code *string
	var from, to int
	if err := db.QueryRow(`SELECT o.number,o.language,o.due_on,o.window_from_min,o.window_to_min,o.recipient_phone,o.recipient_name,o.delivery_code,c.email
		FROM orders o JOIN customers c ON c.id=o.customer_id WHERE o.id=?`, orderID).Scan(&number, &lang, &dueOn, &from, &to, &phone, &name, &code, &email); err != nil {
		return outMessage{}, err
	}
	today := now.In(osloZone()).Format("2006-01-02")
	suffix := ""
	if code != nil {
		suffix = pick(lang, " Your code is "+*code+". Give it to the driver.", " Din kode er "+*code+". Gi den til sjåføren.")
	}
	var body string
	switch template {
	case "planned":
		body = pick(lang, fmt.Sprintf("Your parcel %s arrives %s %s-%s.", number, dayWord(dueOn, today, lang), clock(from), clock(to)),
			fmt.Sprintf("Pakken din %s kommer %s %s-%s.", number, dayWord(dueOn, today, lang), clock(from), clock(to))) + suffix
	case "outForDelivery":
		lo, hi := from, to
		if a.EstimateMin >= 0 {
			lo = a.EstimateMin / 30 * 30
			hi = lo + 30
		}
		body = pick(lang, fmt.Sprintf("Your parcel %s is out for delivery, expected %s-%s.", number, clock(lo), clock(hi)),
			fmt.Sprintf("Pakken din %s er ute for levering, ventet %s-%s.", number, clock(lo), clock(hi))) + suffix
	case "delayed":
		body = pick(lang, fmt.Sprintf("Your parcel %s is delayed by about %d minutes.", number, a.Minutes),
			fmt.Sprintf("Pakken din %s er forsinket med ca. %d minutter.", number, a.Minutes))
	case "failed":
		if a.Reattempt {
			a.NewAttempt = dayWord(dueOn, today, lang) + " " + clock(from) + "-" + clock(to)
		}
		if a.NewAttempt != "" {
			body = pick(lang, fmt.Sprintf("We could not deliver %s today. A new attempt is planned for %s.", number, a.NewAttempt),
				fmt.Sprintf("Vi fikk ikke levert %s i dag. Nytt forsøk er planlagt %s.", number, a.NewAttempt))
			if a.Rest {
				body = pick(lang, fmt.Sprintf("The rest of %s is still to be delivered. A new attempt is planned for %s.", number, a.NewAttempt),
					fmt.Sprintf("Resten av %s er ikke levert ennå. Nytt forsøk er planlagt %s.", number, a.NewAttempt))
			}
		} else {
			body = pick(lang, fmt.Sprintf("We could not deliver %s today. We will contact you about a new attempt.", number),
				fmt.Sprintf("Vi fikk ikke levert %s i dag. Vi tar kontakt om nytt forsøk.", number))
		}
	case "delivered":
		body = pick(lang, fmt.Sprintf("Your parcel %s was delivered to %s.", number, a.Recipient),
			fmt.Sprintf("Pakken din %s ble levert til %s.", number, a.Recipient))
	default:
		return outMessage{}, fmt.Errorf("unknown message template %q", template)
	}
	channel, to2 := "sms", phone
	if phone == "" && email != "" {
		channel, to2 = "email", email
	}
	return outMessage{channel, to2, body}, nil
}
