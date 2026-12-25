module Copy.Support exposing
    ( accessChanged
    , accessClosed
    , accessIntro
    , accessOnlyCustomer
    , accessOnlyCustomerTitle
    , accessState
    , auditTitle
    , bannerMode
    , bannerText
    , choiceHint
    , choiceLabel
    , choiceName
    , close
    , colEnded
    , colMember
    , colMode
    , colReason
    , colStaff
    , colStarted
    , colStatus
    , colTenant
    , colWrites
    , confirmLabel
    , confirmMessage
    , confirmQuestion
    , durationLabel
    , emptyText
    , emptyTitle
    , endNow
    , endNowDone
    , endReasonName
    , filterLabel
    , filterMode
    , filterStatus
    , listIntro
    , minutesLeft
    , minutesOption
    , modeLabel
    , modeName
    , modeReadHint
    , modeWriteHint
    , noAudit
    , pastEmpty
    , pastLabel
    , pastTitle
    , reasonHint
    , reasonLabel
    , searchPlaceholder
    , sessionOver
    , sessionsLabel
    , startLabel
    , statusName
    , stop
    , stopFailed
    , viewAs
    , viewAsMessage
    , viewAsOwner
    , viewAsTitle
    )

{-| The texts of support access and of viewing as a member: the consent page, the support
sessions list, the "View as" dialog and the banner.
-}

import Klar.Locale as Locale exposing (Locale)



-- VIEW AS


viewAs : Locale -> String
viewAs locale =
    Locale.pick locale { nb = "Se som medlem", en = "View as member" }


viewAsOwner : Locale -> String
viewAsOwner locale =
    Locale.pick locale { nb = "Se som eier", en = "View as Owner" }


viewAsTitle : Locale -> String -> String
viewAsTitle locale name =
    Locale.pick locale { nb = "Se som " ++ name, en = "View as " ++ name }


viewAsMessage : Locale -> String
viewAsMessage locale =
    Locale.pick locale
        { nb = "Du ser produktet slik medlemmet ser det. Det krever at kundens støttetilgang er på, og hele økten føres i revisjonsloggen med ditt og medlemmets navn."
        , en = "You see the product as the member sees it. It needs the customer's support access to be on, and the whole session is written to the audit log with your name and the member's."
        }


accessClosed : Locale -> String
accessClosed locale =
    Locale.pick locale
        { nb = "Kunden har støttetilgang av, så ingen kan se som et medlem her. En eier eller administrator i organisasjonen kan slå den på."
        , en = "The customer has support access off, so nobody can view as a member here. An owner or administrator of the organisation can switch it on."
        }


reasonLabel : Locale -> String
reasonLabel locale =
    Locale.pick locale { nb = "Grunn", en = "Reason" }


reasonHint : Locale -> String
reasonHint locale =
    Locale.pick locale { nb = "Minst 10 tegn, for eksempel saksnummeret.", en = "At least 10 characters, such as the ticket number." }


durationLabel : Locale -> String
durationLabel locale =
    Locale.pick locale { nb = "Varighet", en = "Duration" }


minutesOption : Locale -> Int -> String
minutesOption locale n =
    Locale.pick locale { nb = String.fromInt n ++ " minutter", en = String.fromInt n ++ " minutes" }


modeLabel : Locale -> String
modeLabel locale =
    Locale.pick locale { nb = "Tilgang", en = "Access" }


modeName : Locale -> String -> String
modeName locale mode =
    if mode == "write" then
        Locale.pick locale { nb = "Med endringer", en = "With changes" }

    else
        Locale.pick locale { nb = "Skrivebeskyttet", en = "Read-only" }


modeReadHint : Locale -> String
modeReadHint locale =
    Locale.pick locale { nb = "Ingenting kan endres.", en = "Nothing can be changed." }


modeWriteHint : Locale -> String
modeWriteHint locale =
    Locale.pick locale { nb = "Endringer føres på medlemmets vegne og vises i revisjonsloggen.", en = "Changes are made on the member's behalf and show in the audit log." }


startLabel : Locale -> String
startLabel locale =
    Locale.pick locale { nb = "Start visning", en = "Start viewing" }



-- BANNER


bannerText : Locale -> { tenant : String, member : String, actor : String } -> String
bannerText locale names =
    Locale.pick locale
        { nb = names.actor ++ " ser " ++ names.tenant ++ " som " ++ names.member
        , en = names.actor ++ " is viewing " ++ names.tenant ++ " as " ++ names.member
        }


bannerMode : Locale -> String -> String
bannerMode locale mode =
    if mode == "write" then
        Locale.pick locale { nb = "Med endringer", en = "Changes allowed" }

    else
        Locale.pick locale { nb = "Skrivebeskyttet", en = "Read-only" }


minutesLeft : Locale -> Int -> String
minutesLeft locale n =
    if n <= 0 then
        Locale.pick locale { nb = "Mindre enn ett minutt igjen", en = "Less than a minute left" }

    else if n == 1 then
        Locale.pick locale { nb = "1 minutt igjen", en = "1 minute left" }

    else
        Locale.pick locale { nb = String.fromInt n ++ " minutter igjen", en = String.fromInt n ++ " minutes left" }


stop : Locale -> String
stop locale =
    Locale.pick locale { nb = "Stopp", en = "Stop" }


sessionOver : Locale -> String -> String
sessionOver locale tenant =
    Locale.pick locale
        { nb = "Støtteøkten hos " ++ tenant ++ " er over. Du er deg selv igjen."
        , en = "The support session at " ++ tenant ++ " is over. You are yourself again."
        }


stopFailed : Locale -> String
stopFailed locale =
    Locale.pick locale { nb = "Kunne ikke avslutte visningen. Prøv igjen.", en = "Could not stop viewing. Try again." }



-- SUPPORT ACCESS


accessIntro : Locale -> String
accessIntro locale =
    Locale.pick locale
        { nb = "Støttetilgang er kundens samtykke til at Fjordbase-ansatte kan se produktet som et medlem for å hjelpe. Bare kunden kan endre det."
        , en = "Support access is the customer's consent to Fjordbase staff viewing the product as a member in order to help. Only the customer can change it."
        }


accessState : Locale -> String -> Maybe String -> String
accessState locale choice until =
    case choice of
        "off" ->
            Locale.pick locale { nb = "Støttetilgang er av.", en = "Support access is off." }

        "open" ->
            Locale.pick locale { nb = "Støttetilgang er på til du trekker den tilbake.", en = "Support access is on until you withdraw it." }

        _ ->
            Locale.pick locale { nb = "Støttetilgang er på til " ++ Maybe.withDefault "" until ++ ".", en = "Support access is on until " ++ Maybe.withDefault "" until ++ "." }


choiceLabel : Locale -> String
choiceLabel locale =
    Locale.pick locale { nb = "Støttetilgang", en = "Support access" }


choiceName : Locale -> String -> String
choiceName locale choice =
    case choice of
        "24h" ->
            Locale.pick locale { nb = "24 timer", en = "24 hours" }

        "7d" ->
            Locale.pick locale { nb = "7 dager", en = "7 days" }

        "open" ->
            Locale.pick locale { nb = "Til den trekkes tilbake", en = "Until withdrawn" }

        _ ->
            Locale.pick locale { nb = "Av", en = "Off" }


choiceHint : Locale -> String -> String
choiceHint locale choice =
    case choice of
        "24h" ->
            Locale.pick locale { nb = "Støtte kan se som et medlem det neste døgnet.", en = "Support can view as a member for the next day." }

        "7d" ->
            Locale.pick locale { nb = "Støtte kan se som et medlem den neste uken.", en = "Support can view as a member for the next week." }

        "open" ->
            Locale.pick locale { nb = "Støtte kan se som et medlem til du slår det av.", en = "Support can view as a member until you switch it off." }

        _ ->
            Locale.pick locale { nb = "Ingen kan se som et medlem. Kjørende økter avsluttes.", en = "Nobody can view as a member. Running sessions end." }


accessOnlyCustomerTitle : Locale -> String
accessOnlyCustomerTitle locale =
    Locale.pick locale { nb = "Bare kunden kan endre dette", en = "Only the customer can change this" }


accessOnlyCustomer : Locale -> String
accessOnlyCustomer locale =
    Locale.pick locale
        { nb = "Støttetilgang er kundens samtykke. Be en eier eller administrator i organisasjonen slå den på."
        , en = "Support access is the customer's consent. Ask an owner or administrator of the organisation to switch it on."
        }


confirmQuestion : Locale -> String -> String
confirmQuestion locale choice =
    if choice == "off" then
        Locale.pick locale { nb = "Slå av støttetilgang?", en = "Switch off support access?" }

    else
        Locale.pick locale { nb = "Gi støttetilgang: " ++ String.toLower (choiceName locale choice) ++ "?", en = "Grant support access: " ++ String.toLower (choiceName locale choice) ++ "?" }


confirmMessage : Locale -> String -> String
confirmMessage locale choice =
    if choice == "off" then
        Locale.pick locale
            { nb = "Alle støttesesjoner som pågår avsluttes med en gang, og ingen kan se som et medlem før du slår den på igjen."
            , en = "Every running support session ends at once, and nobody can view as a member until you switch it on again."
            }

    else
        Locale.pick locale
            { nb = "Fjordbase-ansatte med støtterolle kan se produktet som et av medlemmene dine. Hver økt føres i revisjonsloggen."
            , en = "Fjordbase staff with a support role can view the product as one of your members. Every session is written to the audit log."
            }


confirmLabel : Locale -> String -> String
confirmLabel locale choice =
    if choice == "off" then
        Locale.pick locale { nb = "Slå av", en = "Switch off" }

    else
        Locale.pick locale { nb = "Gi tilgang", en = "Grant access" }


accessChanged : Locale -> String -> String
accessChanged locale choice =
    if choice == "off" then
        Locale.pick locale { nb = "Støttetilgang er slått av.", en = "Support access is switched off." }

    else
        Locale.pick locale { nb = "Støttetilgang er gitt: " ++ String.toLower (choiceName locale choice) ++ ".", en = "Support access granted: " ++ String.toLower (choiceName locale choice) ++ "." }


pastTitle : Locale -> String
pastTitle locale =
    Locale.pick locale { nb = "Tidligere støttesesjoner", en = "Past support sessions" }


pastLabel : Locale -> String
pastLabel locale =
    Locale.pick locale { nb = "Støttesesjoner i denne organisasjonen", en = "Support sessions in this organisation" }


pastEmpty : Locale -> String
pastEmpty locale =
    Locale.pick locale { nb = "Ingen har sett som et medlem i denne organisasjonen.", en = "Nobody has viewed as a member in this organisation." }



-- SUPPORT SESSIONS


listIntro : Locale -> String
listIntro locale =
    Locale.pick locale { nb = "Hvem som har sett produktet som hvilket medlem, og hvorfor.", en = "Who viewed the product as which member, and why." }


sessionsLabel : Locale -> String
sessionsLabel locale =
    Locale.pick locale { nb = "Støttesesjoner", en = "Support sessions" }


filterLabel : Locale -> String
filterLabel locale =
    Locale.pick locale { nb = "Filtrer støttesesjoner", en = "Filter support sessions" }


filterStatus : Locale -> String
filterStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


filterMode : Locale -> String
filterMode locale =
    Locale.pick locale { nb = "Tilgang", en = "Access" }


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    Locale.pick locale { nb = "Søk i grunn, ansatt, medlem eller kunde", en = "Search reason, staff, member or tenant" }


colStarted : Locale -> String
colStarted locale =
    Locale.pick locale { nb = "Startet", en = "Started" }


colEnded : Locale -> String
colEnded locale =
    Locale.pick locale { nb = "Avsluttet", en = "Ended" }


colStaff : Locale -> String
colStaff locale =
    Locale.pick locale { nb = "Ansatt", en = "Staff" }


colMember : Locale -> String
colMember locale =
    Locale.pick locale { nb = "Medlem", en = "Member" }


colTenant : Locale -> String
colTenant locale =
    Locale.pick locale { nb = "Kunde", en = "Tenant" }


colReason : Locale -> String
colReason locale =
    Locale.pick locale { nb = "Grunn", en = "Reason" }


colMode : Locale -> String
colMode locale =
    Locale.pick locale { nb = "Tilgang", en = "Access" }


colStatus : Locale -> String
colStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


colWrites : Locale -> String
colWrites locale =
    Locale.pick locale { nb = "Endringer", en = "Changes" }


statusName : Locale -> String -> String
statusName locale status =
    if status == "active" then
        Locale.pick locale { nb = "Pågår", en = "Running" }

    else
        Locale.pick locale { nb = "Avsluttet", en = "Ended" }


endReasonName : Locale -> String -> String
endReasonName locale reason =
    case reason of
        "stopped" ->
            Locale.pick locale { nb = "Stoppet", en = "Stopped" }

        "expired" ->
            Locale.pick locale { nb = "Utløpt", en = "Expired" }

        "signedOut" ->
            Locale.pick locale { nb = "Logget ut", en = "Signed out" }

        "accessRevoked" ->
            Locale.pick locale { nb = "Tilgang trukket tilbake", en = "Access withdrawn" }

        _ ->
            ""


emptyTitle : Locale -> String
emptyTitle locale =
    Locale.pick locale { nb = "Ingen støttesesjoner", en = "No support sessions" }


emptyText : Locale -> String
emptyText locale =
    Locale.pick locale { nb = "Ingen sesjoner passer til filteret.", en = "No session matches the filter." }


auditTitle : Locale -> String
auditTitle locale =
    Locale.pick locale { nb = "Revisjonsrader i sesjonen", en = "Audit rows of the session" }


noAudit : Locale -> String
noAudit locale =
    Locale.pick locale { nb = "Ingen revisjonsrader.", en = "No audit rows." }


endNow : Locale -> String
endNow locale =
    Locale.pick locale { nb = "Avslutt nå", en = "End now" }


close : Locale -> String
close locale =
    Locale.pick locale { nb = "Lukk", en = "Close" }


endNowDone : Locale -> String
endNowDone locale =
    Locale.pick locale { nb = "Sesjonen er avsluttet.", en = "The session has ended." }
