module Copy.Deliveries exposing
    ( attemptKind
    , attemptLine
    , bulkDone
    , chartTitle
    , close
    , codeClass
    , colAttempts
    , colCode
    , colDuration
    , colEndpoint
    , colNext
    , colStatus
    , colTenant
    , colTime
    , colType
    , deliveryTitle
    , emptyText
    , emptyTitle
    , endpointTitle
    , eventLabel
    , exportCsv
    , filterBarLabel
    , filterCode
    , filterCreated
    , filterStatus
    , filterType
    , logIntro
    , logTitle
    , noAttempts
    , noNext
    , noResponse
    , openDelivery
    , rawView
    , requestBodyLabel
    , requestHeadersLabel
    , resend
    , resendConfirm
    , resendDone
    , resendMessage
    , resendSelected
    , resendTitle
    , scopeNote
    , searchPlaceholder
    , sharedViewName
    , showAll
    , signatureNote
    , statusName
    , structuredView
    , tabRequest
    , tabResponse
    , tableLabel
    , viewsLabel
    )

{-| The texts of the delivery log, the delivery inspector and the Endpoint page, in both languages.
The texts of the Endpoint page that are only its own are in `Copy.Endpoint`.
-}

import Copy.Count exposing (counted)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


logTitle : Locale -> String
logTitle locale =
    Locale.pick locale { nb = "Leveringslogg", en = "Delivery log" }


deliveryTitle : Locale -> String
deliveryTitle locale =
    Locale.pick locale { nb = "Levering", en = "Delivery" }


endpointTitle : Locale -> String
endpointTitle locale =
    Locale.pick locale { nb = "Endepunkt", en = "Endpoint" }


logIntro : Locale -> String
logIntro locale =
    Locale.pick locale
        { nb = "Hver levering til en kundes endepunkt. Mottakeren er simulert: ingenting forlater maskinen."
        , en = "Every delivery to a customer's endpoint. The receiver is simulated: nothing leaves the machine."
        }


tableLabel : Locale -> String
tableLabel locale =
    logTitle locale


filterBarLabel : Locale -> String
filterBarLabel locale =
    Locale.pick locale { nb = "Filtrer leveringer", en = "Filter deliveries" }


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    Locale.pick locale { nb = "Søk i id, hendelse, type eller adresse", en = "Search id, event, type or address" }


viewsLabel : Locale -> String
viewsLabel locale =
    Locale.pick locale { nb = "Lagrede visninger", en = "Saved views" }


sharedViewName : Locale -> String -> String -> String
sharedViewName locale key name =
    case key of
        "failed" ->
            Locale.pick locale { nb = "Mislyktes", en = "Failed" }

        "retrying" ->
            Locale.pick locale { nb = "Prøver på nytt", en = "Retrying" }

        _ ->
            name


colTime : Locale -> String
colTime locale =
    Locale.pick locale { nb = "Tid", en = "Time" }


colType : Locale -> String
colType locale =
    Locale.pick locale { nb = "Hendelsestype", en = "Event type" }


colTenant : Locale -> String
colTenant locale =
    Locale.pick locale { nb = "Organisasjon", en = "Organisation" }


colEndpoint : Locale -> String
colEndpoint locale =
    colEndpointText locale


colEndpointText : Locale -> String
colEndpointText locale =
    Locale.pick locale { nb = "Endepunkt", en = "Endpoint" }


colStatus : Locale -> String
colStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


colCode : Locale -> String
colCode locale =
    Locale.pick locale { nb = "HTTP", en = "HTTP" }


colAttempts : Locale -> String
colAttempts locale =
    Locale.pick locale { nb = "Forsøk", en = "Attempts" }


colDuration : Locale -> String
colDuration locale =
    Locale.pick locale { nb = "Varighet (ms)", en = "Duration (ms)" }


colNext : Locale -> String
colNext locale =
    Locale.pick locale { nb = "Neste forsøk", en = "Next attempt" }


noNext : Locale -> String
noNext locale =
    Locale.pick locale { nb = "Ingen", en = "None" }


filterStatus : Locale -> String
filterStatus locale =
    colStatus locale


filterType : Locale -> String
filterType locale =
    colType locale


filterCode : Locale -> String
filterCode locale =
    Locale.pick locale { nb = "HTTP-klasse", en = "HTTP class" }


filterCreated : Locale -> String
filterCreated locale =
    Locale.pick locale { nb = "Opprettet", en = "Created" }


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "pending" ->
            Locale.pick locale { nb = "Venter", en = "Pending" }

        "retrying" ->
            Locale.pick locale { nb = "Prøver på nytt", en = "Retrying" }

        "delivered" ->
            Locale.pick locale { nb = "Levert", en = "Delivered" }

        "failed" ->
            Locale.pick locale { nb = "Mislyktes", en = "Failed" }

        other ->
            other


codeClass : Locale -> String -> String
codeClass locale value =
    case value of
        "2xx" ->
            Locale.pick locale { nb = "2xx (vellykket)", en = "2xx (success)" }

        "4xx" ->
            Locale.pick locale { nb = "4xx (klientfeil)", en = "4xx (client error)" }

        "5xx" ->
            Locale.pick locale { nb = "5xx (serverfeil)", en = "5xx (server error)" }

        _ ->
            Locale.pick locale { nb = "Ingen svar", en = "No answer" }


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Eksporter CSV", en = "Export CSV" }


emptyTitle : Locale -> String
emptyTitle locale =
    Locale.pick locale { nb = "Ingen leveringer", en = "No deliveries" }


emptyText : Locale -> String
emptyText locale =
    Locale.pick locale
        { nb = "Ingen leveringer passer til filtrene. Fjern et filter for å se flere."
        , en = "No deliveries match the filters. Remove a filter to see more."
        }


scopeNote : Locale -> List String -> String
scopeNote locale parts =
    Locale.pick locale { nb = "Viser bare " ++ String.join ", " parts ++ ".", en = "Showing only " ++ String.join ", " parts ++ "." }


showAll : Locale -> String
showAll locale =
    Locale.pick locale { nb = "Vis alle", en = "Show all" }


openDelivery : Locale -> String
openDelivery locale =
    Locale.pick locale { nb = "Åpne leveringen", en = "Open the delivery" }


attemptKind : Locale -> String -> String
attemptKind locale kind =
    if kind == "manual" then
        Locale.pick locale { nb = "manuelt", en = "manual" }

    else
        Locale.pick locale { nb = "automatisk", en = "automatic" }


attemptLine : Locale -> { n : Int, kind : String, code : Int, ms : Int, error : String } -> String
attemptLine locale a =
    Locale.pick locale { nb = "Forsøk ", en = "Attempt " }
        ++ String.fromInt a.n
        ++ " ("
        ++ attemptKind locale a.kind
        ++ "): "
        ++ (if a.code == 0 then
                a.error

            else
                String.fromInt a.code
           )
        ++ ", "
        ++ Format.int locale a.ms
        ++ " ms"


resend : Locale -> String
resend locale =
    Locale.pick locale { nb = "Send på nytt", en = "Resend" }


resendDone : Locale -> Int -> String
resendDone locale code =
    if code >= 200 && code < 300 then
        Locale.pick locale { nb = "Sendt på nytt: mottakeren svarte " ++ String.fromInt code ++ ".", en = "Resent: the receiver answered " ++ String.fromInt code ++ "." }

    else
        Locale.pick locale { nb = "Sendt på nytt, men leveringen mislyktes igjen.", en = "Resent, but the delivery failed again." }


resendSelected : Locale -> String
resendSelected locale =
    Locale.pick locale { nb = "Send valgte på nytt", en = "Resend selected" }


resendTitle : Locale -> Int -> String
resendTitle locale n =
    Locale.pick locale
        { nb = "Sende " ++ counted locale n "levering" "leveringer" ++ " på nytt?"
        , en = "Resend " ++ counted locale n "delivery" "deliveries" ++ "?"
        }


resendMessage : Locale -> Int -> String
resendMessage locale cap =
    Locale.pick locale
        { nb = "Hver levering får ett nytt forsøk nå. Leveringer til et avslått endepunkt eller en ikke-aktiv organisasjon hoppes over. Høyst " ++ Format.int locale cap ++ " om gangen."
        , en = "Each delivery gets one more attempt now. Deliveries to a disabled endpoint or an inactive organisation are skipped. At most " ++ Format.int locale cap ++ " at a time."
        }


resendConfirm : Locale -> String
resendConfirm locale =
    Locale.pick locale { nb = "Send på nytt", en = "Resend" }


close : Locale -> String
close locale =
    Locale.pick locale { nb = "Lukk", en = "Close" }


bulkDone : Locale -> { total : Int, delivered : Int, retrying : Int, failed : Int, skipped : Int } -> String
bulkDone locale r =
    Locale.pick locale
        { nb =
            "Sendte " ++ Format.int locale r.total ++ " på nytt: " ++ Format.int locale r.delivered ++ " levert, " ++ Format.int locale r.retrying ++ " prøver igjen, " ++ Format.int locale r.failed ++ " mislyktes, " ++ Format.int locale r.skipped ++ " hoppet over."
        , en =
            "Resent " ++ Format.int locale r.total ++ ": " ++ Format.int locale r.delivered ++ " delivered, " ++ Format.int locale r.retrying ++ " retrying, " ++ Format.int locale r.failed ++ " failed, " ++ Format.int locale r.skipped ++ " skipped."
        }


chartTitle : Locale -> String
chartTitle locale =
    Locale.pick locale { nb = "Leveringer per utfall, 14 dager", en = "Deliveries by outcome, 14 days" }


eventLabel : Locale -> String
eventLabel locale =
    Locale.pick locale { nb = "Hendelse", en = "Event" }


requestHeadersLabel : Locale -> String
requestHeadersLabel locale =
    Locale.pick locale { nb = "Hoder som ble sendt", en = "Headers sent" }


requestBodyLabel : Locale -> String
requestBodyLabel locale =
    Locale.pick locale { nb = "Innhold", en = "Body" }


signatureNote : Locale -> String
signatureNote locale =
    Locale.pick locale
        { nb = "Console-Signature er HMAC-SHA256 av tid + \".\" + innhold, med signeringshemmeligheten."
        , en = "Console-Signature is HMAC-SHA256 of the time + \".\" + the body, with the signing secret."
        }


tabRequest : Locale -> String
tabRequest locale =
    Locale.pick locale { nb = "Forespørsel", en = "Request" }


tabResponse : Locale -> String
tabResponse locale =
    Locale.pick locale { nb = "Svar", en = "Response" }


noAttempts : Locale -> String
noAttempts locale =
    Locale.pick locale { nb = "Ingen forsøk er gjort ennå.", en = "No attempt has been made yet." }


noResponse : Locale -> String
noResponse locale =
    Locale.pick locale { nb = "Mottakeren sendte ikke noe innhold i svaret.", en = "The receiver sent no body in its answer." }


rawView : Locale -> String
rawView locale =
    Locale.pick locale { nb = "Rå visning", en = "Raw" }


structuredView : Locale -> String
structuredView locale =
    Locale.pick locale { nb = "Strukturert visning", en = "Structured" }
