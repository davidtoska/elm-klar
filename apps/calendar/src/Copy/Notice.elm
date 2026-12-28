module Copy.Notice exposing
    ( center
    , live
    , liveHelp
    , notChanged
    , open
    , paused
    , reminderTitle
    , reminderWhen
    , sentence
    )

{-| The sentences of the notifications, built from their code and data, in English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    if l == Locale.nb then
        nb

    else
        en


center : Locale -> String
center l =
    t l "Notifications" "Varsler"


live : Locale -> String
live l =
    t l "Live" "Direkte"


paused : Locale -> String
paused l =
    t l "Paused" "Pauset"


liveHelp : Locale -> String
liveHelp l =
    t l
        "The pages follow what others do. Press to stop."
        "Sidene følger med på det andre gjør. Trykk for å stoppe."


{-| The title of a mark that failed. When its answer was `lost`, it may have gone through.
-}
notChanged : Locale -> Bool -> String
notChanged l lost =
    if lost then
        t l "It is not certain that the notifications were changed" "Det er ikke sikkert at varslene ble endret"

    else
        t l "The notifications were not changed" "Varslene ble ikke endret"


open : Locale -> String
open l =
    t l "Open" "Åpne"


reminderTitle : Locale -> String -> String
reminderTitle l title =
    t l "Soon: " "Snart: " ++ title


{-| "Starts at 10:00 · Oslo office"
-}
reminderWhen : Locale -> { time : String, place : String } -> String
reminderWhen l when =
    t l "Starts at " "Starter kl. "
        ++ when.time
        ++ (if when.place == "" then
                "."

            else
                " · " ++ when.place
           )


{-| What happened, for a code the server may send. `message` is the server's own English sentence, for a
code this page does not know (the sharing of a calendar).
-}
sentence : Locale -> { code : String, by : String, response : String, note : String, room : String, title : String, message : String } -> String
sentence l n =
    let
        noted text =
            if n.note == "" then
                text ++ "."

            else
                text ++ ": " ++ n.note

        room =
            if n.room == "" then
                t l "the room" "rommet"

            else
                n.room
    in
    case n.code of
        "event.invited" ->
            noted (n.by ++ t l " invites you" " inviterer deg")

        "event.timeChanged" ->
            noted (n.by ++ t l " changed the time and asks again" " endret tidspunktet og spør på nytt")

        "event.cancelled" ->
            noted (n.by ++ t l " cancelled the meeting" " avlyste møtet")

        "event.transferred" ->
            noted (n.by ++ t l " organises this meeting now" " arrangerer dette møtet nå")

        "delegate.added" ->
            n.by ++ t l " made you their delegate: you keep their calendar and answer their invitations." " gjorde deg til sin stedfortreder: du passer på kalenderen og svarer på invitasjonene."

        "meetings.received" ->
            noted (n.by ++ t l " gave you the meetings of " " ga deg møtene til " ++ n.title)

        "event.replied" ->
            noted
                (n.by
                    ++ (case n.response of
                            "accepted" ->
                                t l " accepts" " takker ja"

                            "declined" ->
                                t l " declines" " takker nei"

                            _ ->
                                t l " answers maybe" " svarer kanskje"
                       )
                )

        "booking.created" ->
            n.by ++ t l " booked a time with you." " bestilte en tid hos deg."

        "booking.moved" ->
            n.by ++ t l " moved the time they booked." " flyttet tiden de bestilte."

        "booking.cancelled" ->
            n.by ++ t l " cancelled the time they booked." " avlyste tiden de bestilte."

        "event.reminder" ->
            t l "Starts soon." "Starter snart."

        "room.accepted" ->
            noted (n.by ++ t l " approved " " godkjente " ++ room)

        "room.declined" ->
            noted (n.by ++ t l " declined " " avslo " ++ room)

        "room.released" ->
            t l "Nobody checked in, so the room was given back: " "Ingen sjekket inn, så rommet ble frigitt: " ++ room ++ "."

        "room.lost" ->
            t l "The booking of the room was lost; choose another room." "Rombookingen falt bort; velg et annet rom."

        _ ->
            n.message
