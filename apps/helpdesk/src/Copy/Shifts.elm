module Copy.Shifts exposing (agent, cell, closed, covered, day, deleteTitle, deleted, edit, from, gaps, grid, hours, intro, new, nextDay, noOne, nobody, previousDay, remove, saved, shift, thisWeek, to, toHint, today, weekOf)

{-| The texts of the shift plan (X3).
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


intro : Locale -> Bool -> String
intro l canWrite =
    p l "Runddeling gir saken til en som er på vakt." "Round robin gives a ticket to somebody on shift."
        ++ (if canWrite then
                p l " Dra en vakt for å flytte den, eller åpne den for å endre den." " Drag a shift to move it, or open it to change it."

            else
                ""
           )


previousDay : Locale -> String
previousDay l =
    p l "Forrige dag" "Previous day"


nextDay : Locale -> String
nextDay l =
    p l "Neste dag" "Next day"


today : Locale -> String
today l =
    p l "I dag" "Today"


day : Locale -> String
day l =
    p l "Velg dag" "Choose a day"


new : Locale -> String
new l =
    p l "Ny vakt" "New shift"


edit : Locale -> String
edit l =
    p l "Endre vakt" "Change shift"


shift : Locale -> String
shift l =
    p l "Vakt" "Shift"


agent : Locale -> String
agent l =
    p l "Medarbeider" "Person"


from : Locale -> String
from l =
    p l "Fra" "From"


to : Locale -> String
to l =
    p l "Til" "To"


toHint : Locale -> String
toHint l =
    p l "Et klokkeslett før starten er neste dag." "A time before the start is the next day."


hours : Locale -> String
hours l =
    p l "Timer" "Hours"


thisWeek : Locale -> String
thisWeek l =
    p l "Denne uken" "This week"


weekOf : Locale -> String -> String -> String
weekOf l first last =
    p l ("Uken " ++ first ++ " til " ++ last) ("Week of " ++ first ++ " to " ++ last)


grid : Locale -> String -> String
grid l date =
    p l ("Vakter " ++ date) ("Shifts on " ++ date)


{-| The accessible name of a cell in the week: the person, the day and the shifts.
-}
cell : Locale -> String -> String -> List String -> String
cell l person date times =
    String.join ", "
        (person
            :: date
            :: (if List.isEmpty times then
                    [ p l "ingen vakt" "no shift" ]

                else
                    times
               )
        )


nobody : Locale -> String
nobody l =
    p l "Ingen har vakt denne dagen." "Nobody works this day."


noOne : Locale -> String
noOne l =
    p l "Køen har ingen aktive medlemmer." "The queue has no active members."


covered : Locale -> Int -> String
covered l n =
    if n == 1 then
        p l "1 person er på vakt, og hele åpningstiden er dekket." "1 person works, and all the opening hours are covered."

    else
        p l (String.fromInt n ++ " personer er på vakt, og hele åpningstiden er dekket.") (String.fromInt n ++ " people work, and all the opening hours are covered.")


closed : Locale -> String
closed l =
    p l "Kundeservice er stengt denne dagen." "The desk is closed this day."


gaps : Locale -> List String -> String
gaps l times =
    p l "Ingen er på vakt i åpningstiden: " "Opening hours with nobody on shift: " ++ String.join ", " times ++ "."


saved : Locale -> String
saved l =
    p l "Vakten er lagret." "Shift saved."


remove : Locale -> String
remove l =
    p l "Slett vakten" "Delete shift"


deleteTitle : Locale -> String -> String
deleteTitle l who =
    p l ("Slette vakten til " ++ who ++ "?") ("Delete the shift of " ++ who ++ "?")


deleted : Locale -> String
deleted l =
    p l "Vakten er slettet." "Shift deleted."
