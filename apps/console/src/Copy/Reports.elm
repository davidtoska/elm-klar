module Copy.Reports exposing
    ( chartTitle
    , chartTotal
    , colChurn
    , colClosing
    , colContraction
    , colCurrency
    , colExpansion
    , colIncluded
    , colMonth
    , colName
    , colNet
    , colNew
    , colOpening
    , colOver
    , colPlan
    , colQuantity
    , colRate
    , colReactivation
    , colShare
    , currencyEach
    , currencyLabel
    , currencyNok
    , emptyText
    , emptyTitle
    , exportCsv
    , filterOver
    , last12
    , listTitle
    , metricLabel
    , monthLabel
    , monthTotal
    , navTitle
    , overBadge
    , perCurrencyTitle
    , rangeLabel
    , ratesTitle
    , revenueIntro
    , revenueTitle
    , searchPlaceholder
    , shortcutRevenue
    , tableLabel
    , usageChartTitle
    , usageIntro
    , usageTitle
    )

{-| The words of the two reports (E1).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


revenueTitle : Locale -> String
revenueTitle locale =
    pick locale "Inntektsrapport" "Revenue report"


usageTitle : Locale -> String
usageTitle locale =
    pick locale "Bruksrapport" "Usage report"


revenueIntro : Locale -> String
revenueIntro locale =
    pick locale "Endringer i månedlig gjentakende inntekt (MRR) per måned." "Movements of monthly recurring revenue (MRR) per month."


usageIntro : Locale -> String
usageIntro locale =
    pick locale "Bruk per måned og hvilke organisasjoner som bruker mest." "Usage per month and the organisations that use the most."


rangeLabel : Locale -> String
rangeLabel locale =
    pick locale "Perioden (hele måneder, høyst 24)" "Period (whole months, at most 24)"


currencyLabel : Locale -> String
currencyLabel locale =
    pick locale "Vis beløp" "Show amounts"


currencyNok : Locale -> String
currencyNok locale =
    pick locale "Omregnet til NOK" "Converted to NOK"


currencyEach : Locale -> String
currencyEach locale =
    pick locale "Per valuta" "Per currency"


chartTitle : Locale -> String
chartTitle locale =
    pick locale "MRR-endringer per måned (NOK)" "MRR movements per month (NOK)"


chartTotal : Locale -> String -> String
chartTotal locale amount =
    pick locale ("Netto endring i perioden: " ++ amount) ("Net change in the period: " ++ amount)


tableLabel : Locale -> String
tableLabel locale =
    pick locale "MRR per måned" "MRR per month"


colMonth : Locale -> String
colMonth locale =
    pick locale "Måned" "Month"


colOpening : Locale -> String
colOpening locale =
    pick locale "Inngående" "Opening"


colNew : Locale -> String
colNew locale =
    pick locale "Nye" "New"


colExpansion : Locale -> String
colExpansion locale =
    pick locale "Utvidelse" "Expansion"


colContraction : Locale -> String
colContraction locale =
    pick locale "Nedgang" "Contraction"


colChurn : Locale -> String
colChurn locale =
    pick locale "Frafall" "Churn"


colReactivation : Locale -> String
colReactivation locale =
    pick locale "Reaktivert" "Reactivation"


colNet : Locale -> String
colNet locale =
    pick locale "Netto" "Net"


colClosing : Locale -> String
colClosing locale =
    pick locale "Utgående" "Closing"


colCurrency : Locale -> String
colCurrency locale =
    pick locale "Valuta" "Currency"


colRate : Locale -> String
colRate locale =
    pick locale "Kurs til NOK" "Rate to NOK"


perCurrencyTitle : Locale -> String -> String
perCurrencyTitle locale currency =
    pick locale ("MRR i " ++ currency) ("MRR in " ++ currency)


ratesTitle : Locale -> String
ratesTitle locale =
    pick locale "Valutakurser brukt" "Exchange rates used"


emptyTitle : Locale -> String
emptyTitle locale =
    pick locale "Ingen abonnementer i perioden" "No subscriptions in this range"


emptyText : Locale -> String
emptyText locale =
    pick locale "Velg en annen periode." "Choose another range."


last12 : Locale -> String
last12 locale =
    pick locale "Siste 12 måneder" "Last 12 months"


exportCsv : Locale -> String
exportCsv locale =
    pick locale "Last ned CSV" "Download CSV"


metricLabel : Locale -> String
metricLabel locale =
    pick locale "Måling" "Metric"


monthLabel : Locale -> String
monthLabel locale =
    pick locale "Måned for listen" "Month of the list"


usageChartTitle : Locale -> String -> String
usageChartTitle locale metric =
    pick locale (metric ++ " per måned") (metric ++ " per month")


listTitle : Locale -> String -> String
listTitle locale month =
    pick locale ("Organisasjoner i " ++ month) ("Organisations in " ++ month)


monthTotal : Locale -> String -> String
monthTotal locale amount =
    pick locale ("Totalt i måneden: " ++ amount) ("Month total: " ++ amount)


colName : Locale -> String
colName locale =
    pick locale "Organisasjon" "Organisation"


colPlan : Locale -> String
colPlan locale =
    pick locale "Plan" "Plan"


colQuantity : Locale -> String
colQuantity locale =
    pick locale "Mengde" "Quantity"


colIncluded : Locale -> String
colIncluded locale =
    pick locale "Inkludert" "Included"


colShare : Locale -> String
colShare locale =
    pick locale "Andel" "Share"


colOver : Locale -> String
colOver locale =
    pick locale "Kvote" "Quota"


overBadge : Locale -> String
overBadge locale =
    pick locale "Over kvote" "Over quota"


filterOver : Locale -> String
filterOver locale =
    pick locale "Bare over kvote" "Over quota only"


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    pick locale "Søk i organisasjoner" "Search organisations"


navTitle : Locale -> String
navTitle locale =
    pick locale "Rapporter" "Reports"


shortcutRevenue : Locale -> String
shortcutRevenue locale =
    pick locale "Gå til inntektsrapporten" "Go to the revenue report"
