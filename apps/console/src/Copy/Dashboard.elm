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
    , homeRow
    , homeTitle
    , nextInvoice
    , nextInvoiceNone
    , outcomeName
    , seriesChurn
    , seriesSignups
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
import Copy.Count exposing (counted)
import Copy.Webhooks as Webhooks
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


tileMrr : Locale -> String
tileMrr locale =
    pick locale "Månedlig inntekt (MRR)" "Monthly revenue (MRR)"


tileMrrCaption : Locale -> Int -> String
tileMrrCaption locale paying =
    pick locale (counted locale paying "betalende kunde" "betalende kunder") (counted locale paying "paying tenant" "paying tenants")


tileOverdue : Locale -> String
tileOverdue locale =
    pick locale "Forfalt beløp (NOK)" "Overdue amount (NOK)"


tileOverdueCaption : Locale -> Int -> String
tileOverdueCaption locale count =
    pick locale (counted locale count "forfalt faktura" "forfalte fakturaer") (counted locale count "overdue invoice" "overdue invoices")


tileWebhooks : Locale -> String
tileWebhooks locale =
    pick locale "Webhook-suksess, 24 t" "Webhook success, 24 h"


tileWebhooksCaption : Locale -> Int -> Int -> String
tileWebhooksCaption locale failed total =
    pick locale (Format.int locale failed ++ " feilet av " ++ Format.int locale total) (Format.int locale failed ++ " failed of " ++ Format.int locale total)


tileRequests : Locale -> String
tileRequests locale =
    pick locale "API-kall, siste 24 t" "API requests, last 24 h"


tileRequestsCaption : Locale -> Int -> String
tileRequestsCaption locale errors =
    pick locale (Format.int locale errors ++ " med feil") (Format.int locale errors ++ " with errors")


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


attentionTitle : Locale -> String
attentionTitle locale =
    pick locale "Trenger oppmerksomhet" "Needs attention"


attentionEmpty : Locale -> String
attentionEmpty locale =
    pick locale "Ingenting trenger oppmerksomhet nå." "Nothing needs attention right now."


{-| "in 3 days", and "today" for the last day.
-}
inDays : Locale -> Int -> String
inDays locale n =
    if n <= 0 then
        pick locale "i dag" "today"

    else
        pick locale ("om " ++ counted locale n "dag" "dager") ("in " ++ counted locale n "day" "days")


{-| One row of the staff attention list: what is wrong. The organisation is the row's title; a row
is one line, and the part a narrow screen cuts must not be the news.
-}
attentionRow : Locale -> { a | kind : String, subject : String, n : Int, detail : String } -> String
attentionRow locale item =
    case item.kind of
        "endpointDisabled" ->
            Webhooks.disabledReason locale item.detail ++ ": " ++ item.subject

        "paymentFailed" ->
            pick locale ("Purretrinn " ++ String.fromInt item.n ++ " for faktura " ++ item.subject) ("Dunning step " ++ String.fromInt item.n ++ " for invoice " ++ item.subject)

        "trialEnding" ->
            pick locale ("Prøveperioden slutter " ++ inDays locale item.n) ("The trial ends " ++ inDays locale item.n)

        "quotaReached" ->
            pick locale ("Kvoten er nådd: " ++ Billing.metricName locale item.subject) ("The quota is reached: " ++ Billing.metricName locale item.subject)

        "keyExpiring" ->
            pick locale "API-nøkkelen utløper " "The API key expires " ++ inDays locale item.n ++ ": " ++ item.subject

        _ ->
            pick locale ("MVA-nummer mangler (" ++ item.subject ++ ")") ("VAT id missing (" ++ item.subject ++ ")")



-- ORGANISATION HOME


homeTitle : Locale -> String
homeTitle locale =
    pick locale "Hjem" "Home"


nextInvoice : Locale -> String
nextInvoice locale =
    pick locale "Neste faktura" "Next invoice"


nextInvoiceNone : Locale -> String
nextInvoiceNone locale =
    pick locale "Ingen kommende faktura." "No upcoming invoice."


homeAttention : Locale -> String
homeAttention locale =
    pick locale "Trenger deg" "Needs your attention"


homeAttentionEmpty : Locale -> String
homeAttentionEmpty locale =
    pick locale "Ingenting venter på deg." "Nothing is waiting for you."


{-| What is wrong; the subject is the second line of the row.
-}
homeRow : Locale -> { a | kind : String, n : Int } -> String
homeRow locale item =
    case item.kind of
        "invoiceOverdue" ->
            pick locale "Fakturaen er forfalt" "The invoice is overdue"

        "keyExpiring" ->
            pick locale "API-nøkkelen utløper " "The API key expires " ++ inDays locale item.n

        "endpointDisabled" ->
            pick locale "Endepunktet er slått av" "The endpoint is disabled"

        _ ->
            pick locale ("Invitasjonen har ventet i " ++ counted locale item.n "dag" "dager") ("The invitation has waited " ++ counted locale item.n "day" "days")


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
