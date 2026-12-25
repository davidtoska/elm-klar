package main

// What the catalogue says to the staff, said to the customer who takes the action: its name, what it
// does, and what the answer says once it is done.

type customerWord struct{ name, about, done Text }

var customerWords = map[string]customerWord{
	"quotations.decline": {text("Decline this offer", "Takk nei til tilbudet"), text("Tell us why, so that we can do better next time. The offer is closed, and nothing is ordered.", "Fortell oss hvorfor, så vi kan gjøre det bedre neste gang. Tilbudet lukkes, og ingenting blir bestilt."),
		text("You declined the offer", "Du takket nei til tilbudet")},
	"quotations.accept": {text("Accept this offer", "Aksepter tilbudet"), text("You order what the offer says, at these prices. We confirm the order at once.", "Du bestiller det som står i tilbudet, til disse prisene. Vi bekrefter ordren med en gang."),
		text("You accepted the offer, and the order is made", "Du aksepterte tilbudet, og ordren er laget")},
	"quotations.ask-change": {text("Ask for a change", "Be om endring"), text("We read your message and send you a new offer. Nothing is ordered.", "Vi leser meldingen din og sender deg et nytt tilbud. Ingenting blir bestilt."),
		text("We have received your message", "Vi har mottatt meldingen din")},
	"requests.create": {text("New request", "Ny forespørsel"), text("Tell us what you need. We read it and make you an offer.", "Fortell oss hva du trenger. Vi leser det og gir deg et tilbud."),
		text("We have received your request", "Vi har mottatt forespørselen din")},
	"requests.edit": {text("Edit request", "Rediger forespørsel"), text("Change what you ask for. You can do it until we have made you an offer.", "Endre det du ber om. Det kan du gjøre til vi har laget et tilbud."),
		text("Your request is changed", "Forespørselen din er endret")},
	"order-changes.accept": {text("Accept the new delivery", "Aksepter den nye leveringen"), text("The order is changed as shown here. The first delivery day stays in the history.", "Ordren endres slik det står her. Den første leveringsdagen blir stående i historikken."),
		text("You accepted the new delivery", "Du aksepterte den nye leveringen")},
	"order-changes.reject": {text("Say no to the change", "Si nei til endringen"), text("The order stays as it was agreed.", "Ordren blir stående slik den var avtalt."),
		text("You said no to the change", "Du sa nei til endringen")},
	"shipments.deliver": {text("Confirm the delivery", "Bekreft leveringen"), text("Tell us that the goods have arrived at this site.", "Fortell oss at varene er kommet til dette stedet."),
		text("You confirmed the delivery", "Du bekreftet leveringen")},
	"shipments.fail-delivery": {text("Report a failed delivery", "Meld at leveringen mislyktes"), text("Tell us what went wrong. We contact you about a new day.", "Fortell oss hva som gikk galt. Vi tar kontakt om en ny dag."),
		text("We have received your report about the delivery", "Vi har mottatt meldingen din om leveringen")},
	"shipments.return": {text("Ask for a return", "Be om retur"), text("At most what was delivered and is not returned already. We answer before you send anything.", "Høyst det som er levert og ikke alt er returnert. Vi svarer før du sender noe."),
		text("We have received your return request", "Vi har mottatt ønsket ditt om retur")},
	"returns.create": {text("New return", "Ny retur"), text("Ask to send delivered goods back. We answer before you send anything.", "Be om å sende leverte varer tilbake. Vi svarer før du sender noe."),
		text("We have received your return request", "Vi har mottatt ønsket ditt om retur")},
	"incidents.create": {text("Report a problem", "Meld et problem"), text("Describe what is wrong with the goods. We read it and answer.", "Beskriv hva som er galt med varene. Vi leser det og svarer."),
		text("We have received your report", "Vi har mottatt meldingen din")},
}

func toCustomer(a Actor, kind string, action Action) Action {
	words, own := customerWords[kind+"."+action.ID]
	if a.Role != "customer" || !own {
		return action
	}
	action.Label, action.LabelNb, action.Description, action.DescriptionNb = words.name.En, words.name.Nb, words.about.En, words.about.Nb
	action.Fields = append([]Field{}, action.Fields...)
	for i := range action.Fields {
		f := &action.Fields[i]
		switch {
		case f.Key == "reason":
			f.Label, f.Hint = say("Your comment", "Kommentaren din"), say("We read what you write.", "Vi leser det du skriver.")
			if kind == "quotations" {
				f.Hint = say("We keep it with the offer.", "Vi tar vare på den sammen med tilbudet.")
			}
			if action.ID == "decline" {
				f.Hint = say("Must be filled in when the reason is Other.", "Må fylles ut når årsaken er Annet.")
			}
		case f.Key == "notes" && kind == "requests":
			f.Hint = say("Say also what you are not sure about.", "Skriv også det du er usikker på.")
		}
	}
	return action
}

// doneText is what the answer to a command says: the staff read which action is saved, the customer
// what it came to.
func doneText(a Actor, kind string, definition Action, about string) string {
	if words, own := customerWords[kind+"."+definition.ID]; own && a.Role == "customer" {
		return say(words.done.En, words.done.Nb) + " (" + about + ")."
	}
	return say("Saved: ", "Lagret: ") + definition.name() + " (" + about + ")."
}
