package main

// Product area 6, Mobile app.
var topicsMobile = []topicDef{
	{5, "App crashes on login", "Appen krasjer ved innlogging", 2, "high", []string{"crash", "crashes"}, []string{"krasj", "krasjer"}, []int{1},
		[]string{
			"App crashes on login ({err})", "Crash after the {month} update", "Mobile app closes at sign-in",
			"White screen after the biometric prompt", "App restarts in a loop on Android", "Crash on iPhone when opening invoices",
			"Cannot open the app since the update ({err})", "App quits when switching company",
		},
		[]string{
			"The app crashes right after sign-in ({err}).",
			"Since the {month} update the app closes as soon as I enter my PIN.",
			"On our company phones the app shows a white screen and quits.",
		},
		[]string{
			"Appen krasjer rett etter innlogging ({err}).",
			"Siden oppdateringen i {month} lukker appen seg så fort jeg taster PIN-koden.",
		},
		[]string{"A fix shipped in the latest app version.", "The crash came from a corrupted local cache; version 4.2 clears it on start."},
		[]string{"En rettelse er sluppet i siste appversjon."}, "incident"},
	{5, "Push notifications missing", "Mangler push-varsler", 2, "normal", []string{"push", "notification"}, []string{"push", "varsel"}, []int{1},
		[]string{
			"No push notifications ({month})", "Notifications stopped on our Android phones", "Push is late by an hour",
			"Payment alerts never reach the app", "Only some users get push", "Notification settings reset after update",
			"Silent push after reinstall ({err})", "Approval requests arrive too late",
		},
		[]string{
			"Push notifications stopped arriving on our phones after {month}.",
			"Approval requests only show up when we open the app.",
			"Notifications work on iPhone but not on Android ({err}).",
		},
		[]string{
			"Push-varsler sluttet å komme på telefonene våre etter {month}.",
			"Godkjenningsforespørsler dukker bare opp når vi åpner appen.",
		},
		[]string{"The notification token was refreshed.", "Battery optimisation was blocking the app; we sent steps to exclude it."},
		[]string{"Varslingstokenet er fornyet."}, "question"},
	{5, "Receipt scan fails", "Kvitteringsskanning feiler", 2, "low", []string{"receipt", "scan"}, []string{"kvittering", "skann"}, []int{1},
		[]string{
			"Receipt scan fails ({err})", "Scanner cannot read a receipt of {amt}", "Receipt photo is rejected",
			"Scan finds the wrong total", "Camera permission loop in the scanner", "Foreign receipts are not recognised",
			"Scan duplicates the same line", "Crumpled receipt cannot be read",
		},
		[]string{
			"The app cannot scan the receipt for {amt}.",
			"The scanner reads the wrong total on long receipts.",
			"Every photo is rejected with {err}, even in good light.",
		},
		[]string{
			"Appen kan ikke skanne kvitteringen på {amt}.",
			"Skanneren leser feil sum på lange kvitteringer.",
		},
		[]string{"We improved the scanner and asked for a new photo.", "The camera permission had been revoked; after enabling it the scan works."},
		[]string{"Vi forbedret skanneren og ba om nytt bilde."}, "question"},
	{5, "App shows old data", "Appen viser gamle data", 2, "normal", []string{"old data", "stale"}, []string{"gamle data", "utdatert"}, []int{1},
		[]string{
			"App shows old data ({month})", "Balance in the app is stale", "Pull to refresh does nothing",
			"Invoices missing in the app but present in the portal", "App still shows the old plan", "Offline mode never syncs ({err})",
			"Numbers in the app lag a day behind", "Cannot see this week's payments",
		},
		[]string{
			"The app shows data from last week, the portal is correct ({err}).",
			"Pull to refresh does nothing and the balance is wrong.",
			"New invoices are in the portal but not in the app since {month}.",
		},
		[]string{
			"Appen viser data fra forrige uke, portalen er riktig ({err}).",
			"Dra for å oppdatere gjør ingenting, og saldoen er feil.",
		},
		[]string{"The cache was cleared remotely.", "A sync job had stalled for the account; it was restarted and the app is current."},
		[]string{"Hurtigbufferen er tømt på avstand."}, "question"},
}
