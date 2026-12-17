module Copy.Reports exposing
    ( alertsLead
    , alertsTitle
    , chartAlerts
    , chartMtta
    , chartMttr
    , chartTimes
    , chartWeeks
    , colFirings
    , colImpact
    , colIncidents
    , colMedian
    , colMttr
    , colPaged
    , colQuick
    , colRule
    , colService
    , dashNoValue
    , emptyBody
    , emptyTitle
    , exportCsv
    , firingsPerDay
    , group
    , navAlerts
    , navReliability
    , periodLabel
    , preset12Months
    , preset30
    , preset7
    , preset90
    , reliabilityLead
    , reliabilityTitle
    , severityName
    , tableAlerts
    , tableServices
    , tileFirings
    , tileImpact
    , tileIncidents
    , tileMedian
    , tileMtta
    , tileMttr
    , tilePaged
    , tileRules
    )

{-| The texts of the two reports (reliability, alert noise).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


group : Locale -> String
group l =
    pick l "Reports" "Rapporter"


navReliability : Locale -> String
navReliability l =
    pick l "Reliability" "Pålitelighet"


navAlerts : Locale -> String
navAlerts l =
    pick l "Alert noise" "Varselstøy"


reliabilityTitle : Locale -> String
reliabilityTitle l =
    pick l "Reliability report" "Pålitelighetsrapport"


reliabilityLead : Locale -> String
reliabilityLead l =
    pick l "Incidents, time to acknowledge and time to resolve over a period, by week and by service." "Hendelser, tid til bekreftelse og tid til løsning i en periode, per uke og per tjeneste."


alertsTitle : Locale -> String
alertsTitle l =
    pick l "Alert noise" "Varselstøy"


alertsLead : Locale -> String
alertsLead l =
    pick l "How often rules fire, which of them page, and how long they stay firing. Read it before a rule review." "Hvor ofte reglene utløses, hvilke som varsler og hvor lenge de står utløst. Les den før en regelgjennomgang."


periodLabel : Locale -> String
periodLabel l =
    pick l "Period" "Periode"


preset7 : Locale -> String
preset7 l =
    pick l "7 days" "7 dager"


preset30 : Locale -> String
preset30 l =
    pick l "30 days" "30 dager"


preset90 : Locale -> String
preset90 l =
    pick l "90 days" "90 dager"


preset12Months : Locale -> String
preset12Months l =
    pick l "12 months" "12 måneder"


exportCsv : Locale -> String
exportCsv l =
    pick l "Export CSV" "Eksporter CSV"


emptyTitle : Locale -> String
emptyTitle l =
    pick l "Nothing in this period" "Ingenting i denne perioden"


emptyBody : Locale -> String
emptyBody l =
    pick l "No incident or alert was recorded between these days. Choose a longer period." "Ingen hendelse eller varsel ble registrert mellom disse dagene. Velg en lengre periode."


dashNoValue : String
dashNoValue =
    "–"


severityName : Locale -> String -> String
severityName _ sev =
    String.toUpper (String.replace "sev" "SEV " sev)


tileIncidents : Locale -> String
tileIncidents l =
    pick l "Incidents" "Hendelser"


tileMtta : Locale -> String
tileMtta l =
    pick l "Mean time to acknowledge" "Gjennomsnittlig tid til bekreftelse"


tileMttr : Locale -> String
tileMttr l =
    pick l "Mean time to resolve" "Gjennomsnittlig tid til løsning"


tileImpact : Locale -> String
tileImpact l =
    pick l "Minutes of impact" "Minutter med påvirkning"


chartWeeks : Locale -> String
chartWeeks l =
    pick l "Incidents per week by severity" "Hendelser per uke etter alvorlighet"


chartTimes : Locale -> String
chartTimes l =
    pick l "Time to acknowledge and resolve per week (minutes)" "Tid til bekreftelse og løsning per uke (minutter)"


chartMtta : Locale -> String
chartMtta l =
    pick l "Acknowledge" "Bekreftelse"


chartMttr : Locale -> String
chartMttr l =
    pick l "Resolve" "Løsning"


tableServices : Locale -> String
tableServices l =
    pick l "Incidents by service" "Hendelser per tjeneste"


colService : Locale -> String
colService l =
    pick l "Service" "Tjeneste"


colIncidents : Locale -> String
colIncidents l =
    pick l "Incidents" "Hendelser"


colImpact : Locale -> String
colImpact l =
    pick l "Minutes of impact" "Minutter med påvirkning"


colMttr : Locale -> String
colMttr l =
    pick l "Mean time to resolve" "Gjennomsnittlig løsningstid"


tileFirings : Locale -> String
tileFirings l =
    pick l "Firings" "Utløsninger"


tileRules : Locale -> String
tileRules l =
    pick l "Rules that fired" "Regler som utløstes"


tilePaged : Locale -> String
tilePaged l =
    pick l "Paged" "Varslet"


tileMedian : Locale -> String
tileMedian l =
    pick l "Median time firing" "Median tid utløst"


chartAlerts : Locale -> String
chartAlerts l =
    pick l "Firings per day" "Utløsninger per dag"


firingsPerDay : Locale -> String
firingsPerDay l =
    pick l "Firings" "Utløsninger"


tableAlerts : Locale -> String
tableAlerts l =
    pick l "Rules by firings" "Regler etter utløsninger"


colRule : Locale -> String
colRule l =
    pick l "Rule" "Regel"


colFirings : Locale -> String
colFirings l =
    pick l "Firings" "Utløsninger"


colPaged : Locale -> String
colPaged l =
    pick l "Paged" "Varslet"


colMedian : Locale -> String
colMedian l =
    pick l "Median time firing" "Median tid utløst"


colQuick : Locale -> String
colQuick l =
    pick l "Recovered in under 5 min" "Friskmeldt på under 5 min"
