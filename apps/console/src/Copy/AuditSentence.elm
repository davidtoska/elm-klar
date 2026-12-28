module Copy.AuditSentence exposing (norwegian, sentence)

{-| The sentence of an audit row. The server writes it once, in English, in the row itself (the
log is a record, not a text that follows the reader); a Norwegian reader gets the same sentence from
this phrase book. A sentence that is not in the book is shown as it was written.
-}

import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)


sentence : Locale -> String -> String
sentence locale summary =
    Locale.pick locale { nb = Maybe.withDefault summary (norwegian summary), en = summary }


{-| The Norwegian sentence, or nothing when no phrase fits.
-}
norwegian : String -> Maybe String
norwegian summary =
    firstFit summary phrases


firstFit : String -> List ( String, String ) -> Maybe String
firstFit summary list =
    case list of
        [] ->
            Nothing

        ( english, nb ) :: rest ->
            case match (pieces english) summary Dict.empty of
                Just found ->
                    Just (fill found nb)

                Nothing ->
                    firstFit summary rest


{-| A phrase as its fixed texts and its holes: "{a} edited {b}" is a hole, " edited ", a hole.
-}
type Piece
    = Fixed String
    | Hole String


pieces : String -> List Piece
pieces phrase =
    case String.split "{" phrase of
        [] ->
            []

        first :: rest ->
            fixed first
                ++ List.concatMap
                    (\part -> Hole (String.left 1 part) :: fixed (String.dropLeft 2 part))
                    rest


fixed : String -> List Piece
fixed text =
    if String.isEmpty text then
        []

    else
        [ Fixed text ]


match : List Piece -> String -> Dict String String -> Maybe (Dict String String)
match phrase text found =
    case phrase of
        [] ->
            if String.isEmpty text then
                Just found

            else
                Nothing

        [ Hole name ] ->
            if String.isEmpty text then
                Nothing

            else
                Just (Dict.insert name text found)

        [ Hole name, Fixed end ] ->
            -- the last fixed text ends the sentence
            if String.endsWith end text && String.length text > String.length end then
                Just (Dict.insert name (String.dropRight (String.length end) text) found)

            else
                Nothing

        (Fixed start) :: rest ->
            if String.startsWith start text then
                match rest (String.dropLeft (String.length start) text) found

            else
                Nothing

        (Hole name) :: (((Fixed next) :: _) as rest) ->
            case String.indexes next text of
                at :: _ ->
                    if at == 0 then
                        Nothing

                    else
                        match rest (String.dropLeft at text) (Dict.insert name (String.left at text) found)

                [] ->
                    Nothing

        (Hole _) :: _ ->
            Nothing


fill : Dict String String -> String -> String
fill found phrase =
    Dict.foldl
        (\name value ->
            String.replace ("{" ++ name ++ "}")
                (if name == "a" then
                    -- a support session: "Astrid Lund as Kari Nordmann"
                    String.replace " as " " som " value

                 else
                    value
                )
        )
        phrase
        found


{-| The first phrase that fits is used: a longer phrase stands before the shorter one it holds.
-}
phrases : List ( String, String )
phrases =
    [ ( "{a} signed in through the demo switch", "{a} logget inn med demobytteren" )
    , ( "{a} signed in with single sign-on", "{a} logget inn med enkel pålogging" )
    , ( "{a} signed in", "{a} logget inn" )
    , ( "{a} signed out", "{a} logget ut" )
    , ( "Failed sign-in for {b}", "Mislykket innlogging for {b}" )
    , ( "{a} added the domain {b}", "{a} la til domenet {b}" )
    , ( "{a} removed the domain {b}", "{a} fjernet domenet {b}" )
    , ( "{a} checked the domain {b}", "{a} sjekket domenet {b}" )
    , ( "{a} created the plan {b}", "{a} opprettet planen {b}" )
    , ( "{a} changed the plan to {b} with {c} seats, billed yearly", "{a} byttet til planen {b} med {c} brukerplasser og årlig betaling" )
    , ( "{a} changed the plan to {b} with {c} seat, billed yearly", "{a} byttet til planen {b} med {c} brukerplass og årlig betaling" )
    , ( "{a} changed the plan to {b} with {c} seats, billed monthly", "{a} byttet til planen {b} med {c} brukerplasser og månedlig betaling" )
    , ( "{a} changed the plan to {b} with {c} seat, billed monthly", "{a} byttet til planen {b} med {c} brukerplass og månedlig betaling" )
    , ( "{a} scheduled a change to {b} with {c} seats, billed yearly", "{a} planla en endring til {b} med {c} brukerplasser og årlig betaling" )
    , ( "{a} scheduled a change to {b} with {c} seat, billed yearly", "{a} planla en endring til {b} med {c} brukerplass og årlig betaling" )
    , ( "{a} scheduled a change to {b} with {c} seats, billed monthly", "{a} planla en endring til {b} med {c} brukerplasser og månedlig betaling" )
    , ( "{a} scheduled a change to {b} with {c} seat, billed monthly", "{a} planla en endring til {b} med {c} brukerplass og månedlig betaling" )
    , ( "{a} changed the plan to {b} with {c} seats", "{a} byttet til planen {b} med {c} brukerplasser" )
    , ( "{a} changed the plan to {b} with {c} seat", "{a} byttet til planen {b} med {c} brukerplass" )
    , ( "{a} changed the seats of {b} with {c} seats", "{a} endret til {c} brukerplasser på planen {b}" )
    , ( "{a} changed the seats of {b} with {c} seat", "{a} endret til {c} brukerplass på planen {b}" )
    , ( "{a} scheduled a change to {b} with {c} seats", "{a} planla en endring til {b} med {c} brukerplasser" )
    , ( "{a} scheduled a change to {b} with {c} seat", "{a} planla en endring til {b} med {c} brukerplass" )
    , ( "{a} changed the plan {b}", "{a} endret planen {b}" )
    , ( "{a} archived the plan {b}", "{a} arkiverte planen {b}" )
    , ( "{a} added price version {b} of {c}, from {d}", "{a} la til prisversjon {b} av {c}, fra {d}" )
    , ( "{a} moved {b} subscriptions of {c} to the newest price version", "{a} flyttet {b} abonnementer på {c} til den nyeste prisversjonen" )
    , ( "{a} set up two-step sign-in", "{a} satte opp totrinnsinnlogging" )
    , ( "{a} passed two-step sign-in", "{a} fullførte totrinnsinnlogging" )
    , ( "{a} changed the platform settings", "{a} endret plattforminnstillingene" )
    , ( "{a} changed the {b} security settings", "{a} endret sikkerhetsinnstillingene" )
    , ( "{a} changed the role of {b} members", "{a} endret rollen til {b} medlemmer" )
    , ( "{a} changed the role of {b} member", "{a} endret rollen til {b} medlem" )
    , ( "{a} changed the role of {b} to {c}", "{a} endret rollen til {b} til {c}" )
    , ( "{a} changed the role {b}", "{a} endret rollen {b}" )
    , ( "{a} changed a role", "{a} endret en rolle" )
    , ( "{a} created the role {b}", "{a} opprettet rollen {b}" )
    , ( "{a} deleted the role {b}", "{a} slettet rollen {b}" )
    , ( "{a} changed {b} permissions of {c}", "{a} endret {b} tilganger for {c}" )
    , ( "{a} exported the audit log", "{a} eksporterte revisjonsloggen" )
    , ( "{a} exported the revenue report", "{a} eksporterte inntektsrapporten" )
    , ( "{a} exported the usage report", "{a} eksporterte forbruksrapporten" )
    , ( "{a} exported invoices", "{a} eksporterte fakturaer" )
    , ( "{a} exported deliveries", "{a} eksporterte leveranser" )
    , ( "{a} exported usage", "{a} eksporterte forbruket" )
    , ( "{a} exported members", "{a} eksporterte medlemmene" )
    , ( "{a} exported tenants", "{a} eksporterte organisasjonene" )
    , ( "{a} pinned {b} tenants to {c} on {d} in {e}", "{a} låste {b} organisasjoner til {c} på {d} i {e}" )
    , ( "{a} pinned {b} to {c} on {d} in {e}", "{a} låste {b} til {c} på {d} i {e}" )
    , ( "{a} removed the override of {b} on {c} in {d}", "{a} fjernet overstyringen for {b} på {c} i {d}" )
    , ( "{a} changed the targeting of {b} in {c}", "{a} endret målrettingen av {b} i {c}" )
    , ( "{a} changed targeting of the flag {b} in {c}", "{a} endret målrettingen av flagget {b} i {c}" )
    , ( "{a} created the flag {b} in {c}", "{a} opprettet flagget {b} i {c}" )
    , ( "{a} created the flag {b}", "{a} opprettet flagget {b}" )
    , ( "{a} edited the flag {b}", "{a} endret flagget {b}" )
    , ( "{a} archived the flag {b}", "{a} arkiverte flagget {b}" )
    , ( "{a} restored the flag {b}", "{a} gjenopprettet flagget {b}" )
    , ( "{a} turned {b} on in {c}", "{a} slo på {b} i {c}" )
    , ( "{a} turned {b} off in {c}", "{a} slo av {b} i {c}" )
    , ( "{a} reverted {b} in {c} to version {d}", "{a} satte {b} i {c} tilbake til versjon {d}" )
    , ( "{a} planned a rollout of {b} in {c}", "{a} planla en utrulling av {b} i {c}" )
    , ( "{a} started the rollout of {b} at {c} %", "{a} startet utrullingen av {b} på {c} %" )
    , ( "{a} started the rollout of {b} in {c}", "{a} startet utrullingen av {b} i {c}" )
    , ( "{a} moved the rollout of {b} to {c} % in {d}", "{a} flyttet utrullingen av {b} til {c} % i {d}" )
    , ( "{a} completed the rollout of {b} in {c}", "{a} fullførte utrullingen av {b} i {c}" )
    , ( "{a} paused the rollout of {b} in {c}", "{a} satte utrullingen av {b} i {c} på pause" )
    , ( "{a} resumed the rollout of {b} in {c}", "{a} gjenopptok utrullingen av {b} i {c}" )
    , ( "{a} rolled back {b} in {c}", "{a} rullet tilbake {b} i {c}" )
    , ( "The guard paused the rollout of {b} in {c}: {d} errors", "Vakten satte utrullingen av {b} i {c} på pause: {d} feil" )
    , ( "{a} ended a session of {b}", "{a} avsluttet en økt for {b}" )
    , ( "{a} ended a session", "{a} avsluttet en økt" )
    , ( "{a} ended another session", "{a} avsluttet en annen økt" )
    , ( "{a} ended {b} sessions of {c}", "{a} avsluttet {b} økter for {c}" )
    , ( "{a} invited {b} as {c}", "{a} inviterte {b} som {c}" )
    , ( "{a} invited {b}", "{a} inviterte {b}" )
    , ( "{a} sent the invitation to {b} again", "{a} sendte invitasjonen til {b} på nytt" )
    , ( "{a} revoked the invitation to {b}", "{a} trakk tilbake invitasjonen til {b}" )
    , ( "{a} restored the invitation to {b}", "{a} gjenopprettet invitasjonen til {b}" )
    , ( "{a} accepted the invitation to {b}", "{a} godtok invitasjonen til {b}" )
    , ( "{b} invitation expired", "{b} invitasjon utløp" )
    , ( "{b} invitations expired", "{b} invitasjoner utløp" )
    , ( "{a} saved the single sign-on connection", "{a} lagret tilkoblingen for enkel pålogging" )
    , ( "{a} tested the single sign-on connection: {b}", "{a} testet tilkoblingen for enkel pålogging" )
    , ( "{a} activated single sign-on", "{a} aktiverte enkel pålogging" )
    , ( "{a} deactivated single sign-on", "{a} deaktiverte enkel pålogging" )
    , ( "{a} made single sign-on required", "{a} gjorde enkel pålogging påkrevd" )
    , ( "{a} stopped requiring single sign-on", "{a} krever ikke lenger enkel pålogging" )
    , ( "Preferences changed", "Egne innstillinger endret" )
    , ( "Saved views changed: {b}", "Lagrede visninger endret: {b}" )
    , ( "{a} changed their password", "{a} endret passordet sitt" )
    , ( "{a} changed their name", "{a} endret navnet sitt" )
    , ( "{a} changed their settings", "{a} endret innstillingene sine" )
    , ( "{a} renamed the key {b} to {c}", "{a} ga nøkkelen {b} navnet {c}" )
    , ( "{a} created the key {b} by rotating {c}", "{a} opprettet nøkkelen {b} ved å rotere {c}" )
    , ( "{a} created the key {b}", "{a} opprettet nøkkelen {b}" )
    , ( "{a} rotated the key {b}", "{a} roterte nøkkelen {b}" )
    , ( "{a} revoked the key {b}", "{a} trakk tilbake nøkkelen {b}" )
    , ( "{b} API key expired", "{b} API-nøkkel utløp" )
    , ( "{b} API keys expired", "{b} API-nøkler utløp" )
    , ( "{b} rotated API key ended its overlap", "{b} rotert API-nøkkel er ute av overlappingen" )
    , ( "{b} rotated API keys ended their overlap", "{b} roterte API-nøkler er ute av overlappingen" )
    , ( "{a} created the endpoint {b}", "{a} opprettet endepunktet {b}" )
    , ( "{a} changed the endpoint {b}", "{a} endret endepunktet {b}" )
    , ( "{a} deleted the endpoint {b}", "{a} slettet endepunktet {b}" )
    , ( "{a} enabled the endpoint {b}", "{a} slo på endepunktet {b}" )
    , ( "{a} disabled the endpoint {b}", "{a} slo av endepunktet {b}" )
    , ( "{a} rolled the signing secret of an endpoint", "{a} byttet signeringsnøkkelen til et endepunkt" )
    , ( "{a} sent the test event {b} to {c}", "{a} sendte testhendelsen {b} til {c}" )
    , ( "Endpoint {b} was disabled automatically (gone)", "Endepunktet {b} ble slått av automatisk (adressen finnes ikke lenger)" )
    , ( "Endpoint {b} was disabled automatically (failures)", "Endepunktet {b} ble slått av automatisk (for mange feil)" )
    , ( "Endpoint {b} was disabled automatically ({c})", "Endepunktet {b} ble slått av automatisk" )
    , ( "{a} resent {b} deliveries", "{a} sendte {b} leveranser på nytt" )
    , ( "{a} resent {b} to {c}", "{a} sendte {b} til {c} på nytt" )
    , ( "{a} set support access to off", "{a} slo av støttetilgangen" )
    , ( "{a} set support access to open", "{a} åpnet støttetilgangen til den slås av" )
    , ( "{a} set support access to 24h", "{a} åpnet støttetilgangen i 24 timer" )
    , ( "{a} set support access to 7d", "{a} åpnet støttetilgangen i 7 dager" )
    , ( "{a} stopped viewing as {b}", "{a} sluttet å se som {b}" )
    , ( "{a} signed out while viewing as {b}", "{a} logget ut mens visningen som {b} pågikk" )
    , ( "The session of {b} as {c} expired", "Sesjonen til {b} som {c} utløp" )
    , ( "{a} changed a setting as {b}", "{a} endret en innstilling som {b}" )
    , ( "{a} started viewing {b} as {c}: {d}", "{a} startet visning av {b} som {c}: {d}" )
    , ( "{a} started viewing as {b}: {c}", "{a} begynte å se som {b}: {c}" )
    , ( "{a} saved views of {b}", "{a} lagret visninger" )
    , ( "{a} extended the trial by {b} days ({c})", "{a} forlenget prøveperioden med {b} dager ({c})" )
    , ( "{a} wrote an internal note on {b}", "{a} skrev et internt notat om {b}" )
    , ( "{a} reopened an internal note", "{a} gjenåpnet et internt notat" )
    , ( "{a} resolved an internal note", "{a} løste et internt notat" )
    , ( "{a} recorded a payment on {b}", "{a} registrerte en betaling på {b}" )
    , ( "{a} retried the payment of {b}: succeeded", "{a} prøvde betalingen av {b} på nytt: vellykket" )
    , ( "{a} retried the payment of {b}: failed", "{a} prøvde betalingen av {b} på nytt: mislyktes" )
    , ( "{a} voided {b}", "{a} annullerte {b}" )
    , ( "{a} issued credit note {b} on {c}", "{a} utstedte kreditnota {b} på {c}" )
    , ( "{a} set the payment demo to {b}", "{a} endret betalingsdemoen" )
    , ( "{a} resumed the subscription", "{a} gjenopptok abonnementet" )
    , ( "{a} cancelled the subscription at period end", "{a} sa opp abonnementet ved periodens slutt" )
    , ( "{a} cancelled the scheduled change", "{a} avlyste den planlagte endringen" )
    , ( "{a} ran billing through {b}: {c} invoices created", "{a} kjørte fakturering til og med {b}: {c} fakturaer opprettet" )
    , ( "{a} ran billing through {b}: {c} invoice created", "{a} kjørte fakturering til og med {b}: {c} faktura opprettet" )
    , ( "Period-end sweep: {b} invoices created", "Periodeslutt: {b} fakturaer opprettet" )
    , ( "Period-end sweep: {b} invoice created", "Periodeslutt: {b} faktura opprettet" )
    , ( "Closed at the end of the period", "Stengt ved periodens slutt" )
    , ( "Scheduled change applied: {b} to {c}, billed yearly", "Planlagt endring gjennomført: {b} til {c} med årlig betaling" )
    , ( "Scheduled change applied: {b} to {c}, billed monthly", "Planlagt endring gjennomført: {b} til {c} med månedlig betaling" )
    , ( "Scheduled change applied: {b} to {c}", "Planlagt endring gjennomført: {b} til {c}" )
    , ( "Payment of {b} succeeded", "Betalingen av {b} var vellykket" )
    , ( "Payment of {b} failed, dunning step {c}", "Betalingen av {b} mislyktes, purretrinn {c}" )
    , ( "Trial ended without a payment method: moved to Free", "Prøveperioden er over uten betalingsmåte: flyttet til Free" )
    , ( "Trial ended: first invoice follows", "Prøveperioden er over: første faktura følger" )
    , ( "Reactivated after the unpaid invoice was paid", "Aktivert igjen etter at den ubetalte fakturaen ble betalt" )
    , ( "Suspended by dunning: unpaid invoice {b}", "Suspendert av purringen: ubetalt faktura {b}" )
    , ( "{b} reached {c} percent of the plan", "{b} har nådd {c} prosent av planen" )
    , ( "{a} added {b} as {c}", "{a} la til {b} som {c}" )
    , ( "{a} deactivated a member", "{a} deaktiverte et medlem" )
    , ( "{a} changed a member", "{a} endret et medlem" )
    , ( "{a} deactivated {b} members", "{a} deaktiverte {b} medlemmer" )
    , ( "{a} deactivated {b} member", "{a} deaktiverte {b} medlem" )
    , ( "{a} deactivated {b}", "{a} deaktiverte {b}" )
    , ( "{a} reactivated {b}", "{a} aktiverte {b} igjen" )
    , ( "{a} renamed {b}", "{a} endret navnet på {b}" )
    , ( "{a} suspended {b}", "{a} suspenderte {b}" )
    , ( "{a} activated {b}", "{a} aktiverte {b}" )
    , ( "{a} restored {b}", "{a} gjenopprettet {b}" )
    , ( "{a} closed {b}", "{a} stengte {b}" )
    , ( "{a} added the tag {b} to {c} organisations", "{a} la taggen {b} på {c} organisasjoner" )
    , ( "{a} added the tag {b} to {c} organisation", "{a} la taggen {b} på {c} organisasjon" )
    , ( "{a} removed the tag {b} from {c} organisations", "{a} fjernet taggen {b} fra {c} organisasjoner" )
    , ( "{a} removed the tag {b} from {c} organisation", "{a} fjernet taggen {b} fra {c} organisasjon" )
    , ( "{a} edited {b}", "{a} endret {b}" )
    , ( "{a} created {b}", "{a} opprettet {b}" )
    ]
