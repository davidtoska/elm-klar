module Copy.Live exposing
    ( actorsLine
    , bellLabel
    , bellTitle
    , colour
    , colourHint
    , inbox
    , inboxEmpty
    , inboxHint
    , itemTitle
    , kindHint
    , kindLabel
    , liveFailing
    , liveLabel
    , liveNot
    , livePaused
    , notificationsHint
    , openInbox
    , pause
    , profileConflict
    , profileHint
    , profileSaved
    , refreshAskBody
    , refreshAskTitle
    , refreshNow
    , resume
    , saveProfile
    , shortcutsHint
    , staleBody
    , tabAppearance
    , tabNotifications
    , tabProfile
    , tabShortcuts
    , tabsLabel
    , title
    , writeFailed
    , yourName
    )

{-| The texts of the live parts: the poll mark, the bell, the inbox and the account tabs of Settings.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


inbox : Locale -> String
inbox l =
    pick l "Inbox" "Innboks"


inboxHint : Locale -> String
inboxHint l =
    pick l "One item for each issue you watch. Opening an item marks all of its notifications read." "Ett varsel per sak du følger. Å åpne et varsel markerer alle varslene om saken som lest."


inboxEmpty : Locale -> String
inboxEmpty l =
    pick l "You are up to date. You get a notification when an issue you watch changes." "Du er oppdatert. Du får et varsel når en sak du følger endres."


bellTitle : Locale -> String
bellTitle l =
    pick l "Notifications" "Varsler"


bellLabel : Locale -> Int -> String
bellLabel l n =
    case n of
        1 ->
            pick l "1 unread notification" "1 ulest varsel"

        _ ->
            pick l (String.fromInt n ++ " unread notifications") (String.fromInt n ++ " uleste varsler")


openInbox : Locale -> String
openInbox l =
    pick l "Open the inbox" "Åpne innboksen"


liveLabel : Locale -> String
liveLabel l =
    pick l "Live" "Live"


liveNot : Locale -> String
liveNot l =
    pick l "Not updated" "Ikke oppdatert"


liveFailing : Locale -> String
liveFailing l =
    pick l "No answer from the server, so this page may be old. It is asked again every ten seconds. Press to pause." "Serveren svarer ikke, så siden kan være gammel. Den spørres igjen hvert tiende sekund. Trykk for å sette på pause."


livePaused : Locale -> String
livePaused l =
    pick l "Paused" "Pauset"


pause : Locale -> String
pause l =
    pick l "Pause live updates" "Pause live-oppdateringer"


resume : Locale -> String
resume l =
    pick l "Resume live updates" "Fortsett live-oppdateringer"


staleBody : Locale -> String
staleBody l =
    pick l "Someone changed things on this page. Refresh to see the newest data; you are asked first if something you typed would be lost." "Noen har endret noe på denne siden. Oppdater for å se nyeste data; du blir spurt først hvis noe du har skrevet, ville gått tapt."


refreshAskTitle : Locale -> String
refreshAskTitle l =
    pick l "Refresh without saving?" "Oppdatere uten å lagre?"


refreshAskBody : Locale -> String
refreshAskBody l =
    pick l "What you have typed on this page is not saved, and goes when the newest data is read." "Det du har skrevet på denne siden, er ikke lagret og forsvinner når de nyeste dataene hentes."


refreshNow : Locale -> String
refreshNow l =
    pick l "Refresh" "Oppdater"


actorsLine : Locale -> Int -> List String -> String
actorsLine l more names =
    let
        who =
            String.join ", " names
    in
    if more > 0 then
        "+" ++ String.fromInt more ++ pick l " more" " til" ++ " · " ++ who

    else
        who


{-| The sentence of one item. The server's own sentence (English) is used for the kinds without a text here.
-}
itemTitle : Locale -> { kind : String, key : String, actors : List String, title : String, to : String } -> String
itemTitle l item =
    let
        who =
            List.head item.actors |> Maybe.withDefault (pick l "Someone" "Noen")
    in
    case item.kind of
        "mention" ->
            pick l (who ++ " mentioned you on " ++ item.key) (who ++ " nevnte deg på " ++ item.key)

        "assigned" ->
            pick l (item.key ++ " was assigned to you") (item.key ++ " ble tildelt deg")

        "comment" ->
            pick l ("New comment on " ++ item.key) ("Ny kommentar på " ++ item.key)

        "change" ->
            if item.to == "" then
                pick l (item.key ++ " was changed") (item.key ++ " ble endret")

            else
                pick l (item.key ++ " moved to " ++ item.to) (item.key ++ " ble flyttet til " ++ item.to)

        "blocker" ->
            pick l "A blocker of this issue is closed" "En sak som blokkerer denne, er lukket"
                ++ (case String.split ": " item.title of
                        [ _, blocker ] ->
                            ": " ++ blocker

                        _ ->
                            ""
                   )

        _ ->
            item.title


title : Locale -> String
title l =
    pick l "Account" "Konto"


tabsLabel : Locale -> String
tabsLabel l =
    pick l "Settings sections" "Seksjoner i innstillinger"


tabAppearance : Locale -> String
tabAppearance l =
    pick l "Appearance" "Utseende"


tabProfile : Locale -> String
tabProfile l =
    pick l "Profile" "Profil"


tabNotifications : Locale -> String
tabNotifications l =
    pick l "Notifications" "Varsler"


tabShortcuts : Locale -> String
tabShortcuts l =
    pick l "Shortcuts" "Hurtigtaster"


profileHint : Locale -> String
profileHint l =
    pick l "How others see you in lists, comments and on the board." "Slik ser andre deg i lister, kommentarer og på tavlen."


yourName : Locale -> String
yourName l =
    pick l "Name" "Navn"


colour : Locale -> String
colour l =
    pick l "Colour" "Farge"


colourHint : Locale -> String
colourHint l =
    pick l "A colour like #2f6fdd, or empty." "En farge som #2f6fdd, eller tom."


saveProfile : Locale -> String
saveProfile l =
    pick l "Save profile" "Lagre profil"


profileSaved : Locale -> String
profileSaved l =
    pick l "Profile saved." "Profilen er lagret."


{-| The sentence under a form whose save did not reach the server (`code` is the failure's code, `message` the server's own words).
-}
writeFailed : Locale -> String -> String -> String
writeFailed l code message =
    case code of
        "network" ->
            pick l "The connection was interrupted. Your changes are still here; try again." "Forbindelsen ble brutt. Endringene dine er fortsatt her; prøv igjen."

        "timeout" ->
            pick l "The reply took too long. Your changes are still here; try again." "Svaret tok for lang tid. Endringene dine er fortsatt her; prøv igjen."

        _ ->
            message


profileConflict : Locale -> String
profileConflict l =
    pick l "Your profile changed in another window. The newest version is shown; check it and save again." "Profilen din ble endret i et annet vindu. Den nyeste versjonen vises; se over og lagre på nytt."


notificationsHint : Locale -> String
notificationsHint l =
    pick l "Choose what you are notified about. A switched-off kind is never written for you." "Velg hva du får varsel om. En type du har slått av blir aldri skrevet til deg."


kindLabel : Locale -> String -> String
kindLabel l kind =
    case kind of
        "assigned" ->
            pick l "Assigned to you" "Tildelt deg"

        "mention" ->
            pick l "Mentions" "Omtaler"

        "comment" ->
            pick l "Comments on issues you watch" "Kommentarer på saker du følger"

        "change" ->
            pick l "Status changes on issues you watch" "Statusendringer på saker du følger"

        "blocker" ->
            pick l "A blocker is closed" "En blokkering er lukket"

        _ ->
            pick l "Sprints you are in" "Sprinter du er med i"


kindHint : Locale -> String -> String
kindHint l kind =
    case kind of
        "assigned" ->
            pick l "When someone gives you an issue." "Når noen gir deg en sak."

        "mention" ->
            pick l "When a comment names you with @." "Når en kommentar nevner deg med @."

        "comment" ->
            pick l "One item for each issue, not one for each comment." "Ett varsel per sak, ikke ett per kommentar."

        "change" ->
            pick l "When a watched issue moves to another status." "Når en sak du følger flyttes til en annen status."

        "blocker" ->
            pick l "When the last open blocker of an issue is done." "Når den siste åpne blokkeringen av en sak er ferdig."

        _ ->
            pick l "When a sprint you belong to starts or closes." "Når en sprint du er med i starter eller avsluttes."


shortcutsHint : Locale -> String
shortcutsHint l =
    pick l "The keys of the whole application. Press ? anywhere to see them." "Tastene i hele applikasjonen. Trykk ? hvor som helst for å se dem."
