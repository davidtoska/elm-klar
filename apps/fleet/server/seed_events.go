package main

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"image"
	"image/color"
	"image/draw"
	"image/png"
	"strings"
	"time"
)

// seedEvents writes the tracking entries of recent orders, the messages to recipients, the
// eight generated pictures and a proof file row for every delivered order that needs proof.
func (sd *seeder) seedEvents() {
	evDays, msgDays := 90, 30
	if sd.spec.name == "small" {
		evDays, msgDays = 7, 8
	}
	evCut, msgCut := addDays(sd.today, -evDays), addDays(sd.today, -msgDays)
	keep := "o.number IN ('NF-100003','NF-100006','NF-100007')"
	actor := "CASE o.depot_id WHEN 1 THEN 'Dana Dispatcher' WHEN 2 THEN 'Bjørn Berg' ELSE 'System' END"
	ev := func(kind, at, actorExpr, detail, where string) {
		sd.exec(fmt.Sprintf(`INSERT INTO order_events(order_id,stop_id,at,kind,actor,detail)
			SELECT o.id,s.id,%s,'%s',%s,%s FROM stops s JOIN orders o ON o.id=s.order_id JOIN routes r ON r.id=s.route_id
			WHERE (s.day>=? OR %s) AND %s`, at, kind, actorExpr, detail, keep, where), evCut)
	}
	sd.exec(fmt.Sprintf(`INSERT INTO order_events(order_id,stop_id,at,kind,actor,detail)
		SELECT o.id,NULL,o.created_at,'created',%s,'Order '||o.number||' for '||o.customer_name FROM orders o WHERE o.due_on>=? OR %s`, actor, keep), evCut)
	ev("planned", "COALESCE(r.published_at,r.created_at)", actor, "'Put on route '||r.code", "1=1")
	ev("out", "r.started_at", "'System'", "'Route '||r.code||' left the depot'", "r.started_at IS NOT NULL")
	ev("arrived", "s.arrived_at", "COALESCE((SELECT name FROM drivers WHERE id=s.driver_id),'Driver')", "'Arrived at '||o.city", "s.arrived_at IS NOT NULL")
	ev("delivered", "s.completed_at", "COALESCE((SELECT name FROM drivers WHERE id=s.driver_id),'Driver')", "CASE o.service WHEN 'pickup' THEN s.parcels_done||' of '||o.parcels||' parcels collected' ELSE 'Received by '||s.recipient END", "s.status='delivered'")
	ev("partial", "s.completed_at", "COALESCE((SELECT name FROM drivers WHERE id=s.driver_id),'Driver')", "s.parcels_done||' of '||o.parcels||' parcels delivered'", "s.status='partial'")
	ev("failed", "s.completed_at", "COALESCE((SELECT name FROM drivers WHERE id=s.driver_id),'Driver')", "'Failed: '||s.failure_reason", "s.status='failed'")
	ev("skipped", "r.created_at", actor, "'Taken off route '||r.code", "s.status='skipped'")

	// Messages to recipients, in the order's language.
	win := "printf('%02d:%02d-%02d:%02d',o.window_from_min/60,o.window_from_min%60,o.window_to_min/60,o.window_to_min%60)"
	code := func(en, nb string) string {
		return fmt.Sprintf("||CASE WHEN o.delivery_code IS NULL THEN '' WHEN o.language='en' THEN ' %s '||o.delivery_code||'. Give it to the driver.' ELSE ' %s '||o.delivery_code||'. Gi den til sjåføren.' END", en, nb)
	}
	// the date as people read it, as messageDay writes it
	months := "CASE strftime('%m',o.due_on)"
	for m := time.January; m <= time.December; m++ {
		months += fmt.Sprintf(" WHEN '%02d' THEN '%s'", int(m), m)
	}
	dayEN := "CAST(strftime('%d',o.due_on) AS INTEGER)||' '||" + months + " END||' '||strftime('%Y',o.due_on)"
	dayNB := "strftime('%d.%m.%Y',o.due_on)"
	msg := func(template, at, cause, en, nb, where string) {
		sd.exec(fmt.Sprintf(`INSERT INTO order_messages(order_id,at,channel,template,recipient,body,cause)
			SELECT o.id,%s,CASE WHEN o.id%%4=0 AND c.email<>'' THEN 'email' ELSE 'sms' END,'%s',
			CASE WHEN o.id%%4=0 AND c.email<>'' THEN c.email ELSE o.recipient_phone END,
			CASE WHEN o.language='en' THEN %s ELSE %s END,'%s'
			FROM stops s JOIN orders o ON o.id=s.order_id JOIN routes r ON r.id=s.route_id JOIN customers c ON c.id=o.customer_id
			WHERE s.day>=? AND %s`, at, template, en, nb, cause, where), msgCut)
	}
	msg("planned", "COALESCE(r.published_at,r.created_at)", "routePublished",
		"'Your parcel '||o.number||' arrives '||"+dayEN+"||', '||"+win+"||'.'"+code("Your code is", "Din kode er"),
		"'Pakken din '||o.number||' kommer '||"+dayNB+"||', '||"+win+"||'.'"+code("Your code is", "Din kode er"), "r.status<>'draft'")
	msg("outForDelivery", "r.started_at", "routeOut",
		"'Your parcel '||o.number||' is out for delivery, expected '||"+win+"||'.'"+code("Your code is", "Din kode er"),
		"'Pakken din '||o.number||' er ute for levering, ventet '||"+win+"||'.'"+code("Your code is", "Din kode er"), "r.started_at IS NOT NULL")
	msg("delayed", "s.arrived_at", "estimateMoved",
		"'Your parcel '||o.number||' is delayed by about '||s.late_min||' minutes.'",
		"'Pakken din '||o.number||' er forsinket med ca. '||s.late_min||' minutter.'", "s.late_min>0 AND s.arrived_at IS NOT NULL")
	msg("failed", "s.completed_at", "stopFailed",
		"'We could not deliver '||o.number||' today. We will contact you about a new attempt.'",
		"'Vi fikk ikke levert '||o.number||' i dag. Vi tar kontakt om nytt forsøk.'", "s.status='failed'")
	msg("delivered", "s.completed_at", "stopDelivered",
		"'Your parcel '||o.number||' was delivered to '||s.recipient||'.'",
		"'Pakken din '||o.number||' ble levert til '||s.recipient||'.'", "s.status='delivered'")

	// Pictures and proof files.
	var shas []string
	for i := 0; i < 8; i++ {
		data := podPicture(i)
		sum := fmt.Sprintf("%x", sha256.Sum256(data))
		shas = append(shas, sum)
		sd.exec("INSERT INTO pod_blobs(sha256,content_type,size,data) VALUES(?,?,?,?)", sum, "image/png", len(data), data)
	}
	pick := func(shift int) string {
		var b strings.Builder
		b.WriteString("CASE (s.id+" + fmt.Sprint(shift) + ")%8")
		for i, sum := range shas {
			fmt.Fprintf(&b, " WHEN %d THEN '%s'", i, sum)
		}
		b.WriteString(" END")
		return b.String()
	}
	file := func(kind, name, shift, extra string) {
		sd.exec(fmt.Sprintf(`INSERT INTO pod_files(stop_id,order_id,kind,filename,sha256,uploaded_by,at)
			SELECT s.id,s.order_id,'%s','%s-'||s.id||'.png',%s,COALESCE((SELECT name FROM drivers WHERE id=s.driver_id),'Driver'),s.completed_at
			FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.status IN ('delivered','partial') AND o.pod_required=1 %s`, kind, name, shift, extra))
	}
	file("photo", "proof", pick(0), "")
	file("document", "signature", pick(1), "AND s.id%10=0")
}

// podPicture draws one of the eight 320 x 240 pictures: a door, a parcel on a step and a
// label, each in two tints.
func podPicture(i int) []byte {
	tints := []color.RGBA{{205, 220, 235, 255}, {235, 222, 200, 255}}
	img := image.NewRGBA(image.Rect(0, 0, 320, 240))
	bg := tints[i%2]
	draw.Draw(img, img.Bounds(), &image.Uniform{bg}, image.Point{}, draw.Src)
	rect := func(x0, y0, x1, y1 int, c color.RGBA) {
		draw.Draw(img, image.Rect(x0, y0, x1, y1), &image.Uniform{c}, image.Point{}, draw.Src)
	}
	dark := color.RGBA{60, 60, 70, 255}
	switch (i / 2) % 4 {
	case 0: // a door
		rect(110, 30, 210, 230, color.RGBA{120, 85, 60, 255})
		rect(120, 45, 200, 120, color.RGBA{140, 105, 80, 255})
		rect(190, 130, 198, 140, color.RGBA{220, 190, 90, 255})
	case 1: // a parcel on a step
		rect(0, 170, 320, 240, color.RGBA{150, 150, 150, 255})
		rect(80, 100, 220, 170, color.RGBA{190, 150, 100, 255})
		rect(145, 100, 155, 170, color.RGBA{230, 210, 170, 255})
	case 2: // a label
		rect(60, 50, 260, 190, color.RGBA{250, 250, 250, 255})
		for y := 70; y < 170; y += 20 {
			rect(80, y, 240-(y%3)*30, y+8, dark)
		}
	default: // a door with a parcel in front
		rect(100, 20, 220, 200, color.RGBA{90, 110, 95, 255})
		rect(130, 160, 210, 215, color.RGBA{190, 150, 100, 255})
	}
	// a little noise by index so every picture differs
	rect(8+i*4, 8, 16+i*4, 16, dark)
	var out bytes.Buffer
	_ = (&png.Encoder{CompressionLevel: png.BestCompression}).Encode(&out, img)
	return out.Bytes()
}
