module Zone exposing (Data, Era, decoder, toZone)

{-| The organisation's time zone as the session answer gives it: the offset before the
first change and the changes of the clock (UTC minutes since the epoch, offset in minutes,
newest first), turned into a `Time.Zone`.
-}

import Json.Decode as D
import Time


type alias Era =
    { start : Int, offset : Int }


type alias Data =
    { name : String, default : Int, eras : List Era }


decoder : D.Decoder Data
decoder =
    D.map3 Data
        (D.field "name" D.string)
        (D.field "default" D.int)
        (D.field "offsets" (D.list (D.map2 Era (D.field "start" D.int) (D.field "offset" D.int))))


{-| `Time.customZone` applies an era from the minute after its start, so the server's start
(the first minute of the new offset) is passed as one minute earlier.
-}
toZone : Data -> Time.Zone
toZone data =
    Time.customZone data.default (List.map (\era -> { era | start = era.start - 1 }) data.eras)
