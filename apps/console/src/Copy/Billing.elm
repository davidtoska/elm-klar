module Copy.Billing exposing
    ( allFeatures
    , byKeyEmpty
    , byKeyTitle
    , calcAgree
    , calcHardCap
    , calcIntro
    , calcLocal
    , calcMetric
    , calcPlan
    , calcQuantity
    , calcServer
    , calcTitle
    , calcTotal
    , changePlan
    , colCalls
    , colEffective
    , colErrors
    , colFrom
    , colKey
    , colLast
    , colMetric
    , colPlan
    , colPrice
    , colTo
    , colUnitPrice
    , colVersion
    , compareHide
    , compareShow
    , compareTitle
    , currencyLabel
    , currentVersion
    , exportCsv
    , features
    , hardCapText
    , hardCapTitle
    , heatTitle
    , history
    , included
    , linesOf
    , meterTitle
    , metricName
    , monthlyPrice
    , perMonth
    , perMonthBars
    , period
    , periodLabel
    , plansIntro
    , plansTitle
    , projection
    , quotaReachedBody
    , quotaReachedTitle
    , seatPrice
    , seatsTitle
    , serverFailed
    , tenantsOn
    , tiersEmpty
    , tiersTitle
    , unlimitedTier
    , usageIntro
    , usageTitle
    , weekdays
    )

{-| The texts of the plan list, the price calculator and the usage screen (S18).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


plansTitle : Locale -> String
plansTitle locale =
    pick locale "Planer" "Plans"


plansIntro : Locale -> String
plansIntro locale =
    pick locale "Prisliste, grenser og inkluderte funksjoner. Prisene gjelder per måned i valgt valuta." "The price list, the limits and the included features. Prices are per month in the chosen currency."


usageTitle : Locale -> String
usageTitle locale =
    pick locale "Bruk" "Usage"


usageIntro : Locale -> String
usageIntro locale =
    pick locale "Bruk mot planen. Månedsbruk måles i UTC." "Usage against the plan. Months are measured in UTC."


currencyLabel : Locale -> String
currencyLabel locale =
    pick locale "Valuta" "Currency"


monthlyPrice : Locale -> String
monthlyPrice locale =
    pick locale "Pris per måned" "Price per month"


seatPrice : Locale -> String
seatPrice locale =
    pick locale "Pris per plass" "Price per seat"


perMonth : Locale -> String
perMonth locale =
    pick locale "per måned" "per month"


included : Locale -> String
included locale =
    pick locale "Inkludert" "Included"


features : Locale -> String
features locale =
    pick locale "Funksjoner" "Features"


allFeatures : Locale -> String
allFeatures locale =
    pick locale "Ingen ekstra funksjoner" "No extra features"


tenantsOn : Locale -> Int -> String
tenantsOn locale n =
    pick locale (String.fromInt n ++ " organisasjoner") (String.fromInt n ++ " organisations")


compareShow : Locale -> String
compareShow locale =
    pick locale "Sammenlign planer" "Compare plans"


compareHide : Locale -> String
compareHide locale =
    pick locale "Skjul sammenligning" "Hide comparison"


compareTitle : Locale -> String
compareTitle locale =
    pick locale "Sammenligning av planer" "Plan comparison"


metricName : Locale -> String -> String
metricName locale metric =
    case metric of
        "api_calls" ->
            pick locale "API-kall" "API calls"

        "events_delivered" ->
            pick locale "Leverte hendelser" "Events delivered"

        "storage_gb" ->
            pick locale "Lagring (GB)" "Storage (GB)"

        "seats" ->
            pick locale "Plasser" "Seats"

        _ ->
            metric


tiersTitle : Locale -> String -> String
tiersTitle locale plan =
    pick locale ("Pristrinn for bruk over det som er inkludert, " ++ plan) ("Usage tiers above the included amount, " ++ plan)


tiersEmpty : Locale -> String
tiersEmpty locale =
    pick locale "Planen har ingen overforbruk: den stopper ved grensen." "This plan has no overage: it stops at its limit."


colMetric : Locale -> String
colMetric locale =
    pick locale "Måling" "Metric"


colFrom : Locale -> String
colFrom locale =
    pick locale "Fra enhet" "From unit"


colTo : Locale -> String
colTo locale =
    pick locale "Til enhet" "Up to unit"


colUnitPrice : Locale -> String
colUnitPrice locale =
    pick locale "Pris per enhet" "Price per unit"


unlimitedTier : Locale -> String
unlimitedTier locale =
    pick locale "og over" "and above"


history : Locale -> String
history locale =
    pick locale "Prishistorikk" "Price history"


colPlan : Locale -> String
colPlan locale =
    pick locale "Plan" "Plan"


colVersion : Locale -> String
colVersion locale =
    pick locale "Versjon" "Version"


colEffective : Locale -> String
colEffective locale =
    pick locale "Gjelder fra" "Effective from"


colPrice : Locale -> String
colPrice locale =
    pick locale "Pris per måned" "Price per month"


currentVersion : Locale -> String
currentVersion locale =
    pick locale "gjeldende" "current"


calcTitle : Locale -> String
calcTitle locale =
    pick locale "Prisberegner" "Price calculator"


calcIntro : Locale -> Int -> String -> String
calcIntro locale quantity metric =
    pick locale ("Hva koster " ++ String.fromInt quantity ++ " " ++ metric ++ " i måneden?") ("What does " ++ String.fromInt quantity ++ " " ++ metric ++ " cost per month?")


calcPlan : Locale -> String
calcPlan locale =
    pick locale "Plan" "Plan"


calcMetric : Locale -> String
calcMetric locale =
    pick locale "Måling" "Metric"


calcQuantity : Locale -> String
calcQuantity locale =
    pick locale "Mengde i måneden" "Quantity per month"


calcTotal : Locale -> String -> String
calcTotal locale amount =
    pick locale ("Bruk over det inkluderte koster " ++ amount ++ " i måneden.") ("Usage above the included amount costs " ++ amount ++ " per month.")


calcLocal : Locale -> String
calcLocal locale =
    pick locale "Regnet i nettleseren" "Worked out in the browser"


calcServer : Locale -> String
calcServer locale =
    pick locale "Svar fra serveren" "The server's answer"


calcAgree : Locale -> String
calcAgree locale =
    pick locale "Nettleseren og serveren regner likt." "The browser and the server agree."


calcHardCap : Locale -> String
calcHardCap locale =
    pick locale "Free har en fast grense: kallene stoppes (429) i stedet for å koste noe." "Free has a hard limit: calls are refused (429) instead of costing anything."


serverFailed : Locale -> String
serverFailed locale =
    pick locale "Serveren kunne ikke regne ut prisen." "The server could not work out the price."


linesOf : Locale -> Int -> String
linesOf locale n =
    pick locale (String.fromInt n ++ " trinn") (String.fromInt n ++ " tiers")


changePlan : Locale -> String
changePlan locale =
    pick locale "Bytt plan" "Change plan"


period : Locale -> String
period locale =
    pick locale "Periode" "Period"


periodLabel : Locale -> String -> String
periodLabel locale key =
    case key of
        "lastMonth" ->
            pick locale "Forrige måned" "Last month"

        "last30" ->
            pick locale "Siste 30 dager" "Last 30 days"

        "last12" ->
            pick locale "Siste 12 måneder" "Last 12 months"

        _ ->
            pick locale "Denne måneden" "This month"


meterTitle : Locale -> String -> String
meterTitle locale metric =
    metricName locale metric


seatsTitle : Locale -> String
seatsTitle locale =
    pick locale "Plasser" "Seats"


projection : Locale -> String -> String -> String -> String
projection locale used projected includedText =
    pick locale
        ("Brukt " ++ used ++ " av " ++ includedText ++ ". Med dagens takt blir det " ++ projected ++ " ved månedens slutt.")
        ("Used " ++ used ++ " of " ++ includedText ++ ". At the current pace it ends the month at " ++ projected ++ ".")


perMonthBars : Locale -> String -> String
perMonthBars locale metric =
    pick locale (metric ++ ", per måned") (metric ++ ", per month")


hardCapTitle : Locale -> String
hardCapTitle locale =
    pick locale "Grensen for API-kall er nådd" "The API call limit is reached"


hardCapText : Locale -> String
hardCapText locale =
    pick locale "Planen har en fast grense, så nye kall avvises med 429 til måneden er slutt eller planen byttes." "The plan has a hard limit, so new calls are refused with 429 until the month ends or the plan is changed."


heatTitle : Locale -> String
heatTitle locale =
    pick locale "Kall etter ukedag og time, siste 7 dager (UTC)" "Requests by weekday and hour, last 7 days (UTC)"


weekdays : Locale -> List String
weekdays locale =
    if Locale.toCode locale == "nb" then
        [ "man", "tir", "ons", "tor", "fre", "lør", "søn" ]

    else
        [ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" ]


byKeyTitle : Locale -> String
byKeyTitle locale =
    pick locale "Etter API-nøkkel, siste 7 dager" "By API key, last 7 days"


byKeyEmpty : Locale -> String
byKeyEmpty locale =
    pick locale "Ingen kall siste 7 dager." "No calls in the last 7 days."


colKey : Locale -> String
colKey locale =
    pick locale "Nøkkel" "Key"


colCalls : Locale -> String
colCalls locale =
    pick locale "Kall" "Calls"


colErrors : Locale -> String
colErrors locale =
    pick locale "Feil" "Errors"


colLast : Locale -> String
colLast locale =
    pick locale "Sist brukt" "Last call"


exportCsv : Locale -> String
exportCsv locale =
    pick locale "Eksporter CSV" "Export CSV"


quotaReachedTitle : Locale -> String
quotaReachedTitle locale =
    pick locale "Bruksgrense nådd" "A usage threshold was reached"


quotaReachedBody : Locale -> String -> String -> String
quotaReachedBody locale name percent =
    pick locale (name ++ " har nådd " ++ percent ++ " % av planen.") (name ++ " reached " ++ percent ++ " percent of the plan.")
