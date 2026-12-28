module Copy.Frame exposing
    ( actionsGroup
    , bellLabel
    , closeRequest
    , darkToggle
    , goTo
    , helpButton
    , helpTitle
    , importStatement
    , inboxEmpty
    , kindLabel
    , liveLabel
    , livePaused
    , liveTitle
    , markFailed
    , markUncertain
    , navigationGroup
    , newCustomer
    , newEntry
    , newInvoice
    , noteBody
    , noteTitle
    , notificationsIntro
    , openAll
    , openPalette
    , paletteLabel
    , palettePlaceholder
    , paletteRecords
    , paletteRecordsEmpty
    , paletteRecordsFailed
    , pauseLive
    , recentGroup
    , reconcileBank
    , resumeLive
    , searchEmpty
    , searchHint
    , searchIntro
    , searchPage
    , shortcutFocusSearch
    , shortcutHelp
    , shortcutNew
    , switchLanguage
    , unreadFilter
    )

{-| The texts of the frame: the command palette, the shortcut help, the bell, the notifications
and the search page. A notification is a code and parameters from the server; its words are here.
-}

import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)


paletteLabel : Locale -> String
paletteLabel locale =
    Locale.pick locale { nb = "Kommandopalett", en = "Command palette" }


palettePlaceholder : Locale -> String
palettePlaceholder locale =
    Locale.pick locale { nb = "Gå til, handle eller søk i regnskapet ...", en = "Go to, act or search the books ..." }


openPalette : Locale -> String
openPalette locale =
    Locale.pick locale { nb = "Åpne kommandopaletten", en = "Open the command palette" }


paletteRecords : Locale -> String
paletteRecords locale =
    Locale.pick locale { nb = "Poster", en = "Records" }


paletteRecordsEmpty : Locale -> String
paletteRecordsEmpty locale =
    Locale.pick locale { nb = "Ingen treff i regnskapet", en = "Nothing found in the books" }


paletteRecordsFailed : Locale -> String
paletteRecordsFailed locale =
    Locale.pick locale { nb = "Søket mislyktes", en = "The search failed" }


navigationGroup : Locale -> String
navigationGroup locale =
    Locale.pick locale { nb = "Navigasjon", en = "Navigation" }


actionsGroup : Locale -> String
actionsGroup locale =
    Locale.pick locale { nb = "Handlinger", en = "Actions" }


recentGroup : Locale -> String
recentGroup locale =
    Locale.pick locale { nb = "Sist åpnet", en = "Recent" }


goTo : Locale -> String -> String
goTo locale place =
    Locale.pick locale { nb = "Gå til " ++ String.toLower place, en = "Go to " ++ String.toLower place }


newEntry : Locale -> String
newEntry locale =
    Locale.pick locale { nb = "Nytt bilag", en = "New journal entry" }


newInvoice : Locale -> String
newInvoice locale =
    Locale.pick locale { nb = "Ny faktura", en = "New invoice" }


newCustomer : Locale -> String
newCustomer locale =
    Locale.pick locale { nb = "Ny kunde", en = "New customer" }


importStatement : Locale -> String
importStatement locale =
    Locale.pick locale { nb = "Importer kontoutskrift", en = "Import statement" }


reconcileBank : Locale -> String
reconcileBank locale =
    Locale.pick locale { nb = "Avstem bank", en = "Reconcile the bank" }


closeRequest : Locale -> String
closeRequest locale =
    Locale.pick locale { nb = "Be om avslutning av forrige måned", en = "Request close of last month" }


switchLanguage : Locale -> String
switchLanguage locale =
    Locale.pick locale { nb = "Bytt til engelsk", en = "Switch to Norwegian" }


darkToggle : Locale -> String
darkToggle locale =
    Locale.pick locale { nb = "Bytt mellom lyst og mørkt tema", en = "Toggle dark mode" }


helpButton : Locale -> String
helpButton locale =
    Locale.pick locale { nb = "Hurtigtaster", en = "Keyboard shortcuts" }


helpTitle : Locale -> String
helpTitle locale =
    Locale.pick locale { nb = "Hurtigtaster på denne siden", en = "Shortcuts on this page" }


shortcutHelp : Locale -> String
shortcutHelp locale =
    Locale.pick locale { nb = "Vis hurtigtastene", en = "Show the keyboard shortcuts" }


shortcutFocusSearch : Locale -> String
shortcutFocusSearch locale =
    Locale.pick locale { nb = "Søk i listen", en = "Search the list" }


shortcutNew : Locale -> String
shortcutNew locale =
    Locale.pick locale { nb = "Ny post i listen", en = "New record in the list" }


bellLabel : Locale -> String
bellLabel locale =
    Locale.pick locale { nb = "Varsler", en = "Notifications" }


markFailed : Locale -> String
markFailed locale =
    Locale.pick locale { nb = "Varslene ble ikke endret", en = "The notifications were not changed" }


{-| The answer to a mark never came, so it may have gone through.
-}
markUncertain : Locale -> String
markUncertain locale =
    Locale.pick locale { nb = "Det er ikke sikkert at varslene ble endret", en = "It is not certain that the notifications were changed" }


openAll : Locale -> String
openAll locale =
    Locale.pick locale { nb = "Vis alle varsler", en = "Show all notifications" }


notificationsIntro : Locale -> String
notificationsIntro locale =
    Locale.pick locale { nb = "Det som gjelder deg: regninger, avslutninger, importer og forfalte fakturaer.", en = "What concerns you: bills, period closes, imports and overdue invoices." }


inboxEmpty : Locale -> String
inboxEmpty locale =
    Locale.pick locale { nb = "Ingen varsler", en = "No notifications" }


unreadFilter : Locale -> String
unreadFilter locale =
    Locale.pick locale { nb = "Bare uleste", en = "Unread only" }


liveLabel : Locale -> String
liveLabel locale =
    Locale.pick locale { nb = "Live", en = "Live" }


livePaused : Locale -> String
livePaused locale =
    Locale.pick locale { nb = "Satt på pause", en = "Paused" }


liveTitle : Locale -> Bool -> String
liveTitle locale paused =
    if paused then
        resumeLive locale

    else
        pauseLive locale


pauseLive : Locale -> String
pauseLive locale =
    Locale.pick locale { nb = "Sett oppdateringer på pause", en = "Pause live updates" }


resumeLive : Locale -> String
resumeLive locale =
    Locale.pick locale { nb = "Fortsett oppdateringer", en = "Resume live updates" }


searchPage : Locale -> String
searchPage locale =
    Locale.pick locale { nb = "Søk", en = "Search" }


searchIntro : Locale -> String
searchIntro locale =
    Locale.pick locale { nb = "Kontoer, kunder, fakturaer, bilag og banklinjer. Et tall treffer også beløp.", en = "Accounts, customers, invoices, entries and bank lines. A number also matches amounts." }


searchHint : Locale -> String
searchHint locale =
    Locale.pick locale { nb = "Skriv minst to tegn i søkefeltet.", en = "Type at least two characters in the search field." }


searchEmpty : Locale -> String -> String
searchEmpty locale text =
    Locale.pick locale { nb = "Ingen treff for «" ++ text ++ "»", en = "Nothing found for \"" ++ text ++ "\"" }


kindLabel : Locale -> String -> String
kindLabel locale kind =
    case kind of
        "account" ->
            Locale.pick locale { nb = "Konto", en = "Account" }

        "customer" ->
            Locale.pick locale { nb = "Kunde", en = "Customer" }

        "invoice" ->
            Locale.pick locale { nb = "Faktura", en = "Invoice" }

        "journal" ->
            Locale.pick locale { nb = "Bilag", en = "Entry" }

        _ ->
            Locale.pick locale { nb = "Banklinje", en = "Bank line" }


param : String -> Dict String String -> String
param name params =
    Dict.get name params |> Maybe.withDefault ""


noteTitle : Locale -> String -> String
noteTitle locale kind =
    case kind of
        "period.closeRequested" ->
            Locale.pick locale { nb = "Avslutning venter på din godkjenning", en = "A close awaits your approval" }

        "period.closed" ->
            Locale.pick locale { nb = "Avslutningen er godkjent", en = "Your close request was approved" }

        "period.closeRejected" ->
            Locale.pick locale { nb = "Avslutningen ble avvist", en = "Your close request was rejected" }

        "bank.imported" ->
            Locale.pick locale { nb = "Bankimport ferdig", en = "A bank import finished" }

        "bank.newLine" ->
            Locale.pick locale { nb = "Ny banklinje", en = "A new bank line" }

        "invoice.overdue" ->
            Locale.pick locale { nb = "Faktura er forfalt", en = "An invoice became overdue" }

        "invoice.paid" ->
            Locale.pick locale { nb = "Faktura er betalt", en = "An invoice was paid" }

        "bill.awaiting" ->
            Locale.pick locale { nb = "En regning venter på din godkjenning", en = "A bill awaits your approval" }

        "bill.rejected" ->
            Locale.pick locale { nb = "Regningen din ble avvist", en = "Your bill was rejected" }

        "vat.filed" ->
            Locale.pick locale { nb = "Mva-melding levert", en = "A VAT return was filed" }

        _ ->
            kind


noteBody : Locale -> String -> Dict String String -> String
noteBody locale kind params =
    case kind of
        "period.closeRequested" ->
            Locale.pick locale { nb = param "by" params ++ " ber om å avslutte " ++ param "period" params, en = param "by" params ++ " asks to close " ++ param "period" params }

        "period.closed" ->
            Locale.pick locale { nb = param "period" params ++ " ble godkjent av " ++ param "by" params, en = param "period" params ++ " was approved by " ++ param "by" params }

        "period.closeRejected" ->
            Locale.pick locale { nb = param "period" params ++ " ble avvist av " ++ param "by" params ++ ": " ++ param "reason" params, en = param "period" params ++ " was rejected by " ++ param "by" params ++ ": " ++ param "reason" params }

        "bank.imported" ->
            Locale.pick locale { nb = param "by" params ++ " importerte " ++ param "count" params ++ " linjer", en = param "by" params ++ " imported " ++ param "count" params ++ " lines" }

        "bank.newLine" ->
            param "text" params

        "invoice.overdue" ->
            Locale.pick locale { nb = param "number" params ++ " til " ++ param "customer" params ++ " er forfalt", en = param "number" params ++ " for " ++ param "customer" params ++ " is overdue" }

        "invoice.paid" ->
            Locale.pick locale { nb = param "number" params ++ " fra " ++ param "customer" params ++ " er betalt", en = param "number" params ++ " from " ++ param "customer" params ++ " was paid" }

        "bill.awaiting" ->
            Locale.pick locale { nb = param "number" params ++ " fra " ++ param "supplier" params, en = param "number" params ++ " from " ++ param "supplier" params }

        "bill.rejected" ->
            Locale.pick locale { nb = param "number" params ++ " ble avvist av " ++ param "by" params ++ ": " ++ param "reason" params, en = param "number" params ++ " was rejected by " ++ param "by" params ++ ": " ++ param "reason" params }

        "vat.filed" ->
            Locale.pick locale { nb = param "by" params ++ " leverte " ++ param "term" params, en = param "by" params ++ " filed " ++ param "term" params }

        _ ->
            ""
