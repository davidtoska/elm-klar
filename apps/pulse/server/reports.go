package main

import (
	"sort"
	"strconv"
	"time"
)

// The two reports (plan screen 31, X10). Each answer holds the tiles, the chart series and the table
// rows of one report, all computed from one set of rows read once, so they cannot disagree.

const maxReportMonths = 24

// reportRange reads from and to (days, both included). Without them the range is the last 30 days
// ending today. It answers 422 on `from` when the range runs backwards or is longer than 24 months.
func (c *Ctx) reportRange() (from, to time.Time, err error) {
	fromS, err := c.Date("from")
	if err != nil {
		return from, to, err
	}
	toS, err := c.Date("to")
	if err != nil {
		return from, to, err
	}
	today := parseDay(c.Now().UTC().Format("2006-01-02"))
	to = today
	if toS != "" {
		to = parseDay(toS)
	}
	from = to.AddDate(0, 0, -29)
	if fromS != "" {
		from = parseDay(fromS)
	}
	switch {
	case from.After(to):
		return from, to, c.invalid(map[string]string{"from": c.Say("The start must be on or before the end.", "Starten må være samme dag som slutten eller før.")})
	case from.Before(to.AddDate(0, -maxReportMonths, 0)):
		return from, to, c.invalid(map[string]string{"from": c.Say("The range can be 24 months at most.", "Perioden kan være høyst 24 måneder.")})
	}
	return from, to, nil
}

func dayText(t time.Time) string { return t.Format("2006-01-02") }

// weekStart is the Monday (ISO week) of a day.
func weekStart(t time.Time) time.Time { return t.AddDate(0, 0, -((int(t.Weekday()) + 6) % 7)) }

func meanSeconds(xs []int64) *int64 {
	if len(xs) == 0 {
		return nil
	}
	var sum int64
	for _, x := range xs {
		sum += x
	}
	m := sum / int64(len(xs))
	return &m
}

func medianSeconds(xs []int64) *int64 {
	if len(xs) == 0 {
		return nil
	}
	s := append([]int64(nil), xs...)
	sort.Slice(s, func(i, j int) bool { return s[i] < s[j] })
	m := s[len(s)/2]
	if len(s)%2 == 0 {
		m = (s[len(s)/2-1] + s[len(s)/2]) / 2
	}
	return &m
}

type reliabilityTiles struct {
	Incidents     int    `json:"incidents"`
	MTTASeconds   *int64 `json:"mttaSeconds"`
	MTTRSeconds   *int64 `json:"mttrSeconds"`
	ImpactMinutes int64  `json:"impactMinutes"`
}

type reliabilityWeek struct {
	Start       string `json:"start"`
	Sev1        int    `json:"sev1"`
	Sev2        int    `json:"sev2"`
	Sev3        int    `json:"sev3"`
	Sev4        int    `json:"sev4"`
	Total       int    `json:"total"`
	MTTASeconds *int64 `json:"mttaSeconds"`
	MTTRSeconds *int64 `json:"mttrSeconds"`
}

type reliabilityService struct {
	Key           string `json:"key"`
	Name          string `json:"name"`
	Incidents     int    `json:"incidents"`
	ImpactMinutes int64  `json:"impactMinutes"`
	MTTRSeconds   *int64 `json:"mttrSeconds"`
}

type reliabilityReport struct {
	From     string               `json:"from"`
	To       string               `json:"to"`
	Tiles    reliabilityTiles     `json:"tiles"`
	Weeks    []reliabilityWeek    `json:"weeks"`
	Services []reliabilityService `json:"services"`
}

// reliability builds the report from the incidents opened in the range (merged ones count under the
// incident they were merged into). Impact is the time from opening to resolution, or to now.
func (c *Ctx) reliability() (*reliabilityReport, error) {
	from, to, err := c.reportRange()
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT i.severity,s.key,s.name,i.opened_at,i.acked_at,i.resolved_at FROM incidents i JOIN services s ON s.id=i.service_id
WHERE i.merged_into_id IS NULL AND i.opened_at>=? AND i.opened_at<? ORDER BY i.opened_at,i.id`, stamp(from), stamp(to.AddDate(0, 0, 1)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	now := c.Now().UTC()
	r := &reliabilityReport{From: dayText(from), To: dayText(to), Weeks: []reliabilityWeek{}, Services: []reliabilityService{}}
	type bucket struct{ ack, res []int64 }
	weekAt := map[string]int{}
	var wb []bucket
	for w := weekStart(from); !w.After(to); w = w.AddDate(0, 0, 7) {
		weekAt[dayText(w)] = len(r.Weeks)
		r.Weeks = append(r.Weeks, reliabilityWeek{Start: dayText(w)})
		wb = append(wb, bucket{})
	}
	var ack, res []int64
	svcAt := map[string]int{}
	var sb []bucket
	for rows.Next() {
		var sev, key, name, opened string
		var acked, resolved *string
		if err = rows.Scan(&sev, &key, &name, &opened, &acked, &resolved); err != nil {
			return nil, err
		}
		at := parseStamp(opened)
		end := now
		if resolved != nil {
			end = parseStamp(*resolved)
		}
		minutes := int64(0)
		if end.After(at) {
			minutes = int64(end.Sub(at) / time.Minute)
		}
		wi := weekAt[dayText(weekStart(at.UTC()))]
		w := &r.Weeks[wi]
		switch sev {
		case "sev1":
			w.Sev1++
		case "sev2":
			w.Sev2++
		case "sev3":
			w.Sev3++
		default:
			w.Sev4++
		}
		w.Total++
		si, ok := svcAt[key]
		if !ok {
			si = len(r.Services)
			svcAt[key] = si
			r.Services = append(r.Services, reliabilityService{Key: key, Name: name})
			sb = append(sb, bucket{})
		}
		sv := &r.Services[si]
		sv.Incidents++
		sv.ImpactMinutes += minutes
		r.Tiles.Incidents++
		r.Tiles.ImpactMinutes += minutes
		if acked != nil {
			d := int64(parseStamp(*acked).Sub(at) / time.Second)
			ack = append(ack, d)
			wb[wi].ack = append(wb[wi].ack, d)
		}
		if resolved != nil {
			d := int64(end.Sub(at) / time.Second)
			res = append(res, d)
			wb[wi].res = append(wb[wi].res, d)
			sb[si].res = append(sb[si].res, d)
		}
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	r.Tiles.MTTASeconds, r.Tiles.MTTRSeconds = meanSeconds(ack), meanSeconds(res)
	for i := range r.Weeks {
		r.Weeks[i].MTTASeconds, r.Weeks[i].MTTRSeconds = meanSeconds(wb[i].ack), meanSeconds(wb[i].res)
	}
	for i := range r.Services {
		r.Services[i].MTTRSeconds = meanSeconds(sb[i].res)
	}
	sort.SliceStable(r.Services, func(i, j int) bool {
		a, b := r.Services[i], r.Services[j]
		if a.Incidents != b.Incidents {
			return a.Incidents > b.Incidents
		}
		return a.Name < b.Name
	})
	return r, nil
}

// getReliability is GET /reports/reliability.
func (s *Server) getReliability(c *Ctx) (any, error) { return c.reliability() }

func secondsText(v *int64) string {
	if v == nil {
		return ""
	}
	return strconv.FormatInt(*v, 10)
}

// exportReliability is GET /reports/reliability/export.csv: the table of services, one row each.
func (s *Server) exportReliability(c *Ctx) (any, error) {
	r, err := c.reliability()
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "report", "reliability", "Exported the reliability report", map[string]any{"rows": len(r.Services)}); err != nil {
		return nil, err
	}
	w := c.csvWriter("pulse-reliability-"+r.From+"-"+r.To+".csv", []string{c.Say("Key", "Nøkkel"), c.Say("Service", "Tjeneste"), c.Say("Incidents", "Hendelser"), c.Say("Minutes of impact", "Minutter med påvirkning"), c.Say("MTTR (seconds)", "MTTR (sekunder)")})
	for _, sv := range r.Services {
		_ = w.Write([]string{csvCell(sv.Key), csvCell(sv.Name), strconv.Itoa(sv.Incidents), strconv.FormatInt(sv.ImpactMinutes, 10), secondsText(sv.MTTRSeconds)})
	}
	return w.file(), nil
}

type noiseTiles struct {
	Firings       int    `json:"firings"`
	Rules         int    `json:"rules"`
	Paged         int    `json:"paged"`
	MedianSeconds *int64 `json:"medianSeconds"`
}

type noiseDay struct {
	Date    string `json:"date"`
	Firings int    `json:"firings"`
}

type noiseRule struct {
	ID               int64  `json:"id"`
	Name             string `json:"name"`
	Firings          int    `json:"firings"`
	Paged            int    `json:"paged"`
	MedianSeconds    *int64 `json:"medianSeconds"`
	RecoveredQuickly int    `json:"recoveredQuickly"`
}

type noiseReport struct {
	From  string      `json:"from"`
	To    string      `json:"to"`
	Tiles noiseTiles  `json:"tiles"`
	Days  []noiseDay  `json:"days"`
	Rules []noiseRule `json:"rules"`
}

// alertNoise builds the report from the events into `firing` in the range. A firing "paged" when it
// opened or joined an incident; its time firing runs to the next event out of firing for the same
// rule and service (none yet: it is still firing and counts in no median).
func (c *Ctx) alertNoise() (*noiseReport, error) {
	from, to, err := c.reportRange()
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT e.rule_id,r.name,e.at,e.incident_id IS NOT NULL,
(SELECT n.at FROM alert_events n WHERE n.rule_id=e.rule_id AND n.service_id=e.service_id AND n.id>e.id AND n.from_state='firing' ORDER BY n.id LIMIT 1)
FROM alert_events e JOIN alert_rules r ON r.id=e.rule_id
WHERE e.to_state='firing' AND e.at>=? AND e.at<? ORDER BY e.at,e.id`, stamp(from), stamp(to.AddDate(0, 0, 1)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	r := &noiseReport{From: dayText(from), To: dayText(to), Days: []noiseDay{}, Rules: []noiseRule{}}
	dayAt := map[string]int{}
	for d := from; !d.After(to); d = d.AddDate(0, 0, 1) {
		dayAt[dayText(d)] = len(r.Days)
		r.Days = append(r.Days, noiseDay{Date: dayText(d)})
	}
	ruleAt := map[int64]int{}
	var all []int64
	var per [][]int64
	for rows.Next() {
		var id int64
		var name, at string
		var paged bool
		var ended *string
		if err = rows.Scan(&id, &name, &at, &paged, &ended); err != nil {
			return nil, err
		}
		start := parseStamp(at)
		r.Days[dayAt[dayText(start.UTC())]].Firings++
		i, ok := ruleAt[id]
		if !ok {
			i = len(r.Rules)
			ruleAt[id] = i
			r.Rules = append(r.Rules, noiseRule{ID: id, Name: name})
			per = append(per, nil)
		}
		ru := &r.Rules[i]
		ru.Firings++
		r.Tiles.Firings++
		if paged {
			ru.Paged++
			r.Tiles.Paged++
		}
		if ended != nil {
			d := int64(parseStamp(*ended).Sub(start) / time.Second)
			per[i] = append(per[i], d)
			all = append(all, d)
			if d < 300 {
				ru.RecoveredQuickly++
			}
		}
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	for i := range r.Rules {
		r.Rules[i].MedianSeconds = medianSeconds(per[i])
	}
	r.Tiles.Rules, r.Tiles.MedianSeconds = len(r.Rules), medianSeconds(all)
	sort.SliceStable(r.Rules, func(i, j int) bool {
		a, b := r.Rules[i], r.Rules[j]
		if a.Firings != b.Firings {
			return a.Firings > b.Firings
		}
		return a.Name < b.Name
	})
	return r, nil
}

// getAlertNoise is GET /reports/alerts; it also needs alert.read, which report.read does not give.
func (s *Server) getAlertNoise(c *Ctx) (any, error) {
	if !c.User.Can("alert.read") {
		return nil, c.Fail(403, "forbidden", "You do not have access to this.", "Du har ikke tilgang til dette.")
	}
	return c.alertNoise()
}

// exportAlertNoise is GET /reports/alerts/export.csv: the table of rules, one row each.
func (s *Server) exportAlertNoise(c *Ctx) (any, error) {
	if !c.User.Can("alert.read") {
		return nil, c.Fail(403, "forbidden", "You do not have access to this.", "Du har ikke tilgang til dette.")
	}
	r, err := c.alertNoise()
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "report", "alerts", "Exported the alert noise report", map[string]any{"rows": len(r.Rules)}); err != nil {
		return nil, err
	}
	w := c.csvWriter("pulse-alert-noise-"+r.From+"-"+r.To+".csv", []string{c.Say("Rule", "Regel"), c.Say("Firings", "Utløsninger"), c.Say("Paged", "Varslet"), c.Say("Median seconds firing", "Median sekunder i utløst"), c.Say("Recovered under 5 minutes", "Friskmeldt på under 5 minutter")})
	for _, ru := range r.Rules {
		_ = w.Write([]string{csvCell(ru.Name), strconv.Itoa(ru.Firings), strconv.Itoa(ru.Paged), secondsText(ru.MedianSeconds), strconv.Itoa(ru.RecoveredQuickly)})
	}
	return w.file(), nil
}
