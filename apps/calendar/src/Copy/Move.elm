module Copy.Move exposing (all, changed, following, guests, move, moved, notMoved, notUndone, question, repeating, this, undone, which)

{-| The texts of a move on the calendar or the rooms board, in English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    Locale.pick l { en = en, nb = nb }


quoted : String -> String
quoted title =
    "\"" ++ title ++ "\""


moved : Locale -> String -> String
moved l title =
    quoted title ++ t l " was moved." " ble flyttet."


changed : Locale -> String -> String
changed l title =
    quoted title ++ t l " was changed." " ble endret."


undone : Locale -> String -> String
undone l title =
    t l "The change of " "Endringen av " ++ quoted title ++ t l " was undone." " ble angret."


notUndone : Locale -> String -> String
notUndone l why =
    t l "The change could not be undone: " "Endringen kunne ikke angres: " ++ why


notMoved : Locale -> String -> String
notMoved l why =
    t l "The event could not be moved: " "Hendelsen kunne ikke flyttes: " ++ why


guests : Locale -> Int -> String
guests l n =
    if n == 1 then
        t l "1 guest will be asked to reply again." "1 gjest blir bedt om å svare på nytt."

    else
        String.fromInt n ++ t l " guests will be asked to reply again." " gjester blir bedt om å svare på nytt."


which : Locale -> String
which l =
    t l "Which events?" "Hvilke hendelser?"


this : Locale -> String
this l =
    t l "This event" "Denne hendelsen"


following : Locale -> String
following l =
    t l "This and following events" "Denne og de følgende"


all : Locale -> String
all l =
    t l "All events" "Alle hendelser"


move : Locale -> String
move l =
    t l "Move" "Flytt"


repeating : Locale -> String
repeating l =
    t l "Change a repeating event" "Endre en gjentatt hendelse"


question : Locale -> String
question l =
    t l "Move the event?" "Flytte hendelsen?"
