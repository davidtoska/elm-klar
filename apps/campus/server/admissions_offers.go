package main

import (
	"fmt"
	"strings"
	"time"
)

// The writes of admissions that are not one move: the checklist of documents, offers to several, a lapsed
// offer and the places of a level.

// documentsPut is PUT /api/applications/{id}/documents: the day each document came, null for not received.
func (s *Server) documentsPut(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version   int64 `json:"version"`
		Documents []struct {
			Kind       string  `json:"kind"`
			ReceivedOn *string `json:"receivedOn"`
		} `json:"documents"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	p, err := c.editable(id, in.Version)
	if err != nil {
		return nil, err
	}
	v := c.Fields()
	today := schoolDate(c.Now())
	for i, d := range in.Documents {
		at := fmt.Sprintf("documents.%d", i)
		if !contains(documentKinds, d.Kind) {
			v.Add(at, "Unknown document.", "Ukjent dokument.")
		} else if d.ReceivedOn != nil {
			if _, err := time.Parse("2006-01-02", *d.ReceivedOn); err != nil {
				v.Add(at, "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
			} else if *d.ReceivedOn > today {
				v.Add(at, "The day has not come yet.", "Dagen har ikke kommet ennå.")
			}
		} else if contains([]string{"reviewing", "interview", "waitlisted", "offered", "accepted"}, p.Stage) {
			v.Add(at, "A document cannot be taken back once the application is reviewed.", "Et dokument kan ikke fjernes når søknaden er til vurdering.")
		}
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	for _, d := range in.Documents {
		if _, err = c.DB.Exec(`INSERT INTO application_documents(application_id,kind,received_on) VALUES(?,?,?) ON CONFLICT(application_id,kind) DO UPDATE SET received_on=excluded.received_on`, id, d.Kind, d.ReceivedOn); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE applications SET version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("application.documents", "application", id, fmt.Sprintf("Documents of application %s updated", p.Number), in.Documents); err != nil {
		return nil, err
	}
	return c.applicationView(id)
}

// bulkOffer is POST /api/applications/offer: all or nothing. Every applicant must stand in Interview or
// Waitlisted with a score, in one intake and level, and there must be a place for each.
func (s *Server) bulkOffer(c *Ctx) (any, error) {
	var in struct {
		IDs      []int64 `json:"ids"`
		Versions []int64 `json:"versions"` // of the applicants the person looked at, in the same order; may be left out
		Note     string  `json:"decisionNote"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	v := c.Fields()
	if len(in.IDs) == 0 || len(in.IDs) > maxBoardCards {
		v.Add("ids", "Choose 1 to 200 applicants.", "Velg 1 til 200 søkere.")
	}
	if len(in.Versions) > 0 && len(in.Versions) != len(in.IDs) {
		v.Add("versions", "Give one version for each applicant.", "Oppgi én versjon for hver søker.")
	}
	if in.Note == "" {
		v.Add("decisionNote", "Say why the places are offered.", "Skriv hvorfor plassene tilbys.")
	} else if len([]rune(in.Note)) > 1000 {
		v.Add("decisionNote", "At most 1,000 characters.", "Høyst 1 000 tegn.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	var list []application
	seen := map[int64]bool{}
	for i, id := range in.IDs {
		if seen[id] {
			continue
		}
		seen[id] = true
		p, err := c.loadApplication(id)
		if err != nil {
			return nil, err
		}
		if !stageAllowed(p.Stage, stageOffered) {
			from := stageName(p.Stage)
			return nil, c.Fail(409, "invalidTransition", fmt.Sprintf("%s is in %s; only Interview and Waitlisted can be offered a place.", p.name(), from[0]),
				fmt.Sprintf("%s står i %s; bare Intervju og Venteliste kan få tilbud.", p.name(), from[1]))
		}
		if len(in.Versions) > 0 && in.Versions[i] != p.Version {
			return nil, changedFirst(c, "application", p)
		}
		if p.Score == nil {
			return nil, c.Invalid("ids", p.name()+" has no score yet.", p.name()+" har ingen poengsum ennå.")
		}
		if len(list) > 0 && (p.IntakeYearID != list[0].IntakeYearID || p.YearLevel != list[0].YearLevel) {
			return nil, c.Invalid("ids", "Choose applicants of one year level.", "Velg søkere til ett trinn.")
		}
		list = append(list, p)
	}
	if err := c.roomForOffers(list[0].IntakeYearID, list[0].YearLevel, len(list)); err != nil {
		return nil, err
	}
	for _, p := range list {
		if err := c.stageNeeds(&p, &stageIn{Stage: stageOffered, DecisionNote: &in.Note}); err != nil {
			return nil, err
		}
		if err := c.setStage(p, stageOffered, maxBoardCards, ""); err != nil {
			return nil, err
		}
	}
	return map[string]any{"offered": len(list)}, nil
}

// applicationLapse withdraws an offer nobody answered in time; the place is free again.
func (s *Server) applicationLapse(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int64 `json:"version"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	p, err := c.editable(id, in.Version)
	if err != nil {
		return nil, err
	}
	if !p.Lapsed {
		return nil, c.Fail(409, "offerNotLapsed", "The offer has not run out.", "Tilbudet er ikke utløpt.")
	}
	if err = c.setStage(p, "withdrawn", maxBoardCards, c.Say("The offer ran out on ", "Tilbudet gikk ut ")+*p.OfferExpires); err != nil {
		return nil, err
	}
	return c.applicationView(id)
}

// intakePut changes the places of one level; never below the places already promised.
func (s *Server) intakePut(c *Ctx) (any, error) {
	var in struct {
		Version   int64 `json:"version"`
		YearID    int64 `json:"yearId"`
		YearLevel int   `json:"yearLevel"`
		Places    int   `json:"places"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	places, version, err := intakePlaces(c.DB, in.YearID, in.YearLevel)
	if err != nil {
		return nil, err
	}
	if version == 0 {
		return nil, c.Invalid("yearLevel", "Unknown intake.", "Ukjent opptak.")
	}
	taken, err := placesTaken(c.DB, in.YearID, in.YearLevel)
	if err != nil {
		return nil, err
	}
	if in.Places < taken || in.Places > 400 {
		return nil, c.Invalid("places", fmt.Sprintf("From %d (already promised) to 400.", taken), fmt.Sprintf("Fra %d (allerede lovet bort) til 400.", taken))
	}
	if in.Version != version {
		return nil, changedFirst(c, "intake", map[string]any{"places": places, "version": version})
	}
	if _, err = c.DB.Exec(`UPDATE intakes SET places=?,version=version+1 WHERE academic_year_id=? AND year_level=?`, in.Places, in.YearID, in.YearLevel); err != nil {
		return nil, err
	}
	if err = c.Audit("intake.update", "intake", in.YearID, fmt.Sprintf("Year %d: %d places, was %d", in.YearLevel, in.Places, places), nil); err != nil {
		return nil, err
	}
	return map[string]any{"places": in.Places, "version": version + 1}, nil
}
