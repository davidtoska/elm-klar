package main

// The contact reasons of Tindra AS (plan section 3, "Content"): six product areas with four
// reasons each. The seed, the keyword rules of the seeded automations and the simulated
// assistant read this one list. S12 deepens the text; here every reason has the minimum.

// topicArea is a product area, the parent of four contact reasons.
type topicArea struct{ name, nameNb string }

var topicAreas = []topicArea{
	{"Invoices and payments", "Fakturaer og betaling"},
	{"Subscriptions", "Abonnement"},
	{"Accounts and access", "Kontoer og tilgang"},
	{"API and webhooks", "API og webhooks"},
	{"Exports and reports", "Eksport og rapporter"},
	{"Mobile app", "Mobilappen"},
}

// topicDef is one contact reason. Queue is a queue id (1 Billing, 2 Technical, 3 Onboarding,
// 4 Accounts and access, 5 Integrations, 6 Security and privacy); Tags are tag ids; a `%s` in
// a subject pattern is filled with a slot value (invoice number, plan, error code, month).
type topicDef struct {
	Area           int // index into topicAreas
	Name, NameNb   string
	Queue          int
	Priority       string
	Keywords       []string
	KeywordsNb     []string
	Tags           []int
	Subjects       []string
	Opening        string
	OpeningNb      string
	Resolution     string
	ResolutionNb   string
	Type           string // the usual ticket type
	NoteForCaution string
}

var topicDefs = []topicDef{
	{0, "Charged twice", "Trukket to ganger", 1, "high", []string{"charged twice", "double charge"}, []string{"trukket to ganger", "dobbelt trekk"}, []int{4, 8},
		[]string{"Charged twice for %s", "Double charge on %s", "Two payments for the same invoice (%s)"},
		"My card was charged twice for %s.", "Kortet mitt ble belastet to ganger for %s.",
		"The duplicate charge has been refunded.", "Det doble trekket er refundert.", "question", ""},
	{0, "Refund request", "Refusjon", 1, "normal", []string{"refund", "money back"}, []string{"refusjon", "pengene tilbake"}, []int{4},
		[]string{"Refund for %s", "Please refund the unused seats (%s)", "Refund for cancelled plan, %s"},
		"We would like a refund for %s.", "Vi ber om refusjon for %s.",
		"The refund has been issued and shows on the statement in 3-5 days.", "Refusjonen er utbetalt og vises på kontoutskriften om 3-5 dager.", "question", ""},
	{0, "Invoice missing VAT number", "Faktura mangler MVA-nummer", 1, "normal", []string{"vat", "tax number"}, []string{"mva", "organisasjonsnummer"}, []int{8},
		[]string{"Invoice %s is missing a VAT number", "VAT number missing on %s", "Corrected invoice needed for %s"},
		"Invoice %s has no VAT number and our accountant cannot book it.", "Faktura %s mangler MVA-nummer, og regnskapsfører kan ikke bokføre den.",
		"A corrected invoice with the VAT number has been sent.", "En korrigert faktura med MVA-nummer er sendt.", "question", ""},
	{0, "Payment failed", "Betaling feilet", 1, "high", []string{"payment failed", "card declined"}, []string{"betaling feilet", "kort avvist"}, []int{8},
		[]string{"Payment failed after card renewal (%s)", "Card declined for %s", "Cannot pay %s"},
		"The payment page shows an error when I pay %s.", "Betalingssiden viser en feil når jeg betaler %s.",
		"The payment went through after the card was updated.", "Betalingen gikk gjennom etter at kortet ble oppdatert.", "incident", ""},
	{1, "Plan change", "Bytte av plan", 3, "normal", []string{"upgrade", "downgrade", "change plan"}, []string{"oppgradere", "bytte plan"}, []int{9},
		[]string{"Change to the %s plan", "Upgrade request: %s", "Downgrade before renewal (%s)"},
		"We want to change plan: %s.", "Vi vil bytte plan: %s.",
		"The plan was changed and takes effect on the next invoice.", "Planen er endret og gjelder fra neste faktura.", "task", ""},
	{1, "Cancellation", "Oppsigelse", 3, "normal", []string{"cancel", "terminate"}, []string{"si opp", "oppsigelse"}, []int{10},
		[]string{"Cancel our subscription (%s)", "Cancellation before %s", "How do we cancel?"},
		"We need to cancel our subscription, reference %s.", "Vi må si opp abonnementet, referanse %s.",
		"The subscription ends at the end of the period.", "Abonnementet avsluttes ved periodens slutt.", "task", ""},
	{1, "Proration question", "Spørsmål om forholdsmessig fakturering", 1, "low", []string{"proration", "prorated"}, []string{"forholdsmessig", "delperiode"}, []int{6},
		[]string{"Why is %s prorated?", "Prorated amount on %s", "Question about the partial month (%s)"},
		"Can you explain the prorated amount on %s?", "Kan dere forklare delbeløpet på %s?",
		"We explained how proration is calculated.", "Vi forklarte hvordan delperioden beregnes.", "question", ""},
	{1, "Trial extension", "Forlenget prøveperiode", 3, "low", []string{"trial", "extend trial"}, []string{"prøveperiode", "forlenge"}, []int{9},
		[]string{"Extend our trial (%s)", "Trial ends before %s", "More time to evaluate"},
		"Our trial ends soon and we need more time (%s).", "Prøveperioden går ut snart og vi trenger mer tid (%s).",
		"The trial was extended by 14 days.", "Prøveperioden er forlenget med 14 dager.", "task", ""},
	{2, "SSO login loop", "Innloggingssløyfe i SSO", 4, "high", []string{"sso", "login loop"}, []string{"sso", "innloggingssløyfe"}, []int{1, 11},
		[]string{"SSO login loop for new employees", "Single sign-on loops back (%s)", "Cannot sign in through SSO, error %s"},
		"After the identity provider step we land on the login page again (%s).", "Etter steget hos identitetsleverandøren havner vi på innloggingssiden igjen (%s).",
		"The identity provider mapping was fixed.", "Koblingen mot identitetsleverandøren er rettet.", "incident", ""},
	{2, "Password reset not arriving", "Tilbakestillingsmail kommer ikke", 4, "normal", []string{"password reset", "reset mail"}, []string{"glemt passord", "tilbakestille passord"}, []int{6},
		[]string{"Password reset mail never arrives (%s)", "Cannot reset the password for %s", "No reset email"},
		"The password reset mail never arrives for %s.", "Mailen for nytt passord kommer aldri fram for %s.",
		"The mail was blocked by a filter and has been released.", "Mailen satt i et filter og er sluppet gjennom.", "question", ""},
	{2, "User seats", "Brukerlisenser", 4, "low", []string{"seats", "add user"}, []string{"lisenser", "legge til bruker"}, []int{6},
		[]string{"Add %s seats", "Remove a former employee (%s)", "Seat count is wrong"},
		"We need to change the number of seats: %s.", "Vi må endre antall lisenser: %s.",
		"The seats were updated.", "Lisensene er oppdatert.", "task", ""},
	{2, "Two-factor lockout", "Utestengt av tofaktor", 6, "urgent", []string{"2fa", "two-factor", "locked out"}, []string{"tofaktor", "låst ute"}, []int{7},
		[]string{"Locked out by two-factor (%s)", "Lost our authenticator, account %s", "2FA code rejected"},
		"I lost my phone and cannot pass the two-factor step (%s).", "Jeg mistet telefonen og kommer ikke forbi tofaktor (%s).",
		"Access was restored after identity verification.", "Tilgangen er gjenopprettet etter identitetskontroll.", "incident", ""},
	{3, "Webhook deliveries delayed", "Webhook-leveranser forsinket", 5, "high", []string{"webhook delayed", "webhook late"}, []string{"webhook forsinket", "kommer sent"}, []int{5, 11},
		[]string{"Webhook deliveries delayed (%s)", "Webhooks arrive late: %s", "No webhook events since morning"},
		"Webhook events arrive several minutes late (%s).", "Webhook-hendelser kommer flere minutter for sent (%s).",
		"The delivery queue was drained and the delay is gone.", "Leveringskøen er tømt og forsinkelsen er borte.", "incident", ""},
	{3, "Signature check fails", "Signaturkontroll feiler", 5, "high", []string{"signature", "hmac"}, []string{"signatur", "hmac"}, []int{1, 11},
		[]string{"Webhook signature check fails after key rotation", "Signature mismatch, error %s", "HMAC verification fails"},
		"Our signature check fails with error %s.", "Signaturkontrollen vår feiler med feil %s.",
		"The new signing key was applied to the endpoint.", "Den nye signeringsnøkkelen er lagt inn på endepunktet.", "question", ""},
	{3, "Rate limit reached", "Grense for kall nådd", 2, "normal", []string{"rate limit", "429"}, []string{"grense", "429"}, []int{11},
		[]string{"429 rate limit on %s", "Rate limit reached during import (%s)", "Raise the API rate limit"},
		"We hit the rate limit (%s) during our nightly job.", "Vi traff grensen (%s) under nattkjøringen.",
		"The limit was raised for the account.", "Grensen er hevet for kontoen.", "question", ""},
	{3, "API key rotation", "Bytte av API-nøkkel", 6, "normal", []string{"api key", "rotate key"}, []string{"api-nøkkel", "bytte nøkkel"}, []int{7, 11},
		[]string{"Rotate our API key (%s)", "Old API key still works (%s)", "New key rejected"},
		"We need to rotate the API key for %s.", "Vi må bytte API-nøkkel for %s.",
		"The key was rotated and the old one revoked.", "Nøkkelen er byttet og den gamle trukket tilbake.", "task", ""},
	{4, "Export download fails", "Eksport kan ikke lastes ned", 2, "normal", []string{"export download", "download fails"}, []string{"nedlasting", "eksport feiler"}, []int{1, 12},
		[]string{"Cannot download the %s export", "Export for %s fails at 90 percent", "Download link expired"},
		"The export for %s never finishes.", "Eksporten for %s blir aldri ferdig.",
		"The export was regenerated and downloads now.", "Eksporten er laget på nytt og kan lastes ned.", "question", ""},
	{4, "Wrong totals in export", "Feil summer i eksport", 2, "high", []string{"totals", "wrong sum"}, []string{"feil sum", "totalsum"}, []int{1, 8},
		[]string{"Wrong totals in the %s export", "Sum differs from the portal (%s)", "Export total is off"},
		"The total in the export for %s differs from the portal.", "Summen i eksporten for %s avviker fra portalen.",
		"A rounding bug was fixed and the export regenerated.", "En avrundingsfeil er rettet og eksporten laget på nytt.", "incident", ""},
	{4, "Scheduled export missing", "Planlagt eksport uteblir", 2, "normal", []string{"scheduled export", "missing export"}, []string{"planlagt eksport", "mangler"}, []int{1},
		[]string{"Scheduled export missing for %s", "No export mail on %s", "Nightly export did not run"},
		"The scheduled export for %s did not arrive.", "Den planlagte eksporten for %s kom ikke.",
		"The schedule was re-created.", "Planen er opprettet på nytt.", "incident", ""},
	{4, "CSV encoding", "CSV-tegnsett", 2, "low", []string{"csv", "encoding"}, []string{"csv", "tegnsett"}, []int{6},
		[]string{"CSV shows broken characters (%s)", "Encoding of the %s export", "Æ, ø and å look wrong in CSV"},
		"The CSV from %s shows broken characters.", "CSV-filen fra %s viser ødelagte tegn.",
		"We explained how to open the file as UTF-8.", "Vi forklarte hvordan filen åpnes som UTF-8.", "question", ""},
	{5, "App crashes on login", "Appen krasjer ved innlogging", 2, "high", []string{"crash", "crashes"}, []string{"krasj", "krasjer"}, []int{1},
		[]string{"App crashes on login (%s)", "Crash after update, error %s", "Mobile app closes at sign-in"},
		"The app crashes right after sign-in (%s).", "Appen krasjer rett etter innlogging (%s).",
		"A fix shipped in the latest app version.", "En rettelse er sluppet i siste appversjon.", "incident", ""},
	{5, "Push notifications missing", "Mangler push-varsler", 2, "normal", []string{"push", "notification"}, []string{"push", "varsel"}, []int{1},
		[]string{"No push notifications (%s)", "Notifications stopped on %s", "Push is late"},
		"Push notifications stopped arriving on %s.", "Push-varsler sluttet å komme på %s.",
		"The notification token was refreshed.", "Varslingstokenet er fornyet.", "question", ""},
	{5, "Receipt scan fails", "Kvitteringsskanning feiler", 2, "low", []string{"receipt", "scan"}, []string{"kvittering", "skann"}, []int{1},
		[]string{"Receipt scan fails (%s)", "Scanner cannot read %s", "Receipt photo is rejected"},
		"The app cannot scan the receipt for %s.", "Appen kan ikke skanne kvitteringen for %s.",
		"We improved the scanner and asked for a new photo.", "Vi forbedret skanneren og ba om nytt bilde.", "question", ""},
	{5, "App shows old data", "Appen viser gamle data", 2, "normal", []string{"old data", "stale"}, []string{"gamle data", "utdatert"}, []int{1},
		[]string{"App shows old data (%s)", "Balance in the app is stale on %s", "Pull to refresh does nothing"},
		"The app shows data from last week (%s).", "Appen viser data fra forrige uke (%s).",
		"The cache was cleared remotely.", "Hurtigbufferen er tømt på avstand.", "question", ""},
}

// topicRow is what GET /topics returns for one entry of the two-level list.
type topicRow struct {
	ID       int64  `json:"id"`
	ParentID *int64 `json:"parentId"`
	Name     string `json:"name"`
	NameNb   string `json:"nameNb"`
	QueueID  *int64 `json:"queueId"`
	Position int    `json:"position"`
}

// seedTopics writes the six areas (ids 1-6) and the 24 reasons (ids 7-30).
func seedTopics(db DB) error {
	for i, a := range topicAreas {
		if _, err := db.Exec(`INSERT INTO topics(id,parent_id,name,name_nb,queue_id,position) VALUES(?,NULL,?,?,NULL,?)`, i+1, a.name, a.nameNb, i+1); err != nil {
			return err
		}
	}
	for i, t := range topicDefs {
		if _, err := db.Exec(`INSERT INTO topics(id,parent_id,name,name_nb,queue_id,position) VALUES(?,?,?,?,?,?)`,
			len(topicAreas)+i+1, t.Area+1, t.Name, t.NameNb, t.Queue, i+1); err != nil {
			return err
		}
	}
	return nil
}

// topicFor is the contact reason a request leaves a ticket with: the requested one, which
// must be one of the reasons (not an area), or the ticket's own when none is requested.
func (c *Ctx) topicFor(cur, requested *int64) (*int64, error) {
	if requested == nil {
		return cur, nil
	}
	if !exists(c.db, `SELECT COUNT(*) FROM topics WHERE id=? AND parent_id IS NOT NULL`, *requested) {
		return nil, oneInvalid("topic", c.say("Choose a contact reason.", "Velg en kontaktårsak."))
	}
	return requested, nil
}

// saveTopic writes a changed contact reason.
func (c *Ctx) saveTopic(id int64, cur, next *int64) error {
	if idText(cur) == idText(next) {
		return nil
	}
	_, err := c.db.Exec(`UPDATE tickets SET topic_id=? WHERE id=?`, next, id)
	return err
}

// topicID is the database id of reason i of topicDefs.
func topicID(i int) int { return len(topicAreas) + i + 1 }

// listTopics answers GET /api/topics: areas first, each followed by its reasons.
func listTopics(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,parent_id,name,name_nb,queue_id,position FROM topics ORDER BY COALESCE(parent_id,id), parent_id IS NOT NULL, position`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []topicRow{}
	for rows.Next() {
		var t topicRow
		if err = rows.Scan(&t.ID, &t.ParentID, &t.Name, &t.NameNb, &t.QueueID, &t.Position); err != nil {
			return nil, err
		}
		items = append(items, t)
	}
	return map[string]any{"items": items}, rows.Err()
}
