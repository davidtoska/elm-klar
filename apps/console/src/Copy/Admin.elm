module Copy.Admin exposing
    ( addStaff
    , cancel
    , colEmail
    , colKind
    , colLastSeen
    , colMfa
    , colName
    , colRole
    , colStatus
    , colSubject
    , colTenant
    , colTime
    , colTo
    , conflictTitle
    , deactivate
    , deactivated
    , dunningDay
    , dunningLegend
    , emptyOutboxText
    , emptyOutboxTitle
    , filterKind
    , groupLabel
    , kindName
    , lockedRole
    , matrixIntro
    , matrixLabel
    , matrixTitle
    , mfaName
    , noNotes
    , noteAdd
    , noteDraftLabel
    , noteHint
    , noteLabel
    , notePost
    , notesIntro
    , notesTitle
    , outboxDrawerLabel
    , outboxIntro
    , outboxTableLabel
    , outboxTitle
    , passwordHint
    , passwordLabel
    , paymentTerms
    , previewSample
    , previewTitle
    , reactivate
    , reactivated
    , roleLabel
    , roleName
    , sampleAmount
    , sampleDueDate
    , sampleLink
    , sampleTenant
    , save
    , saved
    , searchPlaceholder
    , sellerAddress
    , sellerName
    , sellerOrgNumber
    , sellerTitle
    , settingsIntro
    , settingsTitle
    , simulated
    , staffAdded
    , staffEdit
    , staffIntro
    , staffSaved
    , staffTitle
    , statusName
    , subjectLabel
    , tableLabel
    , templateBody
    , templateName
    , templateVariables
    , templatesIntro
    , templatesTitle
    )

{-| The texts of the outbox, staff administration, platform settings and internal notes (E3).
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t locale en nb =
    Locale.pick locale { nb = nb, en = en }



-- OUTBOX


outboxTitle : Locale -> String
outboxTitle locale =
    t locale "Outbox" "Utboks"


outboxIntro : Locale -> String
outboxIntro locale =
    t locale "Every message the product would send. Open a row to read it." "Alle meldinger produktet ville sendt. Åpne en rad for å lese den."


simulated : Locale -> String
simulated locale =
    t locale "Simulated: nothing is sent. These are the messages that would go out." "Simulert: ingenting sendes. Dette er meldingene som ville gått ut."


outboxTableLabel : Locale -> String
outboxTableLabel locale =
    t locale "Messages" "Meldinger"


outboxDrawerLabel : Locale -> String
outboxDrawerLabel locale =
    t locale "Message" "Melding"


emptyOutboxTitle : Locale -> String
emptyOutboxTitle locale =
    t locale "No messages" "Ingen meldinger"


emptyOutboxText : Locale -> String
emptyOutboxText locale =
    t locale "Invite a member and the message appears here." "Inviter et medlem, så dukker meldingen opp her."


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    t locale "Search recipient or subject" "Søk i mottaker eller emne"


filterKind : Locale -> String
filterKind locale =
    t locale "Kind" "Type"


colTime : Locale -> String
colTime locale =
    t locale "Time" "Tid"


colTo : Locale -> String
colTo locale =
    t locale "To" "Til"


colKind : Locale -> String
colKind locale =
    t locale "Kind" "Type"


colSubject : Locale -> String
colSubject locale =
    t locale "Subject" "Emne"


colTenant : Locale -> String
colTenant locale =
    t locale "Organisation" "Organisasjon"


subjectLabel : Locale -> String
subjectLabel locale =
    t locale "Subject" "Emne"


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "invitation" ->
            t locale "Invitation" "Invitasjon"

        "invoice" ->
            t locale "Invoice" "Faktura"

        "dunning1" ->
            t locale "Payment failed" "Betaling feilet"

        "dunning2" ->
            t locale "Second reminder" "Andre påminnelse"

        "dunning3" ->
            t locale "Final notice" "Siste varsel"

        "impersonationStarted" ->
            t locale "Support session" "Støtteøkt"

        "quotaReached" ->
            t locale "Quota reached" "Kvote nådd"

        "trialMovedToFree" ->
            t locale "Trial ended" "Prøveperiode utløpt"

        "paymentFailed" ->
            t locale "Payment failed" "Betaling feilet"

        "staffInvited" ->
            t locale "Staff account" "Personalkonto"

        _ ->
            kind



-- STAFF


staffTitle : Locale -> String
staffTitle locale =
    t locale "Staff" "Personale"


staffIntro : Locale -> String
staffIntro locale =
    t locale "The people of Fjordbase who sign in to the platform, and what each role may do." "De ansatte i Fjordbase som logger inn på plattformen, og hva hver rolle kan gjøre."


tableLabel : Locale -> String
tableLabel locale =
    t locale "Staff" "Personale"


colName : Locale -> String
colName locale =
    t locale "Name" "Navn"


colEmail : Locale -> String
colEmail locale =
    t locale "Email" "E-post"


colRole : Locale -> String
colRole locale =
    t locale "Role" "Rolle"


colStatus : Locale -> String
colStatus locale =
    t locale "Status" "Status"


colMfa : Locale -> String
colMfa locale =
    t locale "Second factor" "Andre faktor"


colLastSeen : Locale -> String
colLastSeen locale =
    t locale "Last seen" "Sist sett"


roleLabel : Locale -> String
roleLabel locale =
    t locale "Role" "Rolle"


roleName : Locale -> String -> String
roleName locale role =
    case role of
        "admin" ->
            t locale "Administrator" "Administrator"

        "support" ->
            t locale "Support" "Support"

        "billing" ->
            t locale "Billing" "Fakturering"

        "engineer" ->
            t locale "Engineer" "Utvikler"

        "viewer" ->
            t locale "Viewer" "Leser"

        _ ->
            role


statusName : Locale -> Bool -> String
statusName locale active =
    if active then
        t locale "Active" "Aktiv"

    else
        t locale "Deactivated" "Deaktivert"


mfaName : Locale -> String -> String
mfaName locale mfa =
    if mfa == "totp" then
        t locale "On" "På"

    else
        t locale "Off" "Av"


addStaff : Locale -> String
addStaff locale =
    t locale "Add staff" "Legg til personale"


staffEdit : Locale -> String
staffEdit locale =
    t locale "Edit" "Rediger"


deactivate : Locale -> String
deactivate locale =
    t locale "Deactivate" "Deaktiver"


reactivate : Locale -> String
reactivate locale =
    t locale "Reactivate" "Reaktiver"


deactivated : Locale -> String -> String
deactivated locale name =
    t locale (name ++ " is deactivated.") (name ++ " er deaktivert.")


reactivated : Locale -> String -> String
reactivated locale name =
    t locale (name ++ " is active again.") (name ++ " er aktiv igjen.")


staffAdded : Locale -> String
staffAdded locale =
    t locale "Staff member added. The welcome message is in the outbox." "Personale lagt til. Velkomstmeldingen ligger i utboksen."


staffSaved : Locale -> String
staffSaved locale =
    t locale "Staff member saved." "Personalet er lagret."


passwordLabel : Locale -> String
passwordLabel locale =
    t locale "First password" "Første passord"


passwordHint : Locale -> String
passwordHint locale =
    t locale "At least 10 characters. Tell the person yourself: it is not sent." "Minst 10 tegn. Si det til personen selv: det sendes ikke."


matrixTitle : Locale -> String
matrixTitle locale =
    t locale "What each role may do" "Hva hver rolle kan gjøre"


matrixIntro : Locale -> String
matrixIntro locale =
    t locale "The five staff roles are fixed in the server. They cannot be changed here." "De fem personalrollene er faste i serveren. De kan ikke endres her."


matrixLabel : Locale -> String
matrixLabel locale =
    t locale "Staff roles and platform permissions" "Personalroller og plattformrettigheter"


lockedRole : Locale -> String
lockedRole locale =
    t locale "Fixed staff role" "Fast personalrolle"


groupLabel : Locale -> String -> String
groupLabel locale key =
    case key of
        "tenant" ->
            t locale "Organisations" "Organisasjoner"

        "staff" ->
            t locale "Staff" "Personale"

        "plan" ->
            t locale "Plans" "Planer"

        "flag" ->
            t locale "Flags" "Flagg"

        "invoice" ->
            t locale "Invoices" "Fakturaer"

        "subscription" ->
            t locale "Subscriptions" "Abonnement"

        "billing" ->
            t locale "Billing" "Fakturering"

        "report" ->
            t locale "Reports" "Rapporter"

        "audit" ->
            t locale "Audit" "Revisjon"

        "impersonate" ->
            t locale "Support sessions" "Støtteøkter"

        "delivery" ->
            t locale "Deliveries" "Leveranser"

        "platform" ->
            t locale "Platform" "Plattform"

        _ ->
            key


cancel : Locale -> String
cancel locale =
    t locale "Cancel" "Avbryt"


save : Locale -> String
save locale =
    t locale "Save" "Lagre"



-- PLATFORM SETTINGS


settingsTitle : Locale -> String
settingsTitle locale =
    t locale "Platform settings" "Plattforminnstillinger"


settingsIntro : Locale -> String
settingsIntro locale =
    t locale "The seller on every invoice, the dunning schedule and the messages the product sends." "Selgeren på hver faktura, purreplanen og meldingene produktet sender."


sellerTitle : Locale -> String
sellerTitle locale =
    t locale "Seller and payment terms" "Selger og betalingsvilkår"


sellerName : Locale -> String
sellerName locale =
    t locale "Seller name" "Selgers navn"


sellerAddress : Locale -> String
sellerAddress locale =
    t locale "Seller address" "Selgers adresse"


sellerOrgNumber : Locale -> String
sellerOrgNumber locale =
    t locale "Organisation number (MVA)" "Organisasjonsnummer (MVA)"


paymentTerms : Locale -> String
paymentTerms locale =
    t locale "Payment terms (days)" "Betalingsfrist (dager)"


dunningLegend : Locale -> String
dunningLegend locale =
    t locale "Dunning: days after the due date" "Purring: dager etter forfall"


dunningDay : Locale -> Int -> String
dunningDay locale n =
    t locale ("Retry " ++ String.fromInt n) ("Forsøk " ++ String.fromInt n)


templatesTitle : Locale -> String
templatesTitle locale =
    t locale "Message templates" "Meldingsmaler"


templatesIntro : Locale -> String
templatesIntro locale =
    t locale "Markdown. Variables are filled in when the message is written." "Markdown. Variabler fylles ut når meldingen skrives."


templateVariables : Locale -> String
templateVariables locale =
    t locale "Variables: {{tenant}}, {{amount}}, {{dueDate}}, {{link}}" "Variabler: {{tenant}}, {{amount}}, {{dueDate}}, {{link}}"


templateName : Locale -> String -> String
templateName locale kind =
    case kind of
        "invitation" ->
            t locale "Invitation" "Invitasjon"

        "invoice" ->
            t locale "New invoice" "Ny faktura"

        "dunning1" ->
            t locale "Dunning, step 1" "Purring, trinn 1"

        "dunning2" ->
            t locale "Dunning, step 2" "Purring, trinn 2"

        _ ->
            t locale "Dunning, step 3" "Purring, trinn 3"


templateBody : Locale -> String -> String
templateBody locale kind =
    templateName locale kind ++ ": " ++ t locale "text" "tekst"


previewTitle : Locale -> String
previewTitle locale =
    t locale "Preview with a sample invoice" "Forhåndsvisning med en eksempelfaktura"


previewSample : Locale -> String
previewSample locale =
    t locale "Filled in with a sample invoice." "Utfylt med en eksempelfaktura."


sampleTenant : String
sampleTenant =
    "Nordlys Energi AS"


sampleAmount : String
sampleAmount =
    "NOK 12 500,00"


sampleDueDate : String
sampleDueDate =
    "2027-01-14"


sampleLink : String
sampleLink =
    "/tenants/1/invoices/1"


saved : Locale -> String
saved locale =
    t locale "Settings saved." "Innstillingene er lagret."


conflictTitle : Locale -> String
conflictTitle locale =
    t locale "Someone else changed the settings. Choose a value for each difference." "Noen andre har endret innstillingene. Velg en verdi for hver forskjell."



-- NOTES


notesTitle : Locale -> String
notesTitle locale =
    t locale "Internal notes" "Interne notater"


notesIntro : Locale -> String
notesIntro locale =
    t locale "Only Fjordbase staff see these notes. The customer never does." "Bare Fjordbase-ansatte ser disse notatene. Kunden ser dem aldri."


noteLabel : Locale -> String
noteLabel locale =
    t locale "Notes about this organisation" "Notater om denne organisasjonen"


noteDraftLabel : Locale -> String
noteDraftLabel locale =
    t locale "New note" "Nytt notat"


noteHint : Locale -> String
noteHint locale =
    t locale "Markdown works." "Markdown fungerer."


notePost : Locale -> String
notePost locale =
    t locale "Post" "Send"


noteAdd : Locale -> String
noteAdd locale =
    t locale "Note posted." "Notatet er lagt til."


noNotes : Locale -> String
noNotes locale =
    t locale "No notes yet." "Ingen notater ennå."
