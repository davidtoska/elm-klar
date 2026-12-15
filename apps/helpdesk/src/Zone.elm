module Zone exposing (Era, custom, decoder)

{-| The desk's display zone, built from the session's `zone`: `{ name, defaultOffset,
eras }` with the eras newest first and every number in minutes. One zone for every viewer,
so due times and business hours read the same everywhere and across daylight-saving changes.
-}

import Json.Decode as D exposing (Decoder)
import Time


type alias Era =
    { startMinutes : Int, offset : Int }


{-| `Time.customZone` applies an era from the minute after its start, so each era starts
one minute earlier here: the minute of the change itself already has the new offset.
-}
custom : Int -> List Era -> Time.Zone
custom defaultOffset eras =
    Time.customZone defaultOffset (List.map (\era -> { start = era.startMinutes - 1, offset = era.offset }) eras)


decoder : Decoder Time.Zone
decoder =
    D.map2 custom
        (D.field "defaultOffset" D.int)
        (D.field "eras" (D.list (D.map2 Era (D.field "startMinutes" D.int) (D.field "offset" D.int))))
