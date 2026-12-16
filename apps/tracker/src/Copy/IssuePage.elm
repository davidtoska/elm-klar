module Copy.IssuePage exposing
    ( archivedBanner
    , blockedAlert
    , conflictBody
    , conflictTitle
    , crumbsLabel
    , descriptionEdit
    , details
    , historyLabel
    , keepMine
    , machineLabel
    , mine
    , moved
    , needs
    , notSaved
    , stopWatching
    , takeTheirs
    , theirs
    , titleLabel
    , undo
    , undoFailed
    , undoLabel
    , unestimated
    , watch
    , watchers
    )

{-| The texts of the issue page that are not shared with other pages.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


watch : Locale -> String
watch l =
    pick l "Watch" "Følg"


stopWatching : Locale -> String
stopWatching l =
    pick l "Stop watching" "Slutt å følge"


watchers : Locale -> String
watchers l =
    pick l "Watchers" "Følgere"


undo : Locale -> String
undo l =
    pick l "Undo" "Angre"


undoLabel : Locale -> String
undoLabel l =
    pick l "Undo the last change" "Angre siste endring"


undoFailed : Locale -> String
undoFailed l =
    pick l "That change can no longer be undone." "Den endringen kan ikke lenger angres."


moved : Locale -> String -> String
moved l name =
    pick l ("Moved to " ++ name) ("Flyttet til " ++ name)


details : Locale -> String
details l =
    pick l "Details" "Detaljer"


titleLabel : Locale -> String
titleLabel l =
    pick l "Title" "Tittel"


crumbsLabel : Locale -> String
crumbsLabel l =
    pick l "Where this issue sits" "Hvor saken ligger"


historyLabel : Locale -> String
historyLabel l =
    pick l "History of the issue" "Historikk for saken"


machineLabel : Locale -> String
machineLabel l =
    pick l "Where the issue can go next" "Hvor saken kan gå videre"


descriptionEdit : Locale -> String
descriptionEdit l =
    pick l "Edit the description" "Rediger beskrivelsen"


needs : Locale -> String -> String
needs l permission =
    pick l ("Needs " ++ permission) ("Krever " ++ permission)


notSaved : Locale -> String -> String
notSaved l message =
    pick l ("Not saved: " ++ message) ("Ikke lagret: " ++ message)


blockedAlert : Locale -> String
blockedAlert l =
    pick l "This issue is blocked by another issue that is still open." "Denne saken er blokkert av en annen sak som fortsatt er åpen."


archivedBanner : Locale -> String
archivedBanner l =
    pick l "This project is archived. The issue can be read, not changed." "Dette prosjektet er arkivert. Saken kan leses, ikke endres."


conflictTitle : Locale -> String -> String
conflictTitle l field =
    pick l ("Someone else changed " ++ field) ("Noen andre endret " ++ field)


conflictBody : Locale -> String
conflictBody l =
    pick l "Their version is already saved. Keep yours to replace it, or take theirs." "Deres versjon er allerede lagret. Behold din for å erstatte den, eller ta deres."


keepMine : Locale -> String
keepMine l =
    pick l "Keep mine" "Behold min"


takeTheirs : Locale -> String
takeTheirs l =
    pick l "Take theirs" "Ta deres"


mine : Locale -> String
mine l =
    pick l "Mine" "Min"


theirs : Locale -> String
theirs l =
    pick l "Theirs" "Deres"


unestimated : Locale -> String
unestimated l =
    pick l "Not estimated" "Ikke estimert"
