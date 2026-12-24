module Copy.Feeds exposing
    ( add
    , address
    , addressHelp
    , addressLost
    , busy
    , detail
    , full
    , help
    , listLabel
    , made
    , name
    , nameHelp
    , neverRead
    , none
    , readAt
    , remove
    , removeAsk
    , removeConfirm
    , removeTitle
    , removed
    , title
    )

{-| The texts of a calendar's addresses for other programs (E6), in English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    Locale.pick l { en = en, nb = nb }


title : Locale -> String
title =
    t "Subscribe from other programs" "Abonner fra andre programmer"


help : Locale -> String
help =
    t "An address that Outlook, Google Calendar or a phone reads this calendar by. Whoever has the address can read it, so make one for each program and take it away when it is no longer used. Private events only show that you are taken."
        "En adresse som Outlook, Google Kalender eller en telefon leser kalenderen med. Alle som har adressen, kan lese den, så lag én for hvert program og fjern den når den ikke brukes lenger. Private hendelser viser bare at du er opptatt."


none : Locale -> String
none =
    t "No program reads this calendar." "Ingen programmer leser denne kalenderen."


listLabel : Locale -> String
listLabel =
    t "Addresses" "Adresser"


name : Locale -> String
name =
    t "Program" "Program"


nameHelp : Locale -> String
nameHelp =
    t "So that you know it again, such as Phone" "Så du kjenner det igjen, for eksempel Telefon"


detail : Locale -> String
detail =
    t "What it reads" "Hva det leser"


full : Locale -> String
full =
    t "Titles and places" "Titler og steder"


busy : Locale -> String
busy =
    t "Only busy times" "Bare opptatte tider"


add : Locale -> String
add =
    t "Make address" "Lag adresse"


made : String -> Locale -> String
made program =
    t ("The address for " ++ program ++ " is ready") ("Adressen til " ++ program ++ " er klar")


address : Locale -> String
address =
    t "Address" "Adresse"


addressHelp : Locale -> String
addressHelp =
    t "Copy it now: it is shown only this once." "Kopier den nå: den vises bare denne ene gangen."


addressLost : Locale -> String
addressLost =
    t "The address was made, but the answer was lost on the way. Take it away and make a new one."
        "Adressen ble laget, men svaret gikk tapt på veien. Fjern den og lag en ny."


neverRead : Locale -> String
neverRead =
    t "Not read yet" "Ikke lest ennå"


readAt : String -> Locale -> String
readAt when =
    t ("Last read " ++ when) ("Sist lest " ++ when)


remove : String -> Locale -> String
remove program =
    t ("Take away " ++ program) ("Fjern " ++ program)


removeTitle : String -> Locale -> String
removeTitle program =
    t ("Take away the address for " ++ program ++ "?") ("Fjerne adressen til " ++ program ++ "?")


removeAsk : Locale -> String
removeAsk =
    t "The program stops reading the calendar at once. The address cannot be used again." "Programmet slutter å lese kalenderen med en gang. Adressen kan ikke brukes igjen."


removeConfirm : Locale -> String
removeConfirm =
    t "Take away" "Fjern"


removed : String -> Locale -> String
removed program =
    t (program ++ " no longer reads the calendar.") (program ++ " leser ikke kalenderen lenger.")
