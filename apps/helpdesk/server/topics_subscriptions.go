package main

// Product area 2, Subscriptions.
var topicsSubscriptions = []topicDef{
	{1, "Plan change", "Bytte av plan", 3, "normal", []string{"upgrade", "downgrade", "change plan"}, []string{"oppgradere", "bytte plan"}, []int{9},
		[]string{
			"Change to the {plan} plan", "Upgrade request: {plan}", "Downgrade before renewal ({inv})",
			"Move us from {plan} to Standard in {month}", "What does {plan} include?", "Switch plan without losing history",
			"Upgrade mid-month, how is it billed?", "Plan change not visible in the portal ({err})",
		},
		[]string{
			"We want to change plan to {plan} before the next invoice.",
			"We need to move to {plan} in {month}. Can this be done without a new contract?",
			"The portal shows the old plan after our change ({err}).",
		},
		[]string{
			"Vi vil bytte til {plan} før neste faktura.",
			"Vi må over på {plan} i {month}. Kan det gjøres uten ny avtale?",
		},
		[]string{"The plan was changed and takes effect on the next invoice.", "We switched the plan today and credited the unused days on {inv}."},
		[]string{"Planen er endret og gjelder fra neste faktura."}, "task"},
	{1, "Cancellation", "Oppsigelse", 3, "normal", []string{"cancel", "terminate"}, []string{"si opp", "oppsigelse"}, []int{10},
		[]string{
			"Cancel our subscription ({inv})", "Cancellation before {month}", "How do we cancel?",
			"Terminate the {plan} agreement", "Stop the renewal in {month}", "We are leaving: export and close the account",
			"Cancellation confirmation needed for {inv}", "Notice period question before cancelling",
		},
		[]string{
			"We need to cancel our subscription, reference {inv}.",
			"Please stop the renewal in {month}. We are moving to another system.",
			"What is the notice period for the {plan} plan? We plan to cancel.",
		},
		[]string{
			"Vi må si opp abonnementet, referanse {inv}.",
			"Vennligst stopp fornyelsen i {month}. Vi går over til et annet system.",
		},
		[]string{"The subscription ends at the end of the period.", "Cancellation confirmed; the account stays readable for 30 days."},
		[]string{"Abonnementet avsluttes ved periodens slutt."}, "task"},
	{1, "Proration question", "Spørsmål om forholdsmessig fakturering", 1, "low", []string{"proration", "prorated"}, []string{"forholdsmessig", "delperiode"}, []int{6},
		[]string{
			"Why is {inv} prorated?", "Prorated amount on {inv}", "Question about the partial month ({month})",
			"Odd amount after adding seats ({amt})", "How is the {plan} upgrade split over days?",
			"Explain the line items on {inv}", "Partial period charge of {amt}", "Credit for unused days after downgrade",
		},
		[]string{
			"Can you explain the prorated amount of {amt} on {inv}?",
			"We added seats in {month} and the charge looks odd. How is it calculated?",
			"Why did the upgrade to {plan} cost {amt} and not the full price?",
		},
		[]string{
			"Kan dere forklare delbeløpet på {amt} på {inv}?",
			"Vi la til lisenser i {month}, og beløpet ser rart ut. Hvordan beregnes det?",
		},
		[]string{"We explained how proration is calculated.", "We walked through the day-by-day split and the amount of {amt} is correct."},
		[]string{"Vi forklarte hvordan delperioden beregnes."}, "question"},
	{1, "Trial extension", "Forlenget prøveperiode", 3, "low", []string{"trial", "extend trial"}, []string{"prøveperiode", "forlenge"}, []int{9},
		[]string{
			"Extend our trial ({month})", "Trial ends before our board meeting", "More time to evaluate {plan}",
			"Trial expired, data still needed", "Two more weeks on the trial?", "Evaluation of {plan} needs a longer trial",
			"Trial account {err} locked early", "Can we reset the trial period?",
		},
		[]string{
			"Our trial ends soon and we need more time to test {plan}.",
			"The trial expired before finance could review it. Can it be extended into {month}?",
			"The trial account was locked with {err} two days early.",
		},
		[]string{
			"Prøveperioden går ut snart, og vi trenger mer tid til å teste {plan}.",
			"Prøven utløp før økonomi rakk å se på den. Kan den forlenges inn i {month}?",
		},
		[]string{"The trial was extended by 14 days.", "We added two weeks and reopened the trial account."},
		[]string{"Prøveperioden er forlenget med 14 dager."}, "task"},
}
