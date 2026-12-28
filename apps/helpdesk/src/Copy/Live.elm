module Copy.Live exposing
    ( bell
    , demoCsat
    , demoNewTicket
    , demoRated
    , demoTicketMade
    , empty
    , liveOn
    , livePaused
    , notChanged
    , notificationLine
    , notifications
    , offline
    , offlineRetry
    , pageTitle
    , pauseLive
    , resumeLive
    , seeAll
    , unread
    )

{-| The texts of live updates (S19): the Live mark, the bell with its list, the offline
banner and the two demo entries of the demo menu.
-}

import Klar.Locale as Locale exposing (Locale)


p : Locale -> String -> String -> String
p l nb en =
    Locale.pick l { nb = nb, en = en }


liveOn : Locale -> String
liveOn l =
    p l "Live" "Live"


livePaused : Locale -> String
livePaused l =
    p l "Pauset" "Paused"


pauseLive : Locale -> String
pauseLive l =
    p l "Pause live-oppdatering" "Pause live updates"


resumeLive : Locale -> String
resumeLive l =
    p l "Fortsett live-oppdatering" "Resume live updates"


bell : Locale -> String
bell l =
    p l "Varsler" "Notifications"


{-| The title of a mark that failed. When its answer was `lost`, it may have gone through.
-}
notChanged : Locale -> Bool -> String
notChanged l lost =
    if lost then
        p l "Det er ikke sikkert at varslene ble endret" "It is not certain that the notifications were changed"

    else
        p l "Varslene ble ikke endret" "The notifications were not changed"


notifications : Locale -> String
notifications l =
    p l "Varsler" "Notifications"


seeAll : Locale -> String
seeAll l =
    p l "Se alle varsler" "See all notifications"


pageTitle : Locale -> String
pageTitle l =
    p l "Varsler" "Notifications"


empty : Locale -> String
empty l =
    p l "Ingen varsler" "No notifications"


unread : Locale -> Int -> String
unread l n =
    case n of
        1 ->
            p l "1 ulest varsel" "1 unread notification"

        _ ->
            p l (String.fromInt n ++ " uleste varsler") (String.fromInt n ++ " unread notifications")


offline : Locale -> String
offline l =
    p l "Ingen forbindelse til serveren. Endringer vises ikke før den er tilbake." "No connection to the server. Changes will not show until it is back."


offlineRetry : Locale -> String
offlineRetry l =
    p l "Prøv igjen" "Try again"


{-| One line of the list: `kind` is the server's, `body` a name or a number.
-}
notificationLine : Locale -> String -> String -> String
notificationLine l kind body =
    case kind of
        "assigned" ->
            p l (body ++ " tildelte deg en sak") (body ++ " assigned a ticket to you")

        "customerReply" ->
            p l "Kunden har svart" "The customer replied"

        "slaBreached" ->
            if body == "firstResponse" then
                p l "Fristen for første svar er brutt" "First response time breached"

            else
                p l "Løsningsfristen er brutt" "Resolution time breached"

        "badRating" ->
            p l ("Dårlig vurdering: " ++ body ++ " av 5") ("Bad rating: " ++ body ++ " of 5")

        "unassigned" ->
            -- Deactivated, another role or out of the queue: what they have in common is true of all.
            p l (body ++ " kan ikke lenger jobbe med saken, som er tilbake i køen") (body ++ " can no longer work on the ticket, which is back in the queue")

        "automation" ->
            p l ("Automatisering: " ++ body) ("Automation: " ++ body)

        "reviewRequested" ->
            p l "En artikkel venter på din vurdering" "An article waits for your review"

        "articlePublished" ->
            p l "Artikkelen din er publisert" "Your article was published"

        "articleReturned" ->
            p l "Artikkelen din må endres" "Your article needs changes"

        _ ->
            p l "Nytt varsel" "New notification"


demoNewTicket : Locale -> String
demoNewTicket l =
    p l "Simuler ny sak" "Simulate new ticket"


demoCsat : Locale -> String
demoCsat l =
    p l "Simuler kundevurdering" "Simulate a customer rating"


demoTicketMade : Locale -> String
demoTicketMade l =
    p l "En ny sak kom inn fra en kunde (simulert)." "A new ticket arrived from a customer (simulated)."


demoRated : Locale -> Int -> String
demoRated l score =
    p l ("Kunden ga " ++ String.fromInt score ++ " av 5 (simulert).") ("The customer gave " ++ String.fromInt score ++ " of 5 (simulated).")
