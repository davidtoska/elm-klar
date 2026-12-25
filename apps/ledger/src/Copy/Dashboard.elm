module Copy.Dashboard exposing
    ( bankLabel
    , className
    , classes
    , closeAllClosed
    , closeDue
    , closeOpen
    , closeOverdue
    , closeStatus
    , closeSummary
    , costClassesTitle
    , createInvoice
    , emptyDescription
    , emptyTitle
    , forYou
    , forYouApprovals
    , forYouBills
    , forYouDrafts
    , forYouNothing
    , forYouOverdue
    , forecastBalance
    , forecastPayments
    , forecastReceipts
    , forecastTitle
    , importBank
    , invoicedCaption
    , invoicedLabel
    , margin
    , myDrafts
    , myOverdue
    , overdueCaption
    , resultLabel
    , vatCaption
    , vatLabel
    )

{-| The texts of the dashboard that Copy.Reports does not hold (S18).
-}

import Klar.Locale as Locale exposing (Locale)


vatLabel : Locale -> String
vatLabel locale =
    Locale.pick locale { nb = "Mva å betale", en = "VAT payable" }


vatCaption : Locale -> String -> String
vatCaption locale due =
    Locale.pick locale { nb = "Forfaller " ++ due, en = "Due " ++ due }


resultLabel : Locale -> String
resultLabel locale =
    Locale.pick locale { nb = "Resultat denne måneden", en = "Result this month" }


margin : Locale -> String -> String
margin locale percent =
    Locale.pick locale { nb = "Bruttomargin " ++ percent ++ " %", en = "Gross margin " ++ percent ++ "%" }


bankLabel : Locale -> String
bankLabel locale =
    Locale.pick locale { nb = "Banklinjer å avstemme", en = "Bank lines to reconcile" }


invoicedLabel : Locale -> String
invoicedLabel locale =
    Locale.pick locale { nb = "Fakturert denne måneden", en = "Invoiced this month" }


invoicedCaption : Locale -> Int -> String
invoicedCaption locale n =
    Locale.pick locale
        { nb = String.fromInt n ++ " fakturaer"
        , en =
            if n == 1 then
                "1 invoice"

            else
                String.fromInt n ++ " invoices"
        }


overdueCaption : Locale -> Int -> String -> String
overdueCaption locale n amount =
    Locale.pick locale { nb = amount ++ " forfalt på " ++ String.fromInt n, en = amount ++ " overdue on " ++ String.fromInt n }


myDrafts : Locale -> String
myDrafts locale =
    Locale.pick locale { nb = "Mine kladder", en = "My drafts" }


myOverdue : Locale -> String
myOverdue locale =
    Locale.pick locale { nb = "Mine kunder med forfalte fakturaer", en = "My overdue customers" }


forecastTitle : Locale -> String
forecastTitle locale =
    Locale.pick locale { nb = "Kontantprognose, åtte uker (kroner)", en = "Cash forecast, eight weeks (kroner)" }


forecastReceipts : Locale -> String
forecastReceipts locale =
    Locale.pick locale { nb = "Forventet inn", en = "Expected receipts" }


forecastPayments : Locale -> String
forecastPayments locale =
    Locale.pick locale { nb = "Forventet ut", en = "Expected payments" }


forecastBalance : Locale -> String
forecastBalance locale =
    Locale.pick locale { nb = "Beregnet bankbeholdning", en = "Projected bank balance" }


costClassesTitle : Locale -> String
costClassesTitle locale =
    Locale.pick locale { nb = "Kostnader etter klasse i år", en = "Costs by class this year" }


className : Locale -> String -> String
className locale class =
    case class of
        "4" ->
            Locale.pick locale { nb = "Varekostnad", en = "Cost of goods" }

        "5" ->
            Locale.pick locale { nb = "Lønn", en = "Payroll" }

        "6" ->
            Locale.pick locale { nb = "Driftskostnader", en = "Operating costs" }

        "7" ->
            Locale.pick locale { nb = "Andre driftskostnader", en = "Other operating costs" }

        _ ->
            Locale.pick locale { nb = "Finans", en = "Financial items" }


classes : Locale -> String
classes locale =
    Locale.pick locale { nb = "Klasse", en = "Class" }


forYou : Locale -> String
forYou locale =
    Locale.pick locale { nb = "For deg", en = "For you" }


forYouDrafts : Locale -> Int -> String
forYouDrafts locale n =
    if n == 1 then
        Locale.pick locale { nb = "1 fakturakladd av deg", en = "1 of your invoices is a draft" }

    else
        Locale.pick locale { nb = String.fromInt n ++ " fakturakladder av deg", en = String.fromInt n ++ " of your invoices are drafts" }


forYouOverdue : Locale -> Int -> String
forYouOverdue locale n =
    if n == 1 then
        Locale.pick locale { nb = "1 av kundene dine har forfalte fakturaer", en = "1 of your customers is overdue" }

    else
        Locale.pick locale { nb = String.fromInt n ++ " av kundene dine har forfalte fakturaer", en = String.fromInt n ++ " of your customers are overdue" }


forYouApprovals : Locale -> Int -> String
forYouApprovals locale n =
    if n == 1 then
        Locale.pick locale { nb = "1 periode venter på din godkjenning", en = "1 period waits for your approval" }

    else
        Locale.pick locale { nb = String.fromInt n ++ " perioder venter på din godkjenning", en = String.fromInt n ++ " periods wait for your approval" }


forYouBills : Locale -> Int -> String -> String
forYouBills locale n sum =
    if n == 1 then
        Locale.pick locale { nb = "1 regning venter på din godkjenning (" ++ sum ++ ")", en = "1 bill waits for your approval (" ++ sum ++ ")" }

    else
        Locale.pick locale { nb = String.fromInt n ++ " regninger venter på din godkjenning (" ++ sum ++ ")", en = String.fromInt n ++ " bills wait for your approval (" ++ sum ++ ")" }


forYouNothing : Locale -> String
forYouNothing locale =
    Locale.pick locale { nb = "Ingenting venter på deg.", en = "Nothing is waiting for you." }


emptyTitle : Locale -> String
emptyTitle locale =
    Locale.pick locale { nb = "Ingenting er bokført ennå", en = "Nothing is booked yet" }


emptyDescription : Locale -> String
emptyDescription locale =
    Locale.pick locale
        { nb = "Importer et bankutskrift eller lag den første fakturaen, så fylles dashbordet."
        , en = "Import a bank statement or create the first invoice and the dashboard fills in."
        }


importBank : Locale -> String
importBank locale =
    Locale.pick locale { nb = "Importer bankutskrift", en = "Import a bank statement" }


createInvoice : Locale -> String
createInvoice locale =
    Locale.pick locale { nb = "Lag den første fakturaen", en = "Create the first invoice" }


closeStatus : Locale -> String
closeStatus locale =
    Locale.pick locale { nb = "Lukkestatus", en = "Close status" }


closeAllClosed : Locale -> String
closeAllClosed locale =
    Locale.pick locale { nb = "Alle avsluttede perioder er lukket.", en = "Every finished period is closed." }


closeSummary : Locale -> String -> String -> Int -> Int -> String
closeSummary locale label status failing total =
    let
        state =
            case status of
                "closing" ->
                    Locale.pick locale { nb = "venter på godkjenning", en = "waiting for approval" }

                _ ->
                    Locale.pick locale { nb = "åpen", en = "open" }
    in
    Locale.pick locale
        { nb = label ++ " er " ++ state ++ ": " ++ String.fromInt failing ++ " av " ++ String.fromInt total ++ " kontroller feiler"
        , en = label ++ " is " ++ state ++ ": " ++ String.fromInt failing ++ " of " ++ String.fromInt total ++ " checks failing"
        }


closeDue : Locale -> String -> String
closeDue locale due =
    Locale.pick locale { nb = "Frist for lukking " ++ due, en = "Close due " ++ due }


closeOverdue : Locale -> String -> String
closeOverdue locale due =
    Locale.pick locale { nb = "Forfalt siden " ++ due, en = "Overdue since " ++ due }


closeOpen : Locale -> String -> String
closeOpen locale label =
    Locale.pick locale { nb = "Åpne perioden " ++ label, en = "Open period " ++ label }
