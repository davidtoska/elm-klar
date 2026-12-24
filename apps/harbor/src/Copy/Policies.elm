module Copy.Policies exposing
    ( acknowledged
    , allDocuments
    , amount
    , amountHint
    , anyOne
    , anyState
    , appliesTo
    , cancel
    , changed
    , chooseRole
    , content
    , customerOnHold
    , decrease
    , discount
    , edit
    , editNamed
    , editPolicy
    , everyone
    , failed
    , freight
    , freightHint
    , integrations
    , integrationsIntro
    , intro
    , introRead
    , late
    , limits
    , limitsChanged
    , limitsHint
    , limitsSaved
    , lines
    , margin
    , message
    , name
    , nameError
    , nameHint
    , newPolicy
    , noMessages
    , noMessagesHint
    , none
    , notChanged
    , numberError
    , off
    , on
    , onNamed
    , openRecord
    , outbox
    , percent
    , percentHint
    , policies
    , queued
    , quorum
    , role
    , roleError
    , rule
    , ruleError
    , ruleHint
    , save
    , saveLimits
    , saved
    , search
    , segment
    , state
    , supplier
    , targetName
    , total
    , underFloor
    , updated
    )

{-| The texts of the approval policies, and of the outbox with the matching limits (H32).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


policies : Locale -> String
policies locale =
    pick locale "Approval policies" "Godkjenningsregler"


intro : Locale -> String
intro locale =
    pick locale "A policy adds a step to every document its rule matches. The steps are decided in this order." "En regel legger til et steg på hvert dokument den treffer. Stegene avgjøres i denne rekkefølgen."


introRead : Locale -> String
introRead locale =
    pick locale "Which documents need whose approval. The administrator changes the policies." "Hvilke dokumenter som trenger hvem sin godkjenning. Administratoren endrer reglene."


newPolicy : Locale -> String
newPolicy locale =
    pick locale "New policy" "Ny regel"


editPolicy : Locale -> String
editPolicy locale =
    pick locale "Edit policy" "Rediger regel"


edit : Locale -> String
edit locale =
    pick locale "Edit" "Rediger"


none : Locale -> String
none locale =
    pick locale "No policy applies to these documents yet." "Ingen regel gjelder disse dokumentene ennå."


name : Locale -> String
name locale =
    pick locale "Name" "Navn"


nameHint : Locale -> String
nameHint locale =
    pick locale "Shown as the name of the step." "Vises som navnet på steget."


appliesTo : Locale -> String
appliesTo locale =
    pick locale "Applies to" "Gjelder for"


role : Locale -> String
role locale =
    pick locale "Decided by" "Avgjøres av"


chooseRole : Locale -> String
chooseRole locale =
    pick locale "Choose a role" "Velg en rolle"


quorum : Locale -> String
quorum locale =
    pick locale "How many must approve" "Hvor mange må godkjenne"


anyOne : Locale -> String
anyOne locale =
    pick locale "One of them" "Én av dem"


everyone : Locale -> String
everyone locale =
    pick locale "All of them" "Alle"


rule : Locale -> String
rule locale =
    pick locale "When" "Når"


ruleHint : Locale -> String
ruleHint locale =
    pick locale "Without conditions the policy applies to every document. The number is of the last twelve months." "Uten betingelser gjelder regelen alle dokumenter. Tallet er for de siste tolv månedene."


allDocuments : Locale -> String
allDocuments locale =
    pick locale "Every document" "Alle dokumenter"


save : Locale -> String
save locale =
    pick locale "Save policy" "Lagre regel"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


on : Locale -> String
on locale =
    pick locale "On" "På"


off : Locale -> String
off locale =
    pick locale "Off" "Av"


nameError : Locale -> String
nameError locale =
    pick locale "Give the policy a name." "Gi regelen et navn."


roleError : Locale -> String
roleError locale =
    pick locale "Choose a role." "Velg en rolle."


ruleError : Locale -> String
ruleError locale =
    pick locale "Complete the marked conditions." "Fullfør de markerte betingelsene."


notChanged : Locale -> String
notChanged locale =
    pick locale "The policy was not changed" "Regelen ble ikke endret"


changed : Locale -> String
changed locale =
    pick locale "Someone else changed the policies. They are loaded again; try once more." "Noen andre endret reglene. De er hentet på nytt; prøv en gang til."


saved : Locale -> String
saved locale =
    pick locale "The policy is saved." "Regelen er lagret."


total : Locale -> String
total locale =
    pick locale "Net total in NOK" "Nettosum i NOK"


discount : Locale -> String
discount locale =
    pick locale "Highest line discount in %" "Høyeste linjerabatt i %"


margin : Locale -> String
margin locale =
    pick locale "Margin in %" "Margin i %"


underFloor : Locale -> String
underFloor locale =
    pick locale "A price is under the floor" "En pris er under gulvet"


segment : Locale -> String
segment locale =
    pick locale "Customer segment" "Kundesegment"


customerOnHold : Locale -> String
customerOnHold locale =
    pick locale "Customer is on hold" "Kunden er sperret"


lines : Locale -> String
lines locale =
    pick locale "Number of lines" "Antall linjer"


supplier : Locale -> String
supplier locale =
    pick locale "Supplier" "Leverandør"


late : Locale -> String
late locale =
    pick locale "Delivered after the order needs it" "Leveres etter at ordren trenger det"


decrease : Locale -> String
decrease locale =
    pick locale "Largest decrease in %" "Største nedgang i %"


integrations : Locale -> String
integrations locale =
    pick locale "Outbox and matching limits" "Utboks og grenser for avstemming"


integrationsIntro : Locale -> String
integrationsIntro locale =
    pick locale "Messages to suppliers wait here. Nothing leaves this machine: a delivery is a stored acknowledgement." "Meldinger til leverandører venter her. Ingenting forlater denne maskinen: en levering er en lagret kvittering."


outbox : Locale -> String
outbox locale =
    pick locale "Outbox" "Utboks"


message : Locale -> String
message locale =
    pick locale "Message" "Melding"


state : Locale -> String
state locale =
    pick locale "State" "Status"


updated : Locale -> String
updated locale =
    pick locale "Updated" "Oppdatert"


anyState : Locale -> String
anyState locale =
    pick locale "All" "Alle"


queued : Locale -> String
queued locale =
    pick locale "Queued" "I kø"


acknowledged : Locale -> String
acknowledged locale =
    pick locale "Acknowledged" "Kvittert"


failed : Locale -> String
failed locale =
    pick locale "Failed" "Feilet"


search : Locale -> String
search locale =
    pick locale "Search messages" "Søk i meldinger"


noMessages : Locale -> String
noMessages locale =
    pick locale "No messages here" "Ingen meldinger her"


noMessagesHint : Locale -> String
noMessagesHint locale =
    pick locale "A placed purchase puts a message here." "Et bestilt innkjøp legger en melding her."


content : Locale -> String
content locale =
    pick locale "Content" "Innhold"


openRecord : Locale -> String
openRecord locale =
    pick locale "Open the message" "Åpne meldingen"


limits : Locale -> String
limits locale =
    pick locale "Limits of the invoice matching" "Grenser for fakturaavstemming"


limitsHint : Locale -> String
limitsHint locale =
    pick locale "An invoice inside these limits is matched without a person." "En faktura innenfor disse grensene avstemmes uten en person."


percent : Locale -> String
percent locale =
    pick locale "Price difference" "Prisavvik"


percentHint : Locale -> String
percentHint locale =
    pick locale "From 0 to 10 %." "Fra 0 til 10 %."


amount : Locale -> String
amount locale =
    pick locale "Difference per invoice" "Avvik per faktura"


amountHint : Locale -> String
amountHint locale =
    pick locale "At most NOK 10,000." "Høyst 10 000 kr."


freight : Locale -> String
freight locale =
    pick locale "Freight that was not ordered" "Frakt som ikke er bestilt"


freightHint : Locale -> String
freightHint locale =
    pick locale "At most NOK 50,000." "Høyst 50 000 kr."


saveLimits : Locale -> String
saveLimits locale =
    pick locale "Save limits" "Lagre grenser"


limitsSaved : Locale -> String
limitsSaved locale =
    pick locale "The limits are saved." "Grensene er lagret."


limitsChanged : Locale -> String
limitsChanged locale =
    pick locale "Someone else changed the limits. They are loaded again." "Noen andre endret grensene. De er hentet på nytt."


numberError : Locale -> String
numberError locale =
    pick locale "Enter a number inside the limits." "Skriv et tall innenfor grensene."


editNamed : Locale -> String -> String
editNamed locale title =
    pick locale ("Edit " ++ title) ("Rediger " ++ title)


onNamed : Locale -> String -> String
onNamed locale title =
    pick locale (title ++ ": on") (title ++ ": på")


targetName : Locale -> String -> String
targetName locale target =
    case target of
        "quotation" ->
            pick locale "Quotations" "Tilbud"

        "purchase" ->
            pick locale "Purchases" "Innkjøp"

        "credit" ->
            pick locale "Credit notes" "Kreditnotaer"

        _ ->
            pick locale "Price changes" "Prisendringer"
