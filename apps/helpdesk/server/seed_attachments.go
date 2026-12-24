package main

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"strings"
	"time"
)

func init() {
	extraSeedAreas = append(extraSeedAreas, seedArea{name: "attachments", version: 1, run: seedAttachments})
}

// seedAttachments puts a file on 400 recent customer messages (40 in the small seed), in
// turn a screenshot, a log and an export, and one of each on demo fixtures. The pictures are
// a handful drawn once and used again; everything is synthetic.
func seedAttachments(db DB, _ time.Time, cfg seedSize) error {
	want := 400
	if cfg.Tickets <= smallSeed.Tickets {
		want = 40
	}
	type target struct {
		message, ticket int64
		at, reason      string
	}
	rows, err := db.Query(`SELECT m.id,m.ticket_id,m.created_at,COALESCE(tp.name,'') FROM messages m JOIN tickets t ON t.id=m.ticket_id LEFT JOIN topics tp ON tp.id=t.topic_id
	  WHERE m.author_kind='customer' ORDER BY t.subject IN (?,?) DESC, m.created_at DESC, m.id DESC LIMIT ?`, fixChargedTwice, fixWebhookSig, want)
	if err != nil {
		return err
	}
	var targets []target
	for rows.Next() {
		var t target
		if err = rows.Scan(&t.message, &t.ticket, &t.at, &t.reason); err != nil {
			rows.Close()
			return err
		}
		targets = append(targets, t)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	var shots [][]byte
	for i := 0; i < 6; i++ {
		shot, err := seedScreenshot(i)
		if err != nil {
			return err
		}
		shots = append(shots, shot)
	}
	for i, t := range targets {
		name, kind, body := "", "", []byte(nil)
		switch i % 3 {
		case 0:
			name, kind, body = fmt.Sprintf("screenshot-%d.png", 1+i%9), "image/png", shots[i/3%len(shots)]
		case 1:
			name, kind, body = "portal-log.txt", "text/plain", seedLog(i, t.at, t.reason)
		default:
			name, kind, body = "export-"+t.at[:10]+".csv", "text/csv", seedExport(i, t.at)
		}
		if _, err = db.Exec(`INSERT INTO attachments(ticket_id,message_id,name,mime,size,bytes,uploaded_by,created_at) VALUES(?,?,?,?,?,?,NULL,?)`,
			t.ticket, t.message, name, kind, len(body), body, t.at); err != nil {
			return err
		}
	}
	return nil
}

// seedScreenshot draws a small page of the billing portal: a bar, a menu, lines of a table
// and a red notice whose place differs from picture to picture.
func seedScreenshot(n int) ([]byte, error) {
	const w, h = 480, 270
	colors := color.Palette{color.RGBA{246, 247, 249, 255}, color.RGBA{60, 44, 92, 255}, color.RGBA{226, 229, 235, 255}, color.RGBA{255, 255, 255, 255},
		color.RGBA{170, 178, 190, 255}, color.RGBA{196, 49, 60, 255}, color.RGBA{253, 232, 233, 255}}
	img := image.NewPaletted(image.Rect(0, 0, w, h), colors)
	box := func(x, y, bw, bh int, c uint8) {
		for j := y; j < y+bh && j < h; j++ {
			for i := x; i < x+bw && i < w; i++ {
				img.SetColorIndex(i, j, c)
			}
		}
	}
	box(0, 0, w, 26, 1)
	box(12, 9, 70, 8, 3)
	box(0, 26, 96, h-26, 2)
	for i := 0; i < 6; i++ {
		box(12, 44+i*22, 50+(i*13+n*7)%28, 6, 4)
	}
	box(112, 42, 352, 212, 3)
	box(124, 54, 130, 10, 1)
	for i := 0; i < 7; i++ {
		y := 78 + i*24
		box(124, y, 60+(i*31+n*17)%50, 6, 4)
		box(224, y, 80+(i*19+n*11)%40, 6, 4)
		box(400, y, 44, 6, 4)
		box(124, y+14, 328, 1, 2)
	}
	y := 72 + n*24
	box(120, y, 336, 20, 6)
	box(120, y, 4, 20, 5)
	box(132, y+7, 180, 6, 5)
	var out bytes.Buffer
	err := png.Encode(&out, img)
	return out.Bytes(), err
}

func seedLog(i int, at, reason string) []byte {
	var b strings.Builder
	fmt.Fprintf(&b, "Tindra portal log, exported %s\nReason: %s\n\n", at[:10], reason)
	for line := 0; line < 14; line++ {
		level, text := "INFO ", "request completed"
		if line%5 == 3 {
			level, text = "ERROR", "upstream answered 502, will retry"
		}
		fmt.Fprintf(&b, "%s 09:%02d:%02d %s req-%06d %s\n", at[:10], (i+line)%60, (i*7+line*13)%60, level, 104729*(i+1)%900000+line, text)
	}
	return []byte(b.String())
}

func seedExport(i int, at string) []byte {
	var b strings.Builder
	b.WriteString("invoice,date,plan,amount\n")
	for line := 0; line < 12; line++ {
		fmt.Fprintf(&b, "T-%05d,%s,%s,%d.00\n", 20000+i*12+line, at[:10], []string{"Standard", "Business", "Enterprise"}[(i+line)%3], 490+(i*line*35)%2500)
	}
	return []byte(b.String())
}
