module Copy.Schedule exposing (firstOf, freeOf, goToEvents, guestHint, heading, localTime, pageTitle, savedWith, statusName, unknown, you)

{-| The words of the availability list, English and Norwegian.
-}

import Api.Schedule exposing (Status(..))
import Klar.Locale as Locale exposing (Locale)


guestHint : Locale -> String
guestHint l =
    Locale.pick l
        { en = "Search a person by name or address, or a whole team or department; an outside address is added as typed."
        , nb = "Søk etter en person på navn eller adresse, eller et helt team eller en avdeling; en ekstern adresse legges til som den er skrevet."
        }


goToEvents : Locale -> String
goToEvents l =
    Locale.pick l { en = "Go to the events", nb = "Gå til hendelsene" }


{-| The heading of the full editor, of a new event or one that exists.
-}
pageTitle : Locale -> Bool -> String
pageTitle l new =
    if new then
        Locale.pick l { en = "New event", nb = "Ny hendelse" }

    else
        Locale.pick l { en = "Edit event", nb = "Rediger hendelse" }


{-| Before the warnings of a save: the event is there, and the next Save changes it.
-}
savedWith : Locale -> String
savedWith l =
    Locale.pick l { en = "The event is saved, and the guests have been told.", nb = "Hendelsen er lagret, og gjestene har fått beskjed." }


heading : Locale -> String
heading l =
    Locale.pick l { en = "Availability", nb = "Tilgjengelighet" }


freeOf : Locale -> Int -> Int -> String
freeOf l free all =
    Locale.pick l
        { en = String.fromInt free ++ " of " ++ String.fromInt all ++ " free"
        , nb = String.fromInt free ++ " av " ++ String.fromInt all ++ " ledige"
        }


unknown : Locale -> Int -> String
unknown l count =
    Locale.pick l
        { en = String.fromInt count ++ " without a calendar"
        , nb = String.fromInt count ++ " uten kalender"
        }


firstOf : Locale -> Int -> Int -> String
firstOf l shown all =
    Locale.pick l
        { en = "The first " ++ String.fromInt shown ++ " of " ++ String.fromInt all ++ " people"
        , nb = "De første " ++ String.fromInt shown ++ " av " ++ String.fromInt all ++ " personer"
        }


you : Locale -> String -> String
you l name =
    Locale.pick l { en = name ++ " (you)", nb = name ++ " (deg)" }


localTime : Locale -> { from : String, to : String, place : String } -> String
localTime l t =
    Locale.pick l
        { en = t.from ++ " – " ++ t.to ++ " in " ++ t.place
        , nb = t.from ++ " – " ++ t.to ++ " i " ++ t.place
        }


statusName : Locale -> Status -> String
statusName l status =
    Locale.pick l
        (case status of
            Free ->
                { en = "Free", nb = "Ledig" }

            Busy ->
                { en = "Busy", nb = "Opptatt" }

            Tentative ->
                { en = "Maybe busy", nb = "Kanskje opptatt" }

            OutOfOffice ->
                { en = "Out of office", nb = "Ikke på jobb" }

            Focus ->
                { en = "Focus time", nb = "Fokustid" }

            Holiday ->
                { en = "Public holiday", nb = "Helligdag" }

            OutsideHours ->
                { en = "Outside working hours", nb = "Utenfor arbeidstid" }

            NoCalendar ->
                { en = "No calendar", nb = "Ingen kalender" }
        )
