module Copy.Live exposing (live, notifications, pause, paused, resume, unread)

{-| The words of the live mark and the bell (H21).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


live : Locale -> String
live locale =
    pick locale "Live" "Direkte"


paused : Locale -> String
paused locale =
    pick locale "Paused" "På pause"


pause : Locale -> String
pause locale =
    pick locale "Live: pause the updates" "Direkte: sett oppdateringene på pause"


resume : Locale -> String
resume locale =
    pick locale "Paused: resume the updates" "På pause: fortsett oppdateringene"


notifications : Locale -> String
notifications locale =
    pick locale "Notifications" "Varsler"


unread : Locale -> Int -> String
unread locale n =
    String.fromInt n ++ pick locale " unread" " uleste"
