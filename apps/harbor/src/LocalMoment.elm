module LocalMoment exposing (Reading(..), read)

{-| What a time typed on the wall clock stands for in a zone. On the night the clock is put forward
an hour is missing, and on the night it is put back an hour comes twice: a form must refuse the one
and ask about the other, where `DateTimePicker.toPosix` picks an answer on its own.
-}

import Klar.DateTimePicker as DateTimePicker exposing (DateTime)
import Time


type Reading
    = Once Time.Posix
    | Twice Time.Posix Time.Posix
    | Never


read : Time.Zone -> DateTime -> Reading
read zone local =
    let
        moment =
            DateTimePicker.toPosix zone local

        later =
            Time.millisToPosix (Time.posixToMillis moment + 3600000)
    in
    if DateTimePicker.fromPosix zone moment /= local then
        Never

    else if DateTimePicker.fromPosix zone later == local then
        Twice moment later

    else
        Once moment
