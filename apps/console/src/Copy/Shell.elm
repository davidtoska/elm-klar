module Copy.Shell exposing
    ( actionsGroup
    , bellLabel
    , groupHelp
    , groupNavigation
    , helpLabel
    , helpTitle
    , hitKind
    , hitsOfKind
    , inboxLabel
    , inboxTitle
    , inviteMembers
    , markFailed
    , newTenant
    , notificationBody
    , notificationTitle
    , paletteActions
    , paletteEmpty
    , paletteLabel
    , paletteNavigation
    , palettePlaceholder
    , paletteRecords
    , searchButton
    , searchEmptyText
    , searchEmptyTitle
    , searchIntro
    , searchLabel
    , searchPlaceholder
    , searchShort
    , searchTitle
    , shortcutAudit
    , shortcutDashboard
    , shortcutEdit
    , shortcutNew
    , shortcutPalette
    , shortcutSettings
    , shortcutTenants
    , stopViewing
    , switchLanguage
    , toggleDark
    )

{-| The texts of the shell's services: the bell, the palette, the shortcut sheet and the Search
page. One function per text (COMMON 1.13); a notification is a kind and its parameters on the
server, the sentence is made here.
-}

import Copy.Billing as Billing
import Copy.Count exposing (counted)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote



-- BELL


bellLabel : Locale -> String
bellLabel locale =
    Locale.pick locale { nb = "Varsler", en = "Notifications" }


inboxTitle : Locale -> String
inboxTitle locale =
    Locale.pick locale { nb = "Varsler", en = "Notifications" }


inboxLabel : Locale -> String
inboxLabel locale =
    Locale.pick locale { nb = "Innboks med varsler", en = "Notification inbox" }


{-| A mark or a dismissal that failed, and why. When the answer never came it may have gone through.
-}
markFailed : Locale -> Remote.Problem -> String
markFailed locale problem =
    Locale.pick locale
        (if List.member (Remote.kind problem) [ Remote.network, Remote.timeout ] then
            { nb = "Det er ikke sikkert at varslene ble endret. ", en = "It is not certain that the notifications were changed. " }

         else
            { nb = "Varslene ble ikke endret. ", en = "The notifications were not changed. " }
        )
        ++ (Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem))


notificationTitle : Locale -> String -> String -> String
notificationTitle locale kind staff =
    case kind of
        "impersonationStarted" ->
            Locale.pick locale
                { nb = "Support har åpnet organisasjonen din"
                , en = "Support accessed your organisation"
                }

        "invitationAccepted" ->
            Locale.pick locale { nb = "Invitasjon akseptert", en = "Invitation accepted" }

        "keyExpiring" ->
            Locale.pick locale { nb = "API-nøkkel utløper snart", en = "An API key is expiring" }

        "paymentFailed" ->
            Locale.pick locale { nb = "Betaling feilet", en = "Payment failed" }

        "trialEnding" ->
            Locale.pick locale { nb = "Prøveperioden slutter snart", en = "Your trial is ending" }

        "trialMovedToFree" ->
            Locale.pick locale { nb = "Flyttet til gratisplanen", en = "Moved to the Free plan" }

        "endpointDisabled" ->
            Locale.pick locale { nb = "Webhook-endepunkt slått av", en = "A webhook endpoint was disabled" }

        "quotaReached" ->
            Billing.quotaReachedTitle locale

        "rolloutPausedByGuard" ->
            Locale.pick locale { nb = "Utrulling satt på pause av vakten", en = "A rollout was paused by the guard" }

        _ ->
            if String.isEmpty staff then
                kind

            else
                kind ++ " (" ++ staff ++ ")"


notificationBody : Locale -> String -> String -> String -> String -> String
notificationBody locale kind staff reason name =
    case kind of
        "impersonationStarted" ->
            Locale.pick locale
                { nb = staff ++ " så på kontoen som medlem: " ++ reason
                , en = staff ++ " viewed the product as a member: " ++ reason
                }

        "invitationAccepted" ->
            Locale.pick locale { nb = name ++ " har blitt med.", en = name ++ " joined." }

        "keyExpiring" ->
            Locale.pick locale
                { nb = "Nøkkelen " ++ name ++ " utløper om " ++ counted locale (String.toInt reason |> Maybe.withDefault 0) "dag" "dager" ++ "."
                , en = "The key " ++ name ++ " expires in " ++ counted locale (String.toInt reason |> Maybe.withDefault 0) "day" "days" ++ "."
                }

        "paymentFailed" ->
            Locale.pick locale
                { nb = "Betalingen av " ++ name ++ " feilet (purretrinn " ++ reason ++ ")."
                , en = "The payment of " ++ name ++ " failed (dunning step " ++ reason ++ ")."
                }

        "trialEnding" ->
            Locale.pick locale { nb = "Prøveperioden slutter " ++ reason ++ ".", en = "The trial ends on " ++ reason ++ "." }

        "trialMovedToFree" ->
            Locale.pick locale
                { nb = "Prøveperioden endte uten betalingsmåte, og organisasjonen er flyttet til Free."
                , en = "The trial ended without a payment method; the organisation moved to Free."
                }

        "quotaReached" ->
            Billing.quotaReachedBody locale name reason

        "rolloutPausedByGuard" ->
            Locale.pick locale
                { nb = "Utrullingen av " ++ name ++ " ble satt på pause: høyere feilandel hos de som har den (" ++ reason ++ ")."
                , en = "The rollout of " ++ name ++ " was paused: a higher error share where it is exposed (" ++ reason ++ ")."
                }

        "endpointDisabled" ->
            Locale.pick locale
                { nb = "Endepunktet " ++ name ++ " ble slått av automatisk (" ++ reason ++ ")."
                , en = "The endpoint " ++ name ++ " was disabled automatically (" ++ reason ++ ")."
                }

        _ ->
            reason



-- PALETTE


palettePlaceholder : Locale -> String
palettePlaceholder locale =
    Locale.pick locale { nb = "Søk i kommandoer, organisasjoner og medlemmer ...", en = "Search commands, organisations and members ..." }


paletteLabel : Locale -> String
paletteLabel locale =
    Locale.pick locale { nb = "Kommandopalett", en = "Command palette" }


paletteEmpty : Locale -> String
paletteEmpty locale =
    Locale.pick locale { nb = "Ingen treff", en = "No results" }


paletteNavigation : Locale -> String
paletteNavigation locale =
    Locale.pick locale { nb = "Gå til", en = "Go to" }


paletteActions : Locale -> String
paletteActions locale =
    Locale.pick locale { nb = "Handlinger", en = "Actions" }


paletteRecords : Locale -> String
paletteRecords locale =
    Locale.pick locale { nb = "Poster", en = "Records" }


newTenant : Locale -> String
newTenant locale =
    Locale.pick locale { nb = "Ny organisasjon", en = "New tenant" }


inviteMembers : Locale -> String
inviteMembers locale =
    Locale.pick locale { nb = "Inviter medlemmer", en = "Invite members" }


stopViewing : Locale -> String
stopViewing locale =
    Locale.pick locale { nb = "Avslutt visning som medlem", en = "Stop impersonating" }


switchLanguage : Locale -> String
switchLanguage locale =
    Locale.pick locale { nb = "Bytt til English", en = "Switch to Norwegian" }


toggleDark : Locale -> String
toggleDark locale =
    Locale.pick locale { nb = "Bytt mellom mørk og lys", en = "Toggle dark mode" }


hitKind : Locale -> String -> String
hitKind locale kind =
    case kind of
        "member" ->
            Locale.pick locale { nb = "Medlem", en = "Member" }

        "delivery" ->
            Locale.pick locale { nb = "Levering", en = "Delivery" }

        "tenantDelivery" ->
            Locale.pick locale { nb = "Levering", en = "Delivery" }

        "apiKey" ->
            Locale.pick locale { nb = "API-nøkkel", en = "API key" }

        "apiRequest" ->
            Locale.pick locale { nb = "API-forespørsel", en = "API request" }

        "webhookEndpoint" ->
            Locale.pick locale { nb = "Endepunkt", en = "Endpoint" }

        "invoice" ->
            Locale.pick locale { nb = "Faktura", en = "Invoice" }

        "tenantInvoice" ->
            Locale.pick locale { nb = "Faktura", en = "Invoice" }

        _ ->
            Locale.pick locale { nb = "Organisasjon", en = "Organisation" }


{-| The heading of one kind of hits: how many there are, or how many of them are shown when there are more.
-}
hitsOfKind : Locale -> String -> Bool -> Int -> String
hitsOfKind locale kind more shown =
    if more then
        Locale.pick locale
            { nb = hitKind locale kind ++ " (de " ++ String.fromInt shown ++ " første)"
            , en = hitKind locale kind ++ " (the first " ++ String.fromInt shown ++ ")"
            }

    else
        hitKind locale kind ++ " (" ++ String.fromInt shown ++ ")"



-- SHORTCUTS


groupNavigation : Locale -> String
groupNavigation locale =
    Locale.pick locale { nb = "Navigasjon", en = "Navigation" }


actionsGroup : Locale -> String
actionsGroup locale =
    Locale.pick locale { nb = "Handlinger", en = "Actions" }


groupHelp : Locale -> String
groupHelp locale =
    Locale.pick locale { nb = "Hjelp", en = "Help" }


helpTitle : Locale -> String
helpTitle locale =
    Locale.pick locale { nb = "Hurtigtaster", en = "Keyboard shortcuts" }


helpLabel : Locale -> String
helpLabel locale =
    Locale.pick locale { nb = "Vis hurtigtaster", en = "Show the keyboard shortcuts" }


shortcutPalette : Locale -> String
shortcutPalette locale =
    Locale.pick locale { nb = "Åpne kommandopaletten", en = "Open the command palette" }


shortcutDashboard : Locale -> String
shortcutDashboard locale =
    Locale.pick locale { nb = "Gå til startsiden", en = "Go to the start page" }


shortcutTenants : Locale -> String
shortcutTenants locale =
    Locale.pick locale { nb = "Gå til kunder", en = "Go to tenants" }


shortcutAudit : Locale -> String
shortcutAudit locale =
    Locale.pick locale { nb = "Gå til revisjonsloggen", en = "Go to the audit log" }


shortcutSettings : Locale -> String
shortcutSettings locale =
    Locale.pick locale { nb = "Gå til innstillinger", en = "Go to settings" }


shortcutNew : Locale -> String
shortcutNew locale =
    Locale.pick locale { nb = "Ny post i listen", en = "New record on a list" }


shortcutEdit : Locale -> String
shortcutEdit locale =
    Locale.pick locale { nb = "Rediger posten", en = "Edit the record" }



-- SEARCH PAGE


searchTitle : Locale -> String
searchTitle locale =
    Locale.pick locale { nb = "Søk", en = "Search" }


searchIntro : Locale -> String
searchIntro locale =
    Locale.pick locale
        { nb = "Treff etter type. Lim inn et organisasjonsnummer, en slug eller en e-postadresse for å gå rett dit."
        , en = "Results by kind. Paste an organisation number, a slug or an email address to land on the record."
        }


searchLabel : Locale -> String
searchLabel locale =
    Locale.pick locale { nb = "Søketekst", en = "Search text" }


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    Locale.pick locale { nb = "Navn, slug, organisasjonsnummer eller e-post", en = "Name, slug, organisation number or email" }


searchButton : Locale -> String
searchButton locale =
    Locale.pick locale { nb = "Søk", en = "Search" }


searchShort : Locale -> String
searchShort locale =
    Locale.pick locale { nb = "Skriv minst to tegn.", en = "Type at least two characters." }


searchEmptyTitle : Locale -> String
searchEmptyTitle locale =
    Locale.pick locale { nb = "Ingen treff", en = "No results" }


searchEmptyText : Locale -> String
searchEmptyText locale =
    Locale.pick locale { nb = "Søket ser etter ord som begynner med teksten, i det rollen din har tilgang til. Prøv et annet ord.", en = "The search looks for words that start with the text, in what your role may read. Try another word." }
