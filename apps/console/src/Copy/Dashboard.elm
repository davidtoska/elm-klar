module Copy.Dashboard exposing
    ( attentionEmpty
    , attentionRow
    , attentionTitle
    , chartDeliveries
    , chartMrr
    , chartOverdue
    , chartSignups
    , checklistItem
    , checklistTitle
    , homeAttention
    , homeAttentionEmpty
    , homeIntro
    , homeRow
    , homeTitle
    , invoiceAmount
    , kindName
    , meterTitle
    , nextInvoice
    , nextInvoiceNone
    , noOverdue
    , outcomeName
    , seriesChurn
    , seriesSignups
    , staleTitle
    , tileMrr
    , tileMrrCaption
    , tileOverdue
    , tileOverdueCaption
    , tileRequests
    , tileRequestsCaption
    , tileWebhooks
    , tileWebhooksCaption
    )

{-| The words of the S22 dashboard, the attention list and the organisation home.
-}

import Copy.Billing as Billing
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


tileMrr : Locale -> String
tileMrr locale =
    pick locale "Månedlig inntekt (MRR)" "Monthly revenue (MRR)"


tileMrrCaption : Locale -> Int -> String
tileMrrCaption locale paying =
    pick locale (String.fromInt paying ++ " betalende kunder") (String.fromInt paying ++ " paying tenants")


tileOverdue : Locale -> String
tileOverdue locale =
    pick locale "Forfalt beløp (NOK)" "Overdue amount (NOK)"


tileOverdueCaption : Locale -> Int -> String
tileOverdueCaption locale count =
    pick locale (String.fromInt count ++ " forfalte fakturaer") (String.fromInt count ++ " overdue invoices")


tileWebhooks : Locale -> String
tileWebhooks locale =
    pick locale "Webhook-suksess, 24 t" "Webhook success, 24 h"


tileWebhooksCaption : Locale -> Int -> Int -> String
tileWebhooksCaption locale failed total =
    pick locale (String.fromInt failed ++ " feilet av " ++ String.fromInt total) (String.fromInt failed ++ " failed of " ++ String.fromInt total)


tileRequests : Locale -> String
tileRequests locale =
    pick locale "API-kall, siste 24 t" "API requests, last 24 h"


tileRequestsCaption : Locale -> Int -> String
tileRequestsCaption locale errors =
    pick locale (String.fromInt errors ++ " med feil") (String.fromInt errors ++ " with errors")


chartMrr : Locale -> String
chartMrr locale =
    pick locale "MRR per plan, 12 måneder (NOK)" "MRR by plan, 12 months (NOK)"


chartSignups : Locale -> String
chartSignups locale =
    pick locale "Nye og avsluttede kunder per måned" "Signups and churn per month"


chartDeliveries : Locale -> String
chartDeliveries locale =
    pick locale "Leveranser etter utfall, 14 dager" "Deliveries by outcome, 14 days"


chartOverdue : Locale -> String
chartOverdue locale =
    pick locale "Forfalt etter purretrinn" "Overdue by dunning step"


seriesSignups : Locale -> String
seriesSignups locale =
    pick locale "Nye" "New"


seriesChurn : Locale -> String
seriesChurn locale =
    pick locale "Avsluttet" "Closed"


outcomeName : Locale -> String -> String
outcomeName locale outcome =
    case outcome of
        "delivered" ->
            pick locale "Levert" "Delivered"

        "failed" ->
            pick locale "Feilet" "Failed"

        _ ->
            pick locale "Venter" "Waiting"


noOverdue : Locale -> String
noOverdue locale =
    pick locale "Ingen forfalte fakturaer." "No overdue invoices."


staleTitle : Locale -> String
staleTitle locale =
    pick locale "Noen tall er gamle" "Some figures are old"


attentionTitle : Locale -> String
attentionTitle locale =
    pick locale "Trenger oppmerksomhet" "Needs attention"


attentionEmpty : Locale -> String
attentionEmpty locale =
    pick locale "Ingenting trenger oppmerksomhet nå." "Nothing needs attention right now."


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "endpointDisabled" ->
            pick locale "Endepunkt av" "Endpoint disabled"

        "paymentFailed" ->
            pick locale "Betaling feilet" "Payment failed"

        "trialEnding" ->
            pick locale "Prøveperiode slutter" "Trial ending"

        "quotaReached" ->
            pick locale "Kvote nådd" "Quota reached"

        "keyExpiring" ->
            pick locale "Nøkkel utløper" "Key expiring"

        _ ->
            pick locale "MVA-nummer mangler" "VAT id missing"


{-| The sentence of one row of the staff attention list.
-}
attentionRow : Locale -> { a | kind : String, tenantName : String, subject : String, n : Int, detail : String } -> String
attentionRow locale item =
    let
        who =
            item.tenantName ++ ": "
    in
    case item.kind of
        "endpointDisabled" ->
            who ++ pick locale ("endepunktet " ++ item.subject ++ " er slått av (" ++ item.detail ++ ")") ("endpoint " ++ item.subject ++ " is disabled (" ++ item.detail ++ ")")

        "paymentFailed" ->
            who ++ pick locale ("faktura " ++ item.subject ++ " er på purretrinn " ++ String.fromInt item.n) ("invoice " ++ item.subject ++ " is at dunning step " ++ String.fromInt item.n)

        "trialEnding" ->
            who ++ pick locale ("prøveperioden slutter om " ++ String.fromInt item.n ++ " dager") ("the trial ends in " ++ String.fromInt item.n ++ " days")

        "quotaReached" ->
            who ++ pick locale ("kvoten for " ++ Billing.metricName locale item.subject ++ " er nådd") ("the quota for " ++ Billing.metricName locale item.subject ++ " is reached")

        "keyExpiring" ->
            who ++ pick locale ("nøkkelen " ++ item.subject ++ " utløper om " ++ String.fromInt item.n ++ " dager") ("key " ++ item.subject ++ " expires in " ++ String.fromInt item.n ++ " days")

        _ ->
            who ++ pick locale ("MVA-nummer mangler (" ++ item.subject ++ ")") ("VAT id missing (" ++ item.subject ++ ")")



-- ORGANISATION HOME


homeTitle : Locale -> String
homeTitle locale =
    pick locale "Hjem" "Home"


homeIntro : Locale -> String -> String
homeIntro locale name =
    pick locale ("Slik ligger " ++ name ++ " an.") ("How " ++ name ++ " is doing.")


meterTitle : Locale -> String
meterTitle locale =
    pick locale "Bruk denne måneden" "Usage this month"


nextInvoice : Locale -> String
nextInvoice locale =
    pick locale "Neste faktura" "Next invoice"


nextInvoiceNone : Locale -> String
nextInvoiceNone locale =
    pick locale "Ingen kommende faktura." "No upcoming invoice."


invoiceAmount : Locale -> String -> String -> String
invoiceAmount locale amount day =
    pick locale (amount ++ " den " ++ day) (amount ++ " on " ++ day)


homeAttention : Locale -> String
homeAttention locale =
    pick locale "Trenger deg" "Needs your attention"


homeAttentionEmpty : Locale -> String
homeAttentionEmpty locale =
    pick locale "Ingenting venter på deg." "Nothing is waiting for you."


homeRow : Locale -> { a | kind : String, subject : String, n : Int } -> String
homeRow locale item =
    case item.kind of
        "invoiceOverdue" ->
            pick locale ("Faktura " ++ item.subject ++ " er forfalt") ("Invoice " ++ item.subject ++ " is overdue")

        "keyExpiring" ->
            pick locale ("Nøkkelen " ++ item.subject ++ " utløper om " ++ String.fromInt item.n ++ " dager") ("Key " ++ item.subject ++ " expires in " ++ String.fromInt item.n ++ " days")

        "endpointDisabled" ->
            pick locale ("Endepunktet " ++ item.subject ++ " er slått av") ("Endpoint " ++ item.subject ++ " is disabled")

        _ ->
            pick locale ("Invitasjonen til " ++ item.subject ++ " har ventet i " ++ String.fromInt item.n ++ " dager") ("The invitation to " ++ item.subject ++ " has waited " ++ String.fromInt item.n ++ " days")


checklistTitle : Locale -> String
checklistTitle locale =
    pick locale "Kom i gang" "Get started"


checklistItem : Locale -> String -> String
checklistItem locale key =
    case key of
        "inviteColleague" ->
            pick locale "Inviter en kollega" "Invite a colleague"

        "createKey" ->
            pick locale "Lag en API-nøkkel" "Create an API key"

        _ ->
            pick locale "Legg til et webhook-endepunkt" "Add a webhook endpoint"
