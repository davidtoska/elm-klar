module Zone exposing
    ( decoder
    , fetch
    , offsetAt
    , posixToWall
    , wallToPosix
    )

{-| The time zone of the person with its changes of the clock, from
`api/zones/<name>`, as a `Time.customZone`. `Time.here` has one offset for the
whole year, so a week after the clock changes would be drawn an hour off.

Times in the calendar are "wall minutes" (the epoch day times 1440 plus the
minute of the day on the wall clock of the zone); the grid takes moments. These
functions go between the two.

-}

import Json.Decode as Decode exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Date as Date
import Klar.Remote exposing (Problem)
import Time
import Transport


{-| The answer of `api/zones/<name>`: the offset before the first era and the
eras, newest first, with `start` in minutes since the epoch.
-}
decoder : Decoder Time.Zone
decoder =
    Decode.map2 Time.customZone
        (Decode.field "default" Decode.int)
        (Decode.field "eras"
            (Decode.list
                -- The server's `start` is the first minute of the new offset; an era of
                -- `Time.customZone` applies from the minute after its `start`.
                (Decode.map2 (\start offset -> { start = start - 1, offset = offset })
                    (Decode.field "start" Decode.int)
                    (Decode.field "offset" Decode.int)
                )
            )
        )


{-| The zone of a name such as "Europe/Oslo". The URL is relative: the app is
also mounted under a prefix.
-}
fetch : String -> (Result Problem Time.Zone -> msg) -> Cmd msg
fetch name =
    Transport.send (KlarApi.get ("api/zones/" ++ String.join "/" (List.map percent (String.split "/" name))) decoder)


percent : String -> String
percent part =
    String.replace "%" "%25" part
        |> String.replace " " "%20"
        |> String.replace "?" "%3F"
        |> String.replace "#" "%23"


{-| The wall minute of a moment in a zone.
-}
posixToWall : Time.Zone -> Time.Posix -> Int
posixToWall zone posix =
    Date.toEpochDay (Date.fromPosix zone posix) * 1440 + Time.toHour zone posix * 60 + Time.toMinute zone posix


{-| The offset of a zone at a moment, in minutes.
-}
offsetAt : Time.Zone -> Time.Posix -> Int
offsetAt zone posix =
    posixToWall zone posix - minutesOf posix


minutesOf : Time.Posix -> Int
minutesOf posix =
    floor (toFloat (Time.posixToMillis posix) / 60000)


{-| The moment of a wall minute in a zone. A wall time the clock skips (the hour
of the spring change) is read with the offset before the change, so it lands an
hour later; a wall time that comes twice (autumn) is the first of the two.
-}
wallToPosix : Time.Zone -> Int -> Time.Posix
wallToPosix zone wall =
    let
        at minutes =
            Time.millisToPosix (minutes * 60000)

        firstGuess =
            wall - offsetAt zone (at wall)

        secondGuess =
            wall - offsetAt zone (at firstGuess)
    in
    if posixToWall zone (at secondGuess) == wall then
        if secondGuess /= firstGuess && posixToWall zone (at firstGuess) == wall then
            at (min firstGuess secondGuess)

        else
            at secondGuess

    else if posixToWall zone (at firstGuess) == wall then
        at firstGuess

    else
        -- In the gap: the offset before the change.
        at (wall - offsetAt zone (at (min firstGuess secondGuess - 60)))
