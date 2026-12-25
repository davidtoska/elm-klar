package main

import (
	"net/http"
	"strconv"
	"strings"
	"time"
)

// Field is one input of a business action. Type says which control the client draws; the
// wire value stays a string (money in integer minor units, a date as YYYY-MM-DD, an instant
// as RFC 3339 with its offset, a percentage in basis points), so a command's body does not
// depend on the control.
type Field struct {
	Key        string   `json:"key"`
	Label      string   `json:"label"`
	Hint       string   `json:"hint"`
	Value      string   `json:"value"`
	Required   bool     `json:"required"`
	Multiline  bool     `json:"multiline"`
	Options    []Option `json:"options"`
	Type       string   `json:"type"`
	Currency   string   `json:"currency,omitempty"`
	LookupKind string   `json:"lookupKind,omitempty"`
	Min        *int64   `json:"min,omitempty"`
	Max        *int64   `json:"max,omitempty"`
}

// fieldTypes are the controls a field may declare (plan section 6).
var fieldTypes = []string{"text", "multiline", "markdown", "integer", "invoiceLines", "quantity", "money", "percentBp", "date", "dateTime", "choice", "lookup", "json"}

func (f Field) is(t string) Field {
	f.Type = t
	if t == "multiline" || t == "markdown" {
		f.Multiline = true
	}
	return f
}

// money declares an amount in minor units; an empty currency is the record's own (fillFields).
func (f Field) money(currency string) Field {
	f.Type = "money"
	f.Currency = currency
	return f
}
func (f Field) lookup(kind string) Field {
	f.Type = "lookup"
	f.LookupKind = kind
	return f
}

// Text is a catalogue text in both languages; TestCatalogueHasBothLanguages fails for an empty one.
type Text struct{ En, Nb string }

func text(en, nb string) Text { return Text{en, nb} }

type Option struct {
	Value string `json:"value"`
	Label string `json:"label"`
}
type Action struct {
	ID          string   `json:"id"`
	Label       string   `json:"label"`
	Description string   `json:"description"`
	Fields      []Field  `json:"fields"`
	Roles       []string `json:"-"`
	States      []string `json:"-"`
	// Norwegian label and description; empty on the entries made before H11.
	LabelNb       string `json:"-"`
	DescriptionNb string `json:"-"`
}

// entry is the catalogue constructor from H11 on: label and description in both languages.
func entry(id string, label, description Text, roles, states string, fields ...Field) Action {
	a := action(id, label.En, description.En, roles, states, fields...)
	a.LabelNb, a.DescriptionNb = label.Nb, description.Nb
	return a
}

// name is the label in both languages.
func (a Action) name() string { return say(a.Label, firstNonEmpty(a.LabelNb, a.Label)) }

// inLanguage returns the action with its texts in the language asked for ("nb" or "en").
func (a Action) inLanguage(language string) Action {
	if language == "nb" && a.LabelNb != "" {
		a.Label = a.LabelNb
		if a.DescriptionNb != "" {
			a.Description = a.DescriptionNb
		}
	}
	return a
}

func field(key, label, hint string) Field {
	return Field{Key: key, Label: label, Hint: hint, Required: true, Options: []Option{}}
}
func optional(key, label, hint string) Field {
	f := field(key, label, hint)
	f.Required = false
	return f
}
func multiline(key, label, hint string) Field {
	f := field(key, label, hint)
	f.Multiline = true
	return f
}
func action(id, label, description, roles, states string, fields ...Field) Action {
	return Action{ID: id, Label: label, Description: description, Roles: strings.Fields(roles), States: strings.Split(states, "|"), Fields: append([]Field{}, fields...)}
}

// reasonCodeField is the lost reason of a rejected or declined quotation (H14), one of lostReasonCodes.
var reasonCodeField = field("reasonCode", say("Reason code", "Årsakskode"), say("Price, delivery date, chose competitor, no decision or other.", "Pris, leveringsdato, valgte konkurrent, ingen beslutning eller annet.")).is("choice")

var lostReasonCodes = []string{"price", "delivery date", "chose competitor", "no decision", "other"}

var reasonField = multiline("reason", say("Reason and evidence", "Begrunnelse og grunnlag"), say("Explain the decision. This becomes part of the audit history.", "Forklar avgjørelsen. Dette blir en del av revisjonshistorikken.")).is("multiline")
var quantityField = field("quantity", say("Quantity", "Antall"), say("Whole units; no fractional kits.", "Hele enheter; ingen halve sett.")).is("quantity")
var dateField = field("due", say("Delivery date", "Leveringsdato"), say("A calendar date; it does not shift with your time zone.", "En kalenderdato; den endrer seg ikke med tidssonen din.")).is("date")

func actionCatalog(kind string) []Action {
	switch kind {
	case "attachments":
		return []Action{
			entry("attach", text("Attach reviewed upload", "Legg ved den kontrollerte filen"), text("Associate this staged file with the exact record revision reviewed. A cancelled upload cannot attach later.", "Knytt den opplastede filen til akkurat den versjonen av posten du så på. En avbrutt opplasting kan ikke legges ved senere."), "sales commercial procurement warehouse planner quality finance manager customer supplier", "staged", reasonField),
			entry("cancel", text("Discard staged upload", "Forkast opplastet fil"), text("Remove the staged file bytes. The cancellation remains in history.", "Fjern filen. Forkastingen blir stående i historikken."), "sales commercial procurement warehouse planner quality finance manager customer supplier", "staged", reasonField),
		}
	case "memberships":
		return membershipActions()
	case "bulk-jobs":
		return []Action{entry("apply", text("Apply captured reassignment", "Utfør den planlagte omfordelingen"), text("Process exactly the reviewed task identities. Changed or inaccessible tasks fail individually; successful effects are not repeated.", "Behandler akkurat oppgavene du har sett på. Endrede eller utilgjengelige oppgaver feiler hver for seg; det som er utført, gjentas ikke."), "planner manager", "prepared|partial", reasonField), entry("cancel", text("Cancel remaining work", "Avbryt resten"), text("Already completed assignments remain in history.", "Tildelinger som er utført, blir stående i historikken."), "planner manager", "prepared|partial", reasonField)}
	case "customers":
		return customerActions()
	case "products":
		return productActions()
	case "policies":
		return policyActions()
	case "requests":
		return []Action{
			entry("edit", text("Edit request", "Rediger forespørsel"), text("Preserve the original in version history; explicitly save your interpretation.", "Originalen blir stående i versjonshistorikken; du lagrer din tolkning av den."), "sales customer", "received|qualified|clarification needed", field("title", say("Title", "Tittel"), "").is("text"), field("quantity", say("Quantity", "Antall"), "").is("quantity"), dateField, multiline("notes", say("Requirements", "Krav"), say("Keep uncertainties explicit.", "Skriv ned det som er usikkert.")).is("multiline")),
			entry("qualify", text("Qualify request", "Godkjenn forespørselen"), text("Confirm that the customer, product, quantity and date are understood.", "Bekreft at kunde, produkt, antall og dato er forstått."), "sales", "received|clarification needed", reasonField),
			entry("quote", text("Prepare quotation", "Lag tilbud"), text("Create a draft with the quantity shared out over the customer's delivery sites. Change the sites and the quantities in the draft before you send it.", "Lag et utkast der antallet er fordelt på kundens leveringssteder. Endre steder og antall i utkastet før du sender det."), "sales", "received|qualified", field("discount", say("Line discount (%)", "Linjerabatt (%)"), say("Applied before rounding each line.", "Trekkes fra før hver linje avrundes.")).is("percentBp")),
		}
	case "quotations":
		return []Action{
			entry("edit-line", text("Edit quotation line", "Rediger tilbudslinje"), text("Changing a reviewed draft invalidates its previous review. Sent and accepted offers are immutable.", "En endring i et kontrollert utkast opphever kontrollen. Sendte og aksepterte tilbud kan ikke endres."), "sales", "draft|rejected|in review|approved", field("line", say("Line", "Linje"), say("Choose the site line.", "Velg linjen for stedet.")).is("choice"), quantityField, field("price", say("Unit price", "Enhetspris"), "").money(""), field("discount", say("Discount (%)", "Rabatt (%)"), say("0 to 100.", "0 til 100.")).is("percentBp")),
			entry("set-lines", text("Save lines", "Lagre linjer"), text("Replace the lines. Every line is checked at once; a change after review returns the quotation to draft.", "Erstatt linjene. Alle linjer kontrolleres samtidig; en endring etter kontroll setter tilbudet tilbake til utkast."), "sales", "draft|rejected|in review|approved", field("lines", say("Lines (JSON)", "Linjer (JSON)"), "[{id,product,site,quantity,price,discount,due}]").is("json")),
			entry("edit-header", text("Edit header", "Rediger hode"), text("Valid until, payment terms and a note. A change after review returns the quotation to draft.", "Gyldig til, betalingsbetingelser og en merknad. En endring etter kontroll setter tilbudet tilbake til utkast."), "sales", "draft|rejected|in review|approved", field("validUntil", say("Valid until", "Gyldig til"), "").is("date"), field("paymentTerms", say("Payment terms (days)", "Betalingsfrist (dager)"), "").is("integer"), optional("note", say("Note", "Merknad"), "").is("multiline")),
			entry("new-revision", text("New revision", "Ny revisjon"), text("Copy this offer into a new draft; this revision stays as it was sent.", "Kopier tilbudet til et nytt utkast; denne revisjonen forblir slik den ble sendt."), "sales", "sent|rejected"),
			entry("submit", text("Request independent review", "Be om uavhengig kontroll"), text("Validate every line and site contact, then submit the exact current content.", "Kontroller hver linje og stedskontakt, og send inn akkurat dette innholdet."), "sales", "draft|rejected"),
			entry("ask-change", text("Ask for a change", "Be om endring"), text("Send the offer back to the preparer with your message. It returns to draft and nothing is accepted.", "Send tilbudet tilbake til den som lagde det, med meldingen din. Det settes tilbake til utkast og ingenting er akseptert."), "customer", "sent", multiline("message", say("What should change", "Hva bør endres"), say("Say what you need different; the preparer reads this next to the draft.", "Si hva du trenger annerledes; den som lager tilbudet, leser dette ved siden av utkastet.")).is("multiline")),
			entry("approve", text("Approve quotation", "Godkjenn tilbud"), text("Approve only this revision. The preparer cannot approve their own quotation.", "Godkjenn bare denne revisjonen. Den som laget tilbudet, kan ikke godkjenne det selv."), "commercial manager", "in review", reasonField),
			entry("reject", text("Return for correction", "Returner for retting"), text("Retain this decision and request changes from the preparer.", "Behold denne avgjørelsen og be den som laget tilbudet, om endringer."), "commercial manager", "in review", reasonCodeField, reasonField),
			entry("decline", text("Record decline", "Registrer avslag"), text("The customer declined this offer. Keep the reason code for the lost-quotation view.", "Kunden takket nei til tilbudet. Behold årsakskoden for visningen av tapte tilbud."), "sales customer", "sent", reasonCodeField, optional("reason", say("Reason and evidence", "Begrunnelse og grunnlag"), say("Required with the code Other.", "Må fylles ut når koden er Annet.")).is("multiline")),
			entry("send", text("Share offer with customer", "Del tilbudet med kunden"), text("Expose the approved revision in the customer portal. No real email is sent.", "Vis den godkjente revisjonen i kundeportalen. Det sendes ingen ekte e-post."), "sales commercial", "approved"),
			entry("accept", text("Accept this offer", "Aksepter tilbudet"), text("Create one confirmed order and reserve available eligible stock atomically. Shortages remain explicit.", "Lager én bekreftet ordre og reserverer det som er ledig på lager. Det som mangler, vises tydelig."), "customer system", "sent", reasonField),
		}
	case "orders":
		return append(append(orderActions(), allocationActions()...),
			entry("rfq", text("Request supplier offers", "Be leverandører om tilbud"), text("Invite the selected synthetic suppliers to quote the shortage. Each supplier sees only its own request.", "Inviter de valgte demoleverandørene til å gi pris på det som mangler. Hver leverandør ser bare sin egen forespørsel."), "procurement", "confirmed|fulfilling", quantityField, field("suppliers", say("Invited supplier IDs", "Inviterte leverandører (id-er)"), say("Comma-separated IDs from the supplier catalogue.", "Id-er fra leverandørregisteret, atskilt med komma.")).is("text"), dateField),
			entry("choose-offer", text("Choose supplier offer", "Velg leverandørtilbud"), text("Validate product, quantity, minimum order, charges and delivery date before creating a purchase draft.", "Kontroller produkt, antall, minstekjøp, tillegg og leveringsdato før det lages et innkjøpsutkast."), "procurement", "confirmed|fulfilling", field("offer", say("Supplier offer", "Leverandørtilbud"), say("Choose an offer from this order's comparison.", "Velg et tilbud fra sammenligningen på denne ordren.")).is("choice"), quantityField, reasonField),
			recoveryAction(),
			entry("change", text("Propose a delivery change", "Foreslå endret levering"), text("Prepare a site-specific change for independent commercial and planning review, then customer acceptance.", "Forbered en endring for ett sted. Den går til uavhengig kommersiell og planmessig vurdering, og så til kunden."), "sales planner", "confirmed|fulfilling", field("line", say("Delivery line", "Leveringslinje"), say("Choose the location whose promise changes.", "Velg stedet som får ny leveringsdato.")).is("choice"), quantityField, dateField, reasonField),
			entry("release", text("Release to warehouse", "Frigi til lager"), text("Create a delivery for every fully reserved line that has none. Lines for one site and day share a delivery number.", "Opprett en leveranse for hver fullt reservert linje som ikke har en. Linjer til samme sted og dag får samme leveringsnummer."), "warehouse planner manager", "confirmed|fulfilling"),
			entry("reserve", text("Allocate available stock", "Reserver ledige varer"), text("Allocate only the eligible outstanding quantity. Held and already reserved stock are excluded.", "Reserver bare det som gjenstår og kan leveres. Sperrede og allerede reserverte varer holdes utenfor."), "sales warehouse planner", "confirmed|fulfilling"),
			entry("purchase", text("Purchase shortage", "Kjøp inn det som mangler"), text("Create a purchase draft for the remaining shortage, linked to this order.", "Lag et innkjøpsutkast for det som fortsatt mangler, knyttet til denne ordren."), "procurement", "confirmed|fulfilling", field("supplier", say("Supplier", "Leverandør"), say("Select a supplier.", "Velg en leverandør.")).lookup("suppliers"), quantityField, field("cost", say("Unit cost", "Enhetskostnad"), say("Original currency is retained.", "Den opprinnelige valutaen beholdes.")).money(""), dateField),
			entry("shipment", text("Prepare shipment", "Klargjør forsendelse"), text("Prepare a site-specific quantity and accepted delivery date. Other planned shipments count against the same line and date allocation.", "Klargjør et antall for ett sted og en avtalt leveringsdato. Andre planlagte forsendelser teller mot samme linje og dato."), "warehouse planner", "confirmed|fulfilling", field("line", say("Delivery line", "Leveringslinje"), say("Choose the location to supply.", "Velg stedet varene skal til.")).is("choice"), quantityField, optional("due", say("Shipment delivery date", "Leveringsdato for forsendelsen"), say("Leave blank for the original promise. A later date requires accepted site-specific terms.", "La feltet stå tomt for den opprinnelige datoen. En senere dato krever at kunden har akseptert den for stedet.")).is("date")),
			entry("project", text("Plan installation", "Planlegg montering"), text("Create an installation project and dependency-aware tasks for this order.", "Lag et monteringsprosjekt for denne ordren, med oppgaver som avhenger av hverandre."), "planner", "confirmed|fulfilling|fulfilled"),
			entry("invoice", text("Issue customer invoice", "Send kundefaktura"), text("Invoice the accepted net goods total once, after all goods have delivery evidence.", "Fakturer den avtalte nettosummen for varene én gang, når alt har leveringsbevis."), "finance", "fulfilled"),
			entry("cancel-remainder", text("Cancel unfulfilled remainder", "Avbestill det som gjenstår"), text("Release remaining reservations. Delivered goods and historical movements remain intact.", "Frigi reservasjonene som gjenstår. Leverte varer og tidligere bevegelser blir stående."), "sales commercial", "confirmed|fulfilling", reasonField),
		)
	case "purchases":
		return []Action{
			entry("cancel-remainder", text("Cancel remaining purchase", "Avbestill resten av innkjøpet"), text("Keep receipts and the original placement. Queue an explicit simulated cancellation for the unreceived quantity.", "Mottak og den opprinnelige bestillingen beholdes. En simulert avbestilling av det som ikke er mottatt, legges i kø."), "procurement manager", "placed|acknowledged|delayed|partially received", reasonField),
			entry("set-lines", text("Save lines", "Lagre linjer"), text("Replace the lines of the draft. Every line is checked at once.", "Erstatt linjene i utkastet. Alle linjer kontrolleres samtidig."), "procurement", "draft", field("lines", say("Lines (JSON)", "Linjer (JSON)"), "[{id,product,quantity,cost,due}]").is("json")),
			entry("submit", text("Request purchase approval", "Be om godkjenning av innkjøpet"), text("The steps of the purchase policies decide, in order; the requester cannot decide any of them.", "Trinnene i innkjøpsreglene avgjør, i rekkefølge; den som ber om innkjøpet, kan ikke avgjøre noen av dem."), "procurement", "draft"),
			entry("approve", text("Approve purchase", "Godkjenn innkjøp"), text("The requester cannot approve their own purchase. Only a seat of the current step can decide it.", "Den som ba om innkjøpet, kan ikke godkjenne det selv. Bare en plass i det gjeldende trinnet kan avgjøre det."), "manager finance", "awaiting approval", reasonField),
			entry("reject", text("Return for correction", "Returner for retting"), text("The purchase goes back to a draft and the requester is told why. Only a seat of the current step can decide it.", "Innkjøpet blir et utkast igjen, og den som ba om det, får vite hvorfor. Bare en plass i det gjeldende trinnet kan avgjøre det."), "manager finance", "awaiting approval", reasonField),
			entry("place", text("Place purchase", "Send innkjøpet"), text("Atomically store the placement and one durable simulated outbound message.", "Bestillingen og én varig, simulert melding ut lagres samlet."), "procurement", "approved"),
			entry("acknowledge", text("Confirm the purchase", "Bekreft innkjøpet"), text("Confirm that you deliver these lines, and the day they arrive.", "Bekreft at dere leverer disse linjene, og dagen de kommer."), "supplier system", "placed", dateField),
			entry("delay", text("Register supplier delay", "Registrer leverandørforsinkelse"), text("Keep the first promise and flag the affected order.", "Behold det første løftet og merk ordren det gjelder."), "procurement system", "placed|acknowledged|partially received|delayed", dateField, reasonField),
			entry("report-delay", text("Report a delay", "Meld forsinkelse"), text("Give the new day and why. The buyer is told at once; the day you first promised stays in the history.", "Oppgi den nye dagen og hvorfor. Innkjøperen får beskjed med en gang; dagen dere først lovet blir stående i historikken."), "supplier", "placed|acknowledged|partially received|delayed", dateField, reasonField),
			entry("receive-lines", text("Receive by line", "Motta per linje"), text("Post one receipt for several lines: a usable batch per line and a quarantined one for damaged units. Damaged units need evidence; a receipt far above the order needs a manager's reason.", "Bokfør ett mottak for flere linjer: ett brukbart parti per linje og ett karantenert for skadde enheter. Skader krever dokumentasjon; mottak langt over bestillingen krever en leders begrunnelse."), "warehouse manager", "placed|acknowledged|partially received|delayed", field("lines", say("Lines (JSON)", "Linjer (JSON)"), "[{line,received,damaged,bin}]").is("json"), optional("evidence", say("Evidence (JSON)", "Dokumentasjon (JSON)"), say("Ids of files staged on this purchase.", "Id-er for filer lastet opp på dette innkjøpet.")).is("json"), optional("bin", say("Bin", "Hylleplass"), say("Bin for the whole receipt.", "Hylleplass for hele mottaket.")).is("text"), optional("warehouse", say("Warehouse", "Lager"), say("Where the goods physically arrived; the purchase's own warehouse when it has one.", "Der varene faktisk kom; innkjøpets eget lager når det har ett.")).lookup("warehouses"), optional("reason", say("Note and reason", "Merknad og begrunnelse"), say("Required above the tolerance.", "Må fylles ut over toleransen.")).is("multiline")),
			entry("receive", text("Receive goods", "Motta varer"), text("Post a receipt and separate usable and quarantined batches in one transaction.", "Bokfør mottaket og skill brukbare og karantenerte partier i én transaksjon."), "warehouse", "placed|acknowledged|partially received|delayed", quantityField, optional("damaged", say("Damaged quantity", "Skadet antall"), say("Included in received quantity. Requires evidence when nonzero.", "Er med i mottatt antall. Krever dokumentasjon når det ikke er null.")).is("quantity"), field("warehouse", say("Warehouse", "Lager"), say("Where the goods physically arrived.", "Der varene faktisk kom.")).lookup("warehouses"), reasonField),
		}
	case "rfqs":
		return rfqActions()
	case "suppliers":
		return supplierActions()
	case "order-changes":
		return []Action{
			entry("commercial-review", text("Approve commercial consequence", "Godkjenn den kommersielle følgen"), text("Review this exact change independently of its proposer.", "Vurder akkurat denne endringen uavhengig av den som foreslo den."), "commercial manager", "commercial review", reasonField),
			entry("planning-review", text("Approve delivery plan", "Godkjenn leveringsplanen"), text("Confirm the operational consequence before asking the customer.", "Bekreft hva endringen betyr for driften, før kunden blir spurt."), "planner manager", "planning review", reasonField),
			entry("accept", text("Accept revised delivery", "Aksepter ny levering"), text("Apply this exact approved change to the original order revision. The original promise remains in history.", "Før akkurat denne godkjente endringen inn på ordren. Det opprinnelige løftet blir stående i historikken."), "customer", "awaiting customer", reasonField),
			entry("reject", text("Reject proposed change", "Avslå foreslått endring"), text("Keep the original commitment and this decision.", "Behold den opprinnelige avtalen, og ta vare på denne avgjørelsen."), "commercial planner manager customer", "commercial review|planning review|awaiting customer", reasonField),
		}
	case "stock":
		return []Action{
			entry("split-hold", text("Quarantine part of batch", "Sperr en del av partiet"), text("Split the inspected quantity into a held batch with balancing ledger movements. Affected reservations follow the held units.", "Skill ut det kontrollerte antallet i et sperret parti med motsvarende bevegelser. Berørte reservasjoner følger de sperrede enhetene."), "quality", "available", quantityField, reasonField),
			entry("hold", text("Quarantine batch", "Sperr partiet"), text("Exclude all remaining units from allocation and dispatch. Existing affected reservations stay visible.", "Hold alle enhetene som er igjen, utenfor reservasjon og utsending. Berørte reservasjoner er fortsatt synlige."), "quality", "available", reasonField),
			entry("release", text("Release batch", "Frigi partiet"), text("Release held units only after an explicit quality decision.", "Frigi sperrede enheter først etter en uttrykkelig kvalitetsavgjørelse."), "quality", "quarantined", reasonField),
			entry("transfer", text("Dispatch warehouse transfer", "Send til et annet lager"), text("Post a negative source movement now; destination stock becomes available only on receipt.", "Varene trekkes fra dette lageret nå og blir ledige på det andre først når de er mottatt."), "warehouse", "available", quantityField, field("warehouse", say("Destination warehouse", "Lageret varene skal til"), say("Must differ from the source warehouse.", "Må være et annet enn lageret varene kommer fra.")).lookup("warehouses"), reasonField),
			entry("adjust", text("Record stock count", "Registrer lagertelling"), text("Post a new movement for the signed difference; never rewrite previous movements.", "Bokfør en ny bevegelse for avviket; tidligere bevegelser endres aldri."), "warehouse quality", "available|quarantined", field("difference", say("Count difference", "Avvik i tellingen"), say("Signed whole units, e.g. -2 or 3.", "Hele enheter med fortegn, for eksempel -2 eller 3.")).is("integer"), reasonField),
		}
	case "transfers":
		return []Action{entry("receive", text("Receive transfer", "Motta overføring"), text("Make the transferred quantity available at the destination exactly once.", "Gjør det overførte antallet ledig på mottakerlageret, nøyaktig én gang."), "warehouse", "in transit", reasonField)}
	case "shipments":
		return []Action{
			entry("start-pick", text("Start picking", "Start plukking"), text("Move the delivery to picking and list the reserved batches, oldest first.", "Sett leveransen i plukking og list de reserverte partiene, eldste først."), "warehouse", "planned"),
			entry("pack", text("Confirm picked quantity", "Bekreft plukket antall"), text("Pick the prepared quantity; blocked or insufficient reservations reject the entire action. Picks below the quantity need a short-pick choice.", "Plukk det klargjorte antallet; sperrede eller for små reservasjoner stopper hele handlingen. Plukkes det mindre, må du velge hva som skjer med resten."), "warehouse", "planned|picking", optional("reason", say("Reason and evidence", "Begrunnelse og grunnlag"), say("Required when you pick less than the quantity.", "Må fylles ut når du plukker mindre enn antallet.")).is("multiline"), optional("picks", say("Picks (JSON)", "Plukk (JSON)"), "[{batch,quantity}]").is("json"), optional("short", say("Short pick", "For lite plukket"), say("backorder: plan the rest as a new delivery.", "backorder: planlegg resten som en ny levering.")).is("text")),
			entry("dispatch", text("Dispatch goods", "Send varene"), text("Consume eligible reservations and append stock movements atomically.", "Bruk reservasjonene som kan leveres, og bokfør lagerbevegelsene samlet."), "warehouse", "packed", reasonField),
			entry("deliver", text("Record delivery evidence", "Registrer leveringsbevis"), text("Confirm delivery at this site. Late older events cannot regress this state.", "Bekreft leveringen på dette stedet. Eldre hendelser som kommer sent, kan ikke skru statusen tilbake."), "warehouse planner customer system", "dispatched|delivery failed", reasonField),
			entry("fail-delivery", text("Report failed delivery", "Meld mislykket levering"), text("Preserve dispatched goods and leave the site quantity outstanding.", "Varene står fortsatt som sendt, og stedet venter fortsatt på antallet sitt."), "warehouse planner customer", "dispatched", reasonField),
			entry("retry-delivery", text("Reschedule delivery", "Avtal ny levering"), text("Retain failure evidence and record the new date.", "Behold det som ble registrert om den mislykkede leveringen, og oppgi den nye datoen."), "planner", "delivery failed", dateField, reasonField),
			entry("return", text("Request return", "Be om retur"), text("Request no more than the delivered quantity not already returned.", "Høyst det leverte antallet som ikke alt er returnert."), "customer quality", "delivered", quantityField, reasonField),
		}
	case "returns":
		return returnActions()
	case "credits":
		return creditActions()
	case "price-lists":
		return priceListActions()
	case "counts":
		return countActions()
	case "price-changes":
		return priceChangeActions()
	case "invoices":
		return []Action{
			entry("match", text("Match", "Avstem"), text("Compare the invoice with the purchase and what is received. Inside the tolerances it is matched; outside, it is disputed with a reason per line.", "Sammenlign fakturaen med innkjøpet og det som er mottatt. Innenfor toleransene blir den avstemt; utenfor blir den bestridt med en årsak per linje."), "finance", "issued|disputed", reasonField),
			entry("dispute", text("Dispute", "Bestrid"), text("Hold the invoice back and say why. Nothing is paid while it is disputed.", "Hold fakturaen tilbake og si hvorfor. Ingenting betales mens den er bestridt."), "finance", "issued", field("reasonCode", say("Reason code", "Årsakskode"), say("What does not agree.", "Hva som ikke stemmer.")).is("choice"), reasonField),
			entry("accept-variance", text("Accept variance", "Godta avvik"), text("Accept a price or freight difference. Over five times the tolerance a manager decides after finance.", "Godta et pris- eller fraktavvik. Over fem ganger toleransen avgjør en leder etter økonomi."), "finance manager", "disputed", reasonField),
			entry("void-duplicate", text("Void duplicate", "Annuller duplikat"), text("Close an invoice whose reference is already registered for this supplier. It is never paid.", "Lukk en faktura med en referanse som alt er registrert på denne leverandøren. Den blir aldri betalt."), "finance", "issued|disputed", reasonField),
			creditInvoiceAction(),
			entry("pay", text("Record settlement", "Registrer oppgjør"), text("Append a payment up to the open amount. No bank is contacted.", "Legg til en betaling, høyst det åpne beløpet. Ingen bank kontaktes."), "finance system", "issued|matched|partially settled", field("amount", say("Payment", "Betaling"), say("In the invoice's currency, at most the open amount.", "I fakturaens valuta, høyst det åpne beløpet.")).money(""), reasonField),
		}
	case "work-items":
		return []Action{
			entry("assign", text("Reassign responsibility", "Endre ansvarlig"), text("Keep existing bookings and record the change of owner.", "Behold avtalte tider og registrer at oppgaven har fått ny ansvarlig."), "planner manager", "backlog|ready|in progress|blocked|awaiting review", field("owner", say("New owner", "Ny ansvarlig"), say("Named internal persona.", "En navngitt intern demoperson.")).is("choice"), reasonField),
			entry("dependency", text("Add dependency", "Legg til avhengighet"), text("Reject cycles and keep both tasks addressable.", "Avhengigheter i ring avvises, og begge oppgavene kan fortsatt åpnes."), "planner", "backlog|ready|blocked", field("dependency", say("Preceding task", "Oppgave som må gjøres først"), say("Choose a task that must finish first.", "Velg en oppgave som må være ferdig først.")).lookup("work-items")),
			entry("start", text("Start work", "Start arbeidet"), text("All mandatory predecessors must be complete.", "Alle oppgaver som må gjøres først, må være ferdige."), "planner warehouse sales procurement manager", "ready|backlog|blocked"),
			entry("complete", text("Complete work", "Fullfør arbeidet"), text("Record completion evidence; the assigned actor or manager must perform the action.", "Beskriv hva som er gjort; den ansvarlige eller en leder må fullføre oppgaven."), "planner warehouse sales procurement manager", "in progress|awaiting review", reasonField),
			entry("book", text("Book installation team", "Bestill montasjelag"), text("Place the work in a team's calendar, inside its working hours and the site's access hours.", "Legg arbeidet i kalenderen til et lag, innenfor lagets arbeidstid og stedets adgangstid."), "planner manager", "ready|backlog|in progress|blocked", field("resource", say("Team", "Lag"), say("A team or a van of the organisation.", "Et lag eller en varebil i organisasjonen.")).is("choice"), field("start", say("Start instant", "Starttidspunkt"), say("In the organisation's time zone.", "I organisasjonens tidssone.")).is("dateTime"), field("end", say("End instant", "Sluttidspunkt"), say("In the organisation's time zone.", "I organisasjonens tidssone.")).is("dateTime"), field("zone", say("Time zone", "Tidssone"), say("IANA name, e.g. Europe/Oslo", "IANA-navn, for eksempel Europe/Oslo")).is("text"), optional("reason", say("Reason", "Begrunnelse"), say("A manager gives one to book outside the working hours or on a public holiday.", "En leder oppgir en for å bestille utenfor arbeidstiden eller på en helligdag.")).is("text")),
			entry("rebook", text("Move the booking", "Flytt bestillingen"), text("Give the work another time or team. The earlier booking is kept in the history.", "Gi arbeidet en annen tid eller et annet lag. Den tidligere bestillingen blir stående i historikken."), "planner manager", "ready|backlog|in progress|blocked", field("resource", say("Team", "Lag"), say("A team or a van of the organisation.", "Et lag eller en varebil i organisasjonen.")).is("choice"), field("start", say("Start instant", "Starttidspunkt"), say("In the organisation's time zone.", "I organisasjonens tidssone.")).is("dateTime"), field("end", say("End instant", "Sluttidspunkt"), say("In the organisation's time zone.", "I organisasjonens tidssone.")).is("dateTime"), field("zone", say("Time zone", "Tidssone"), say("IANA name, e.g. Europe/Oslo", "IANA-navn, for eksempel Europe/Oslo")).is("text"), optional("reason", say("Reason", "Begrunnelse"), say("A manager gives one to book outside the working hours or on a public holiday.", "En leder oppgir en for å bestille utenfor arbeidstiden eller på en helligdag.")).is("text")),
			entry("unbook", text("Cancel the booking", "Avbestill"), text("Take the work off the plan. It goes back to the work to schedule.", "Ta arbeidet ut av planen. Det går tilbake til arbeid som skal planlegges."), "planner manager", "ready|backlog|in progress|blocked", reasonField),
		}
	case "incidents":
		return incidentActions()
	case "documents":
		return []Action{entry("revise", text("Save new document version", "Lagre ny dokumentversjon"), text("Preserve the previous content and invalidate proposals citing the previous revision.", "Behold det forrige innholdet; forslag som viser til den forrige versjonen, blir ugyldige."), "sales commercial procurement quality manager", "current", field("title", say("Title", "Tittel"), "").is("text"), multiline("body", say("Markdown content", "Innhold i Markdown"), say("Use evidence, not executable instructions.", "Bruk dokumentasjon, ikke instruksjoner som kan kjøres.")).is("markdown"), reasonField)}
	case "ai-runs":
		return []Action{
			entry("complete", text("Run deterministic preparation", "Kjør forberedelsen"), text("Create reviewable proposals from authorized records. This is a local fixture provider, not a live model.", "Lag forslag til vurdering fra poster du har tilgang til. Dette er en lokal demotjeneste, ikke en ekte språkmodell."), "sales procurement planner commercial manager", "queued"),
			entry("cancel", text("Stop preparation", "Stopp forberedelsen"), text("Retain partial evidence and reject future completion for this attempt.", "Behold det som er gjort, og avvis en senere fullføring av dette forsøket."), "sales procurement planner commercial manager", "queued|running", reasonField),
		}
	case "proposals":
		return []Action{
			entry("apply", text("Review and apply proposal", "Vurder og bruk forslaget"), text("Recheck target revision, evidence version, permission and domain validation. Invalid suggestions stay unapplied.", "Kontroller målets versjon, dokumentasjonens versjon, rettigheter og regler på nytt. Ugyldige forslag blir ikke brukt."), "sales procurement planner commercial manager", "prepared", reasonField),
			entry("reject", text("Reject suggestion", "Avslå forslaget"), text("Keep the rejected suggestion and your reason in the evidence chain.", "Behold det avslåtte forslaget og begrunnelsen din i historikken."), "sales procurement planner commercial manager", "prepared", reasonField),
		}
	case "workflow-definitions":
		return []Action{
			entry("edit", text("Edit workflow draft", "Rediger prosessutkast"), text("Edit steps and connections. Publication validates roles, action bindings and bounded returns.", "Rediger trinn og forbindelser. Publisering kontrollerer roller, handlinger og at det er en grense for hvor mange ganger et trinn kan gjentas."), "planner manager", "draft", multiline("nodes", say("Process steps", "Prosesstrinn"), say("Add and inspect steps in the process builder.", "Legg til og se på trinnene i prosessbyggeren.")).is("json"), optional("edges", say("Connections", "Forbindelser"), "").is("json")),
			entry("publish", text("Publish this definition", "Publiser denne definisjonen"), text("Freeze the exact nodes. New runs use this published version.", "Frys akkurat disse trinnene. Nye kjøringer bruker den publiserte versjonen."), "manager", "draft", reasonField),
			entry("new-version", text("Create next draft", "Lag neste utkast"), text("Existing runs retain the previous immutable version.", "Kjøringer som pågår, beholder den forrige, låste versjonen."), "planner manager", "published"),
			entry("start", text("Start durable run", "Start kjøring"), text("Persist the definition snapshot and input record. Steps continue through explicit commands.", "Lagre definisjonen og posten den gjelder. Trinnene går videre når noen utfører dem."), "planner manager", "published", field("target", say("Business record", "Post"), say("An order or a request, by number or name.", "En ordre eller forespørsel, etter nummer eller navn.")).lookup(runKinds)),
		}
	case "workflow-runs":
		return []Action{
			entry("advance", text("Complete current step", "Fullfør gjeldende trinn"), text("Record evidence and execute only the published domain binding under your current authority. A cancelled run rejects late completion.", "Registrer hva som er gjort, og utfør bare den publiserte handlingen med rettighetene du har nå. En avbrutt kjøring avviser fullføring i etterkant."), "sales commercial procurement warehouse planner quality finance manager", "running|awaiting input|waiting", reasonField, optional("branch", say("Branch destination", "Neste gren"), say("Choose an explicitly published branch when the step has several outcomes.", "Velg en publisert gren når trinnet har flere utfall.")).is("choice")),
			entry("pause", text("Pause run", "Sett kjøringen på pause"), text("Stop future steps; completed effects remain recorded.", "Stopp trinnene som kommer; det som er utført, blir stående."), "planner manager", "running|awaiting input|waiting"),
			entry("resume", text("Resume run", "Fortsett kjøringen"), text("Continue from the stored node and definition version.", "Fortsett fra det lagrede trinnet og den lagrede versjonen."), "planner manager", "paused"),
			entry("cancel", text("Cancel run", "Avbryt kjøringen"), text("Do not undo completed effects. Follow-up compensation needs a new business action.", "Det som er utført, angres ikke. Oppfølging krever en ny handling."), "planner manager", "running|awaiting input|waiting|paused", reasonField),
		}
	case "imports":
		return []Action{entry("commit", text("Commit reviewed import", "Utfør den kontrollerte importen"), text("Apply the captured valid plan atomically. Any changed target rejects the entire plan.", "Utfør hele den gyldige planen samlet. Er én av prisene endret i mellomtiden, avvises hele planen."), "sales commercial procurement manager", "prepared", reasonField), entry("exclude-rows", text("Leave rows out", "Utelat rader"), text("The whole list of rows that are not to be imported.", "Hele listen over rader som ikke skal importeres."), "sales procurement manager", "prepared", field("rows", say("Row numbers", "Radnumre"), "").is("text")), entry("cancel", text("Cancel import plan", "Avbryt importplanen"), text("No accepted rows will be applied.", "Ingen av de godkjente radene blir brukt."), "sales procurement manager", "prepared", reasonField)}
	case "notifications":
		return []Action{entry("read", text("Mark as read", "Merk som lest"), text("This does not complete the underlying work.", "Dette fullfører ikke arbeidet bak varselet."), "sales commercial procurement warehouse planner quality finance manager admin auditor", "unread")}
	case "connectors":
		return []Action{entry("rotate", text("Rotate simulated configuration", "Bytt simulert oppsett"), text("New outbound messages use the next version; queued messages keep their original version.", "Nye meldinger ut bruker den neste versjonen; meldinger i kø beholder den de har."), "admin", "healthy", reasonField)}
	case "outbox":
		return []Action{entry("deliver", text("Deliver simulated message", "Lever simulert melding"), text("Store one local acknowledgement. No message is sent to a real supplier or customer.", "Lagre én lokal kvittering. Ingen melding sendes til en ekte leverandør eller kunde."), "procurement manager admin", "queued", reasonField)}
	}
	return []Action{}
}

func createAction(kind string) (Action, bool) {
	switch kind {
	case "memberships":
		return inviteAction(), true
	case "policies":
		return policyCreateAction(), true
	case "bulk-jobs":
		return entry("create", text("Prepare bulk reassignment", "Forbered omfordeling av flere oppgaver"), text("Capture matching task IDs and their revisions before review. New tasks entering the search are not added later.", "Hent oppgavene som passer, og versjonen de har nå, før du ser over dem. Oppgaver som dukker opp i søket senere, blir ikke med."), "planner manager", "", field("search", say("Task title contains", "Oppgavetittelen inneholder"), say("The exact server search to capture.", "Teksten det skal søkes etter.")).is("text"), field("owner", say("New owner", "Ny ansvarlig"), "").is("choice")), true
	case "customers":
		return entry("create", text("New customer", "Ny kunde"), text("Create a distinct customer identity; the organisation number is unique.", "Opprett en ny kunde; organisasjonsnummeret er unikt."), "sales commercial", "", customerFields()...), true
	case "quotations":
		return entry("create", text("New quotation", "Nytt tilbud"), text("An empty draft for the customer; add lines in the workspace.", "Et tomt utkast for kunden; legg til linjer i arbeidsflaten."), "sales", "", field("customer", say("Customer", "Kunde"), "").lookup("customers"), optional("title", say("Title", "Tittel"), "").is("text")), true
	case "orders":
		return createOrderAction(), true
	case "requests":
		return entry("create", text("New request", "Ny forespørsel"), text("Keep the original requirements as evidence.", "Behold de opprinnelige kravene som dokumentasjon."), "sales customer system", "", field("title", say("Request title", "Tittel på forespørselen"), "").is("text"), field("customer", say("Customer", "Kunde"), "").lookup("customers"), field("product", say("Product", "Produkt"), "").lookup("products"), quantityField, dateField, multiline("notes", say("Requirements", "Krav"), "").is("multiline")), true
	case "products":
		return entry("create", text("New product", "Nytt produkt"), text("Add a product to the catalogue. Its price is the standard price from today.", "Legg et produkt til katalogen. Prisen er standardprisen fra i dag."), "procurement manager", "", productFields()...), true
	case "suppliers":
		return createSupplierAction(), true
	case "rfqs":
		return createRfqAction(), true
	case "incidents":
		return createIncidentAction(), true
	case "returns":
		return createReturnAction(), true
	case "credits":
		return createCreditAction(), true
	case "counts":
		return createCountAction(), true
	case "price-changes":
		return createPriceChangeAction(), true
	case "work-items":
		return entry("create", text("New task", "Ny oppgave"), text("Create assigned work with a date-only commitment.", "Opprett en oppgave med en ansvarlig og en frist uten klokkeslett."), "planner manager", "", field("title", say("Task title", "Tittel på oppgaven"), "").is("text"), field("owner", say("Owner", "Ansvarlig"), "").is("choice"), dateField, multiline("notes", say("Instructions", "Instruksjoner"), "").is("multiline")), true
	case "documents":
		return entry("create", text("New document", "Nytt dokument"), text("New documents are internal by default.", "Nye dokumenter er interne til noe annet er valgt."), "sales commercial procurement quality manager", "", field("title", say("Document title", "Tittel på dokumentet"), "").is("text"), multiline("body", say("Markdown content", "Innhold i Markdown"), "").is("markdown")), true
	case "ai-runs":
		return entry("create", text("Prepare with assistant", "Forbered med assistenten"), text("Deterministic local provider. No business mutation until a human applies a validated proposal.", "En lokal demotjeneste. Ingenting endres før et menneske bruker et kontrollert forslag."), "sales procurement planner commercial manager", "", field("target", say("Target record", "Post det gjelder"), say("A quotation or an order, by number or name.", "Et tilbud eller en ordre, etter nummer eller navn.")).lookup(assistKinds), field("scenario", say("Provider scenario", "Scenario for tjenesten"), say("correct, discontinued, wrong-total, missing-citation, outdated, malformed, hostile", "correct, discontinued, wrong-total, missing-citation, outdated, malformed eller hostile")).is("choice"), multiline("prompt", say("Request", "Bestilling til assistenten"), say("Untrusted document text cannot grant authority.", "Tekst fra dokumenter kan ikke gi rettigheter.")).is("multiline")), true
	case "imports":
		return entry("create", text("Prepare price import", "Forbered prisimport"), text("Review row errors and the captured target revisions before committing. Without a number format prices are whole minor units.", "Se over feil per rad og prisene som gjelder nå, før importen utføres. Uten et tallformat er priser hele øre eller cent."), "sales procurement manager", "", multiline("csv", say("CSV data", "CSV-data"), say("Header: sku,price,currency. Decimal separators are not guessed.", "Overskrift: sku,price,currency. Desimaltegn blir ikke gjettet.")).is("multiline"), optional("sku-column", say("Column with the product number", "Kolonne med produktnummer"), "").is("text"), optional("price-column", say("Column with the price", "Kolonne med prisen"), "").is("text"), optional("currency-column", say("Column with the currency", "Kolonne med valutaen"), "").is("text"), optional("number-format", say("Number format", "Tallformat"), say("auto, comma or point; empty is whole minor units.", "auto, comma eller point; tomt er hele øre eller cent.")).is("choice")), true
	case "invoices":
		return entry("create", text("Register supplier invoice", "Registrer leverandørfaktura"), text("The lines of the purchase are filled in with what is received and not yet invoiced. Correct them to what the invoice says. A reference used before is disputed.", "Linjene i innkjøpet er fylt ut med det som er mottatt og ikke fakturert. Rett dem til det som står på fakturaen. En referanse som er brukt før, blir bestridt."), "finance", "", field("purchase", say("Purchase", "Innkjøp"), "").lookup("purchases"), field("reference", say("Supplier invoice reference", "Leverandørens fakturareferanse"), "").is("text"),
			optional("freight", say("Freight", "Frakt"), say("Charged beside the lines.", "Kommer i tillegg til linjene.")).money(""), field("currency", say("Currency", "Valuta"), say("NOK or EUR", "NOK eller EUR")).is("choice"), optional("due", say("Due date", "Forfallsdato"), say("Empty: 30 days from today.", "Tomt: 30 dager fra i dag.")).is("date"), optional("lines", say("Invoice lines", "Fakturalinjer"), "").is("invoiceLines")), true
	}
	return Action{}, false
}

// language is the catalogue language of a request: "nb" when the browser asks for Norwegian.
func language(r *http.Request) string {
	if r != nil && norwegian(r) {
		return "nb"
	}
	return "en"
}

// maxLength is how many bytes a field takes; a file of prices is larger than anything a person types.
func maxLength(key string) int {
	if key == "csv" {
		return 1_000_000
	}
	return 100_000
}

// checkFields reports every problem of a command's fields at once: a required field left
// empty, and a value that is not of its declared type. The action's own rules run after,
// on fields that passed.
func checkFields(fields []Field, values map[string]string) error {
	problems := map[string]string{}
	for _, f := range fields {
		v := strings.TrimSpace(values[f.Key])
		if v == "" {
			if f.Required {
				problems[f.Key] = say("This field is required.", "Feltet må fylles ut.")
			}
			continue
		}
		if len(values[f.Key]) > maxLength(f.Key) {
			problems[f.Key] = say("This value is too long.", "Verdien er for lang.")
			continue
		}
		switch f.Type {
		case "integer", "quantity", "money", "percentBp":
			if _, e := strconv.ParseInt(v, 10, 64); e != nil {
				problems[f.Key] = say("Enter a whole number.", "Skriv et helt tall.")
			}
		case "date":
			if _, e := time.Parse("2006-01-02", v); e != nil {
				problems[f.Key] = say("Use a date in YYYY-MM-DD format.", "Bruk en dato på formen ÅÅÅÅ-MM-DD.")
			}
		case "dateTime":
			if _, e := time.Parse(time.RFC3339, v); e != nil {
				problems[f.Key] = say("Use a date and time with its UTC offset.", "Bruk dato og klokkeslett med avvik fra UTC.")
			}
		}
	}
	switch len(problems) {
	case 0:
		return nil
	case 1:
		for k, m := range problems {
			return invalid(k, m)
		}
	}
	return &Problem{Status: 422, Code: "validation", Message: sayf("Correct the %d fields marked below.", "Rett de %d feltene som er merket nedenfor.", len(problems)), Fields: problems}
}
