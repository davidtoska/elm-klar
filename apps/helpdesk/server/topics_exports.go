package main

// Product area 5, Exports and reports.
var topicsExports = []topicDef{
	{4, "Export download fails", "Eksport kan ikke lastes ned", 2, "normal", []string{"export download", "download fails"}, []string{"nedlasting", "eksport feiler"}, []int{1, 12},
		[]string{
			"Download of the {month} export fails", "Export for {month} stops at 90 percent", "Download link expired ({err})",
			"Export file is empty after download", "Browser says the export failed ({err})", "Large export times out",
			"Cannot fetch the accounting export", "Export link returns {err}",
		},
		[]string{
			"The export for {month} never finishes.",
			"The download link gives {err} when we click it.",
			"The file we get is empty, although the report has {amt} in it.",
		},
		[]string{
			"Eksporten for {month} blir aldri ferdig.",
			"Nedlastingslenken gir {err} når vi klikker på den.",
		},
		[]string{"The export was regenerated and downloads now.", "The link had expired; we created a new export and it downloads."},
		[]string{"Eksporten er laget på nytt og kan lastes ned."}, "question"},
	{4, "Wrong totals in export", "Feil summer i eksport", 2, "high", []string{"totals", "wrong sum"}, []string{"feil sum", "totalsum"}, []int{1, 8},
		[]string{
			"Wrong totals in the {month} export", "Sum differs from the portal ({amt})", "Export total is off by a few kroner",
			"VAT column does not add up in the export", "Report and export disagree for {month}", "Rounding differs between portal and CSV",
			"Duplicate rows inflate the total", "Credit notes missing from the sum",
		},
		[]string{
			"The total in the export for {month} differs from the portal by {amt}.",
			"The VAT column in the export does not add up to the invoice total on {inv}.",
			"Credit notes are missing from the export, so our sum is too high.",
		},
		[]string{
			"Summen i eksporten for {month} avviker fra portalen med {amt}.",
			"MVA-kolonnen i eksporten stemmer ikke med totalen på {inv}.",
		},
		[]string{"A rounding bug was fixed and the export regenerated.", "Credit notes are now included; the export matches the portal."},
		[]string{"En avrundingsfeil er rettet og eksporten laget på nytt."}, "incident"},
	{4, "Scheduled export missing", "Planlagt eksport uteblir", 2, "normal", []string{"scheduled export", "missing export"}, []string{"planlagt eksport", "mangler"}, []int{1},
		[]string{
			"Scheduled export missing for {month}", "No export mail on the first of the month", "Nightly export did not run ({err})",
			"Schedule disappeared after the plan change", "Export arrives on the wrong weekday", "Recipient list ignored by the schedule",
			"Weekly report never reached finance", "Export ran twice last night",
		},
		[]string{
			"The scheduled export for {month} did not arrive.",
			"Our weekly report stopped coming after we moved to {plan}.",
			"The schedule shows green but no mail reaches finance. Error on our side: {err}.",
		},
		[]string{
			"Den planlagte eksporten for {month} kom ikke.",
			"Ukerapporten vår sluttet å komme etter at vi gikk over til {plan}.",
		},
		[]string{"The schedule was re-created.", "The schedule had lost its recipient list; we restored it and sent the missed file."},
		[]string{"Planen er opprettet på nytt."}, "incident"},
	{4, "CSV encoding", "CSV-tegnsett", 2, "low", []string{"csv", "encoding"}, []string{"csv", "tegnsett"}, []int{6},
		[]string{
			"CSV shows broken characters ({month})", "Æ, ø and å look wrong in the CSV", "Semicolon or comma in the {month} export?",
			"Excel opens the export in one column", "Names with accents are garbled", "Decimal comma turns into a date",
			"Import into our ERP fails on encoding ({err})", "Leading zeros removed in CSV",
		},
		[]string{
			"The CSV from {month} shows broken characters where we have æ, ø and å.",
			"Excel puts everything in one column when we open the export.",
			"Amounts like {amt} become dates when we import the file.",
		},
		[]string{
			"CSV-filen fra {month} viser ødelagte tegn der vi har æ, ø og å.",
			"Excel legger alt i én kolonne når vi åpner eksporten.",
		},
		[]string{"We explained how to open the file as UTF-8.", "The file is UTF-8 with a byte order mark; importing it as text keeps the formatting."},
		[]string{"Vi forklarte hvordan filen åpnes som UTF-8."}, "question"},
}
