package main

import (
	"fmt"
	"math/rand/v2"
	"strings"
)

// The words of the seeded conversations (plan section 3, "Content"). Every ticket gets its own
// small random stream (so the main seed stream, and with it every distribution the shape test
// asserts, does not move), one of five arcs, and lines picked from pools of at least four
// English and three Norwegian phrasings. Slots: {inv} {amt} {plan} {err} {month} (from the
// topic text), {name} the customer's first name, {agent} the agent's first name,
// {resolution} the topic's closing line.

type phrases struct{ en, nb []string }

var linePools = map[string]phrases{
	"ack": {
		en: []string{"Thanks for getting in touch. I am looking into this now and will come back to you shortly.", "Thank you for the details. I have picked this up and will update you as soon as I know more.", "I have your message and have started checking the logs for your account.", "Thanks, this is clear. Give me a few minutes to look at what happened on our side."},
		nb: []string{"Takk for henvendelsen. Jeg ser på saken nå og kommer tilbake til deg snart.", "Takk for detaljene. Jeg har tatt saken og gir beskjed så snart jeg vet mer.", "Jeg har meldingen din og har begynt å sjekke loggene for kontoen deres."},
	},
	"ask": {
		en: []string{"Could you tell us which account this concerns and when it started?", "To narrow this down, can you send the exact time of the last failure and a screenshot?", "Which user were you signed in as, and does it happen for colleagues too?", "Can you confirm the organisation number on the account and the reference you see on screen?"},
		nb: []string{"Kan du si hvilken konto dette gjelder og når det startet?", "For å avgrense feilen: kan du sende klokkeslettet for siste feil og et skjermbilde?", "Hvilken bruker var du logget inn som, og skjer det for kollegaer også?"},
	},
	"answer": {
		en: []string{"Here is the information you asked for. Let me know if you need more.", "It is the main account, and it started on Monday morning. A colleague sees the same.", "I attached what I could find. The reference on screen is the one in my first message.", "Yes, the same happens for two of my colleagues. Screenshot and times are below."},
		nb: []string{"Her er informasjonen du ba om. Si fra om dere trenger mer.", "Det er hovedkontoen, og det startet mandag morgen. En kollega ser det samme.", "Jeg la ved det jeg fant. Referansen på skjermen er den fra første melding."},
	},
	"resolve": {
		en: []string{"{resolution} Please try again and tell us if it still fails.", "Good news: {resolution} I will keep the ticket open for a day in case anything comes back.", "We found the cause. {resolution}", "I have looked into it. {resolution} Let me know if you see anything odd."},
		nb: []string{"{resolution} Prøv igjen og si fra hvis det fortsatt feiler.", "Gode nyheter: {resolution} Jeg lar saken stå åpen en dag i tilfelle noe dukker opp igjen.", "Vi fant årsaken. {resolution}"},
	},
	"wait": {
		en: []string{"This needs our payment provider to check one thing. I will follow up as soon as they answer.", "I have passed this to our engineers and will come back with their findings.", "We are waiting for the vendor to confirm. Nothing is needed from your side for now.", "The fix depends on a third party. I will write again tomorrow with the status."},
		nb: []string{"Her må betalingsleverandøren sjekke noe. Jeg følger opp så snart de svarer.", "Jeg har sendt dette videre til utviklerne og kommer tilbake med funnene deres.", "Vi venter på bekreftelse fra leverandøren. Du trenger ikke gjøre noe nå."},
	},
	"chase": {
		en: []string{"Any news? This is blocking our team.", "Just checking in. Is there an update on this?", "We have a deadline on Friday, so any progress would help.", "Still waiting on this. Can someone give us an estimate?"},
		nb: []string{"Noe nytt? Dette stopper teamet vårt.", "Bare en purring. Finnes det en oppdatering?", "Vi har frist på fredag, så alle framskritt hjelper."},
	},
	"thanks": {
		en: []string{"Works now, thank you for the quick answer!", "Perfect, that fixed it. Thanks a lot.", "Thank you, all good on our side.", "Great, confirmed here too. Appreciate the help."},
		nb: []string{"Det virker nå, takk for raskt svar!", "Perfekt, det løste seg. Tusen takk.", "Takk, alt er i orden hos oss."},
	},
	"reopen": {
		en: []string{"Thanks, but it started again this morning. Can you look once more?", "That did not hold. The same error is back after an hour.", "I tried it and it still fails for one of our users.", "It worked for a day and now the problem is back."},
		nb: []string{"Takk, men det startet igjen i morges. Kan dere se på det en gang til?", "Det holdt ikke. Samme feil er tilbake etter en time.", "Jeg prøvde, og det feiler fortsatt for en av brukerne våre."},
	},
	"reopenReply": {
		en: []string{"Sorry about that. I have reopened the ticket and asked engineering to look at the logs again.", "Thanks for telling us. I am taking another look and will confirm what changed since yesterday.", "That is not the outcome we wanted. I have checked again and found a second cause.", "Understood, the first fix was only partial. I am working on the rest now."},
		nb: []string{"Beklager det. Jeg har åpnet saken igjen og bedt utviklerne se på loggene på nytt.", "Takk for beskjeden. Jeg ser på det en gang til og bekrefter hva som har endret seg siden i går.", "Det var ikke utfallet vi ønsket. Jeg har sjekket på nytt og funnet en årsak til."},
	},
	"escalate": {
		en: []string{"I have escalated this to our engineers because it affects more than one customer.", "This is now with the second line. I will stay on it and update you today.", "Escalated to the on-call engineer. They will contact you if they need anything.", "I raised the priority and handed the details to engineering."},
		nb: []string{"Jeg har eskalert dette til utviklerne fordi det rammer flere kunder.", "Saken ligger nå hos andrelinje. Jeg følger den og oppdaterer deg i dag.", "Eskalert til utvikleren på vakt. De tar kontakt hvis de trenger noe."},
	},
	"close": {
		en: []string{"Glad to help. I will mark this as solved; reply here if anything comes back.", "You are welcome. Closing this for now, and we are here if it returns.", "Happy to hear it. I am setting the ticket to solved.", "Thanks for confirming. I will solve the ticket now."},
		nb: []string{"Hyggelig å hjelpe. Jeg setter saken til løst; svar her hvis noe dukker opp igjen.", "Bare hyggelig. Jeg avslutter saken nå, og vi er her hvis det kommer tilbake.", "Godt å høre. Jeg setter saken til løst."},
	},
	"noteMisc": {
		en: []string{"Checked the logs: the failing calls all come from one region.", "Customer is on a larger plan. Handle with care.", "Duplicate of an earlier ticket from the same organisation.", "Reproduced on our side with the same account."},
		nb: []string{"Sjekket loggene: alle feilende kall kommer fra én region.", "Kunden har en større plan. Ta det forsiktig.", "Reprodusert hos oss med samme konto."},
	},
	"noteVendor": {
		en: []string{"Waiting for the payment provider, case opened with them.", "Vendor asked for the raw request. Sent it, now waiting.", "Provider confirmed an incident on their side, no ETA yet.", "Chased the vendor twice; they promise an answer tomorrow."},
		nb: []string{"Venter på betalingsleverandøren, sak opprettet hos dem.", "Leverandøren ba om rå forespørsel. Sendt, venter.", "Leverandøren bekrefter hendelse hos seg, ingen tidsestimat ennå."},
	},
	"noteEscalate": {
		en: []string{"Escalated to engineering, ticket linked in the incident channel.", "Second customer reports the same. Raising priority.", "Root cause is a regression from last week's release.", "On-call engineer is looking at it, patch expected today."},
		nb: []string{"Eskalert til utvikling, saken er lenket i hendelseskanalen.", "Kunde nummer to melder det samme. Hever prioriteten.", "Årsaken er en regresjon fra forrige ukes utgivelse."},
	},
}

var agentGreetings = phrases{
	en: []string{"Hi {name},", "Hello {name},", "Dear {name},", "Hi {name}, thanks for your patience."},
	nb: []string{"Hei {name},", "Hallo {name},", "Hei {name}, takk for tålmodigheten."},
}
var agentSignoffs = phrases{
	en: []string{"Best regards,", "Kind regards,", "Thanks,", "Warm regards,"},
	nb: []string{"Mvh", "Vennlig hilsen", "Hilsen"},
}
var customerGreetings = phrases{
	en: []string{"Hello,", "Hi team,", "Hi,", "Good morning,", "Dear support,"},
	nb: []string{"Hei,", "Hei dere,", "God morgen,"},
}
var customerSignoffs = phrases{
	en: []string{"Thanks,", "Best regards,", "Kind regards,", "Thank you,"},
	nb: []string{"Mvh", "Takk,", "Hilsen"},
}
var customerContext = phrases{
	en: []string{"This started yesterday.", "It affects the whole finance team.", "We have a deadline on Friday.", "Several colleagues see the same thing."},
	nb: []string{"Dette startet i går.", "Det rammer hele økonomiavdelingen.", "Vi har frist på fredag."},
}

var monthNames = []string{"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"}
var planNames = []string{"Standard", "Business", "Enterprise", "Business Plus"}

// threadCtx writes one ticket's words.
type threadCtx struct {
	rng        *rand.Rand
	nb         bool
	td         *topicDef
	arc        int
	rep        *strings.Replacer
	customer   string
	agent      string
	resolution string
}

// newThreadCtx makes the stream of ticket n; the same n always gives the same words.
func newThreadCtx(n int, td *topicDef, nb bool, customerName string) *threadCtx {
	r := rand.New(rand.NewPCG(uint64(n)*2654435761+17, 0x7e11))
	t := &threadCtx{rng: r, nb: nb, td: td, customer: firstWord(customerName)}
	t.arc = r.IntN(5)
	res := td.Resolutions[r.IntN(len(td.Resolutions))]
	if nb {
		res = td.ResolutionsNb[0]
	}
	inv := fmt.Sprintf("INV-%d", 2000+r.IntN(8000))
	amt := fmt.Sprintf("NOK %d %03d", 1+r.IntN(48), r.IntN(1000))
	t.rep = strings.NewReplacer("{inv}", inv, "{amt}", amt, "{plan}", planNames[r.IntN(len(planNames))],
		"{err}", fmt.Sprintf("E-%d", 1000+r.IntN(9000)), "{month}", monthNames[r.IntN(len(monthNames))],
		"{name}", t.customer)
	t.resolution = t.rep.Replace(res)
	return t
}

func firstWord(s string) string {
	if f := strings.Fields(s); len(f) > 0 {
		return f[0]
	}
	return s
}

func (t *threadCtx) pickFrom(p phrases) string {
	if t.nb {
		return p.nb[t.rng.IntN(len(p.nb))]
	}
	return p.en[t.rng.IntN(len(p.en))]
}

func (t *threadCtx) fill(s string) string {
	return strings.ReplaceAll(t.rep.Replace(s), "{resolution}", t.resolution)
}

// subject is one of the topic's patterns with its slots filled.
func (t *threadCtx) subject() string {
	p := t.td.Subjects[t.rng.IntN(len(t.td.Subjects))]
	// A pattern whose slots take few values (a month, a plan) or that has none gets a
	// reference suffix, as a customer pastes one: two tickets then rarely share a subject.
	if !strings.Contains(p, "{inv}") && !strings.Contains(p, "{err}") && !strings.Contains(p, "{amt}") {
		p += []string{" ({err})", " - ref {inv}", " ({inv})", " [{err}]"}[t.rng.IntN(4)]
	}
	return t.rep.Replace(p)
}

// opening is the customer's first message.
func (t *threadCtx) opening() string {
	list := t.td.Openings
	if t.nb {
		list = t.td.OpeningsNb
	}
	body := t.rep.Replace(list[t.rng.IntN(len(list))])
	if t.rng.IntN(2) == 0 {
		body += " " + t.pickFrom(customerContext)
	}
	return t.pickFrom(customerGreetings) + "\n\n" + body + "\n\n" + t.pickFrom(customerSignoffs) + "\n" + t.customer
}

// agentText wraps a pool line in a greeting and a sign-off.
func (t *threadCtx) agentText(pool string) string {
	body := t.fill(t.pickFrom(linePools[pool]))
	return t.fill(t.pickFrom(agentGreetings)) + "\n\n" + body + "\n\n" + t.pickFrom(agentSignoffs) + "\n" + t.agent
}

// customerText is a short customer line.
func (t *threadCtx) customerText(pool string) string { return t.fill(t.pickFrom(linePools[pool])) }

// noteText is an internal note.
func (t *threadCtx) noteText(pool string) string { return t.fill(t.pickFrom(linePools[pool])) }

// Arc tables: the five shared conversation arcs (answered at once; question and answer;
// vendor wait with an internal note; solved then reopened; escalated with internal notes).
// idx is the message's position in the thread (0 is the opening).
var (
	arcAgentFirst  = [5]string{"resolve", "ask", "wait", "resolve", "ack"}
	arcCustomer2   = [5]string{"thanks", "answer", "chase", "reopen", "chase"}
	arcAgentSecond = [5]string{"close", "resolve", "resolve", "reopenReply", "escalate"}
	arcNote        = [5]string{"noteMisc", "noteMisc", "noteVendor", "noteMisc", "noteEscalate"}
)

// line writes message idx (1 and up) of a ticket; internal marks a note, customer a customer turn.
func (t *threadCtx) line(idx int, customer, internal bool) string {
	switch {
	case internal:
		return t.noteText(arcNote[t.arc])
	case customer && idx == 2:
		return t.customerText(arcCustomer2[t.arc])
	case customer:
		return t.customerText("thanks")
	case idx == 1:
		return t.agentText(arcAgentFirst[t.arc])
	case idx > 3:
		return t.agentText("close")
	default:
		return t.agentText(arcAgentSecond[t.arc])
	}
}

// longThreadLine writes message i of the 210-message ticket: customer and agent turns that
// cycle through the pools in a different order each lap, so no two neighbours are equal.
func longThreadLine(t *threadCtx, i int) (customer bool, text string) {
	customerPools := []string{"answer", "chase", "reopen", "thanks"}
	agentPools := []string{"ack", "ask", "wait", "resolve", "escalate", "reopenReply", "close"}
	if i%2 == 0 {
		return true, t.customerText(customerPools[(i/2+i/8)%len(customerPools)])
	}
	return false, t.agentText(agentPools[(i/2+i/14)%len(agentPools)])
}
