package main

// Product area 1, Invoices and payments. Slots in a pattern: {inv} invoice number, {amt}
// amount, {plan} plan name, {err} error code, {month} month name (seed_content.go fills them).
var topicsInvoices = []topicDef{
	{0, "Charged twice", "Trukket to ganger", 1, "high", []string{"charged twice", "double charge"}, []string{"trukket to ganger", "dobbelt trekk"}, []int{4, 8},
		[]string{
			"Charged twice for {inv}", "Double charge of {amt} on our card", "Two payments for the same invoice ({inv})",
			"Card debited twice, {amt} both times", "Duplicate payment on {inv}", "We paid {inv} and the money left our account twice",
			"Same amount taken two times in {month}", "Please check a double debit ({amt})",
		},
		[]string{
			"My card was charged twice for {inv}, {amt} each time.",
			"The statement shows two identical payments of {amt} for {inv}.",
			"We paid {inv} once but the bank shows two debits in {month}.",
		},
		[]string{
			"Kortet mitt ble belastet to ganger for {inv}, {amt} begge gangene.",
			"Kontoutskriften viser to like trekk på {amt} for {inv}.",
		},
		[]string{"The duplicate charge has been refunded.", "We found the second payment and refunded {amt} to the card."},
		[]string{"Det doble trekket er refundert."}, "question"},
	{0, "Refund request", "Refusjon", 1, "normal", []string{"refund", "money back"}, []string{"refusjon", "pengene tilbake"}, []int{4},
		[]string{
			"Refund for {inv}", "Please refund the unused seats ({inv})", "Refund for the {month} invoice",
			"Money back for the {plan} upgrade we reversed", "Request to refund {amt}", "Refund of a prepaid year",
			"Credit or refund for {inv}?", "We were billed after cancelling, refund {amt}",
		},
		[]string{
			"We would like a refund of {amt} for {inv}.",
			"We downgraded in {month} but were billed for {plan} anyway. Please refund the difference.",
			"The seats on {inv} were never used. Can we have the money back?",
		},
		[]string{
			"Vi ber om refusjon av {amt} for {inv}.",
			"Vi gikk ned i plan i {month}, men ble fakturert for {plan} likevel. Kan dere refundere differansen?",
		},
		[]string{"The refund has been issued and shows on the statement in 3-5 days.", "We approved the refund of {amt}; it is on its way back to the card."},
		[]string{"Refusjonen er utbetalt og vises på kontoutskriften om 3-5 dager."}, "question"},
	{0, "Invoice missing VAT number", "Faktura mangler MVA-nummer", 1, "normal", []string{"vat", "tax number"}, []string{"mva", "organisasjonsnummer"}, []int{8},
		[]string{
			"Invoice {inv} is missing a VAT number", "VAT number missing on {inv}", "Corrected invoice needed for {inv}",
			"Our accountant rejects {inv}: no organisation number", "Add the VAT number to the {month} invoice",
			"Tax details wrong on {inv}", "Reissue {inv} with our VAT number", "Cannot book {inv} without MVA",
		},
		[]string{
			"Invoice {inv} has no VAT number and our accountant cannot book it.",
			"The {month} invoice shows the wrong company details. We need a corrected copy.",
			"Please reissue {inv} with our organisation number, the audit is next week.",
		},
		[]string{
			"Faktura {inv} mangler MVA-nummer, og regnskapsfører kan ikke bokføre den.",
			"Fakturaen for {month} har feil firmaopplysninger. Vi trenger en korrigert kopi.",
		},
		[]string{"A corrected invoice with the VAT number has been sent.", "We updated the billing details and reissued {inv} as a credit note plus a new invoice."},
		[]string{"En korrigert faktura med MVA-nummer er sendt."}, "question"},
	{0, "Payment failed", "Betaling feilet", 1, "high", []string{"payment failed", "card declined"}, []string{"betaling feilet", "kort avvist"}, []int{8},
		[]string{
			"Card declined for {inv}", "Cannot pay {inv}", "Payment page shows error {err}",
			"Renewal failed with {err}", "New card is rejected at checkout ({amt})", "Payment stuck on processing for {inv}",
			"Bank approves but the portal says failed ({err})", "Cannot settle {amt} before the due date",
		},
		[]string{
			"The payment page shows error {err} when I pay {inv}.",
			"Our new card is declined although the bank says it is fine. The amount is {amt}.",
			"The payment hangs on processing and then fails with {err}.",
		},
		[]string{
			"Betalingssiden viser feil {err} når jeg betaler {inv}.",
			"Det nye kortet vårt blir avvist selv om banken sier det er i orden. Beløpet er {amt}.",
		},
		[]string{"The payment went through after the card was updated.", "The card issuer blocked the first attempt; the second one with 3-D Secure succeeded."},
		[]string{"Betalingen gikk gjennom etter at kortet ble oppdatert."}, "incident"},
}
