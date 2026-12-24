module Copy.Tail exposing (back, columnCount, columnFirst, columnLast, columnPattern, columnSample, columnServices, emptyFiltered, failed, follow, followHint, group, kept, levels, lines, linesMode, noFilter, patternsAria, patternsMode, pause, resume, showAs, subtitle, waiting, waitingFor)

{-| The words of the live tail and of the patterns in the log explorer (slice X9).
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


group : Locale -> String
group l =
    pick l "Live tail" "Direktevisning"


subtitle : Locale -> String
subtitle l =
    pick l "New lines as they are written, the newest at the bottom." "Nye linjer etter hvert som de skrives, den nyeste nederst."


back : Locale -> String
back l =
    pick l "Back to explorer" "Tilbake til utforskeren"


pause : Locale -> String
pause l =
    pick l "Pause" "Pause"


resume : Locale -> String
resume l =
    pick l "Resume" "Fortsett"


waiting : Locale -> Int -> String
waiting l n =
    if n == 1 then
        pick l "1 line is waiting" "1 linje venter"

    else
        pick l (Format.int l n ++ " lines are waiting") (Format.int l n ++ " linjer venter")


follow : Locale -> String
follow l =
    pick l "Follow the newest line" "Følg den nyeste linjen"


followHint : Locale -> String
followHint l =
    pick l "Scrolls to the bottom when lines arrive." "Ruller til bunnen når det kommer linjer."


levels : Locale -> String
levels l =
    pick l "Show levels" "Vis nivåer"


lines : Locale -> String
lines l =
    pick l "Live lines" "Direkte linjer"


kept : Locale -> Int -> String
kept l n =
    pick l (Format.int l n ++ " lines on the page, the newest 500 are kept") (Format.int l n ++ " linjer på siden, de nyeste 500 beholdes")


noFilter : Locale -> String
noFilter l =
    pick l "All lines, no filter" "Alle linjer, ingen filter"


waitingFor : Locale -> String
waitingFor l =
    pick l "Waiting for the first line ..." "Venter på den første linjen ..."


emptyFiltered : Locale -> String
emptyFiltered l =
    pick l "None of the lines has a level you show." "Ingen av linjene har et nivå du viser."


failed : Locale -> String
failed l =
    pick l "New lines cannot be read right now. Trying again." "Nye linjer kan ikke leses akkurat nå. Prøver igjen."


showAs : Locale -> String
showAs l =
    pick l "Show" "Vis"


linesMode : Locale -> String
linesMode l =
    pick l "Lines" "Linjer"


patternsMode : Locale -> String
patternsMode l =
    pick l "Patterns" "Mønstre"


patternsAria : Locale -> String
patternsAria l =
    pick l "Patterns, most common first" "Mønstre, de vanligste først"


columnPattern : Locale -> String
columnPattern l =
    pick l "Pattern" "Mønster"


columnCount : Locale -> String
columnCount l =
    pick l "Lines" "Linjer"


columnSample : Locale -> String
columnSample l =
    pick l "Newest example" "Nyeste eksempel"


columnServices : Locale -> String
columnServices l =
    pick l "Services" "Tjenester"


columnFirst : Locale -> String
columnFirst l =
    pick l "First seen" "Først sett"


columnLast : Locale -> String
columnLast l =
    pick l "Last seen" "Sist sett"
