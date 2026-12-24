module Copy.Away exposing
    ( add
    , close
    , days
    , declined
    , empty
    , ended
    , help
    , menuItem
    , needDays
    , newDays
    , note
    , noteHint
    , planned
    , remove
    , removeHelp
    , saved
    , title
    )

{-| The texts of the out-of-office dialog, in English and Norwegian (N15b).
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    if l == Locale.nb then
        nb

    else
        en


menuItem : Locale -> String
menuItem l =
    t l "Out of office…" "Fravær…"


title : Locale -> String
title l =
    t l "Out of office" "Fravær"


help : Locale -> String
help l =
    t l
        "Meetings that fall wholly on these days are declined for you, with your note, now and when new invitations arrive."
        "Møter som i sin helhet faller på disse dagene, blir avslått for deg med notatet ditt, både nå og når det kommer nye invitasjoner."


planned : Locale -> String
planned l =
    t l "Your days away" "Dagene du er borte"


empty : Locale -> String
empty l =
    t l "No days away are set." "Ingen fraværsdager er satt."


newDays : Locale -> String
newDays l =
    t l "New days away" "Nytt fravær"


days : Locale -> String
days l =
    t l "First and last day" "Første og siste dag"


needDays : Locale -> String
needDays l =
    t l "Choose the first and the last day." "Velg første og siste dag."


note : Locale -> String
note l =
    t l "Note to those who invite you" "Notat til dem som inviterer deg"


noteHint : Locale -> String
noteHint l =
    t l "For example when you are back." "For eksempel når du er tilbake."


add : Locale -> String
add l =
    t l "Set out of office" "Sett fravær"


close : Locale -> String
close l =
    t l "Close" "Lukk"


remove : Locale -> String -> String
remove l when =
    t l "Remove " "Fjern " ++ when


removeHelp : Locale -> String
removeHelp l =
    t l
        "Replies already sent stay when you remove days. Change them under Invitations."
        "Svar som er sendt, blir stående når du fjerner dager. Endre dem under Invitasjoner."


saved : Locale -> String
saved l =
    t l "You are out of office on those days." "Fraværet er satt."


ended : Locale -> String
ended l =
    t l "The days away are removed. Replies already sent stay." "Fraværet er fjernet. Svar som er sendt, blir stående."


declined : Locale -> Int -> String
declined l n =
    case n of
        0 ->
            saved l

        1 ->
            saved l ++ t l " One meeting was declined." " Ett møte ble avslått."

        _ ->
            saved l ++ " " ++ String.fromInt n ++ t l " meetings were declined." " møter ble avslått."
