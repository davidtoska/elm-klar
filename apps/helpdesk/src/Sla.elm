module Sla exposing (Chip, Sla, chip, countdown, decoder, elapsedSince, paused, resumes)

{-| The SLA of a ticket as the server answers it (`sla` on every ticket) and the pure
functions that turn it into the text and tone of the chip. Nothing here draws.
-}

import Json.Decode as D exposing (Decoder)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Theme as Theme exposing (Tone)
import Time


{-| `state` is ok, atRisk, breached, paused, met or missed. `clock` names the running (or
last) clock: firstResponse, nextResponse or resolution. `remainingMinutes` are business
minutes at the moment of the answer, negative when late. `dueAt` is null while no clock runs.
`resumesAt` is when a running clock moves again, while the desk is closed.
-}
type alias Sla =
    { state : String
    , clock : String
    , dueAt : Maybe Time.Posix
    , remainingMinutes : Int
    , running : Bool
    , planName : String
    , calendarName : String
    , asOf : Time.Posix
    , resumesAt : Maybe Time.Posix
    }


type alias Chip =
    { tone : Tone, text : String }


decoder : Decoder Sla
decoder =
    D.map8 (\state clock dueAt remaining running planName calendarName asOf -> Sla state clock dueAt remaining running planName calendarName asOf)
        (D.field "state" D.string)
        (D.field "clock" D.string)
        (D.field "dueAt" (D.nullable (D.map Time.millisToPosix D.int)))
        (D.field "remainingMinutes" D.int)
        (D.field "running" D.bool)
        (D.field "planName" D.string)
        (D.field "calendarName" D.string)
        (D.field "asOf" (D.map Time.millisToPosix D.int))
        |> D.andThen (\make -> D.map make (D.field "resumesAt" (D.nullable (D.map Time.millisToPosix D.int))))


{-| Minutes between the server's answer and the browser's clock now. Outside 0 to 120 the
two clocks disagree (a demo server runs under `--clock`), so nothing is counted: the
live refresh brings a new answer within the hour anyway. Outside business hours no
business minute passes either.
-}
elapsedSince : Maybe Time.Posix -> Sla -> Int
elapsedSince now sla =
    case now of
        Just at ->
            let
                minutes =
                    (Time.posixToMillis at - Time.posixToMillis sla.asOf) // 60000
            in
            if minutes < 0 || minutes > 120 || sla.resumesAt /= Nothing then
                0

            else
                minutes

        Nothing ->
            0


paused : Sla -> Bool
paused sla =
    sla.state == "paused"


{-| The minutes left after `elapsed` minutes since the answer: the clock counts down only
while it runs, so a paused or stopped clock keeps its number.
-}
countdown : Int -> Sla -> Int
countdown elapsed sla =
    if sla.running then
        sla.remainingMinutes - max 0 elapsed

    else
        sla.remainingMinutes


{-| True when the clock waits for the customer and has a due time to come back to.
-}
resumes : Sla -> Bool
resumes sla =
    paused sla && not sla.running


{-| The chip: always words, never colour alone. `elapsed` is the minutes since the answer.
-}
chip : Locale -> Int -> Sla -> Chip
chip l elapsed sla =
    let
        left =
            countdown elapsed sla

        span minutes =
            Format.duration l (abs minutes * 60000)
    in
    case sla.state of
        "paused" ->
            { tone = Theme.Neutral, text = Locale.pick l { nb = "Pauset: venter på kunden", en = "Paused: waiting on customer" } }

        "met" ->
            { tone = Theme.Success, text = Locale.pick l { nb = "Overholdt", en = "Met" } }

        "missed" ->
            { tone = Theme.Danger, text = Locale.pick l { nb = "Ikke overholdt", en = "Missed" } }

        "breached" ->
            { tone = Theme.Danger
            , text =
                if left < 0 then
                    Locale.pick l { nb = "Brutt for " ++ span left ++ " siden", en = "Breached " ++ span left ++ " ago" }

                else
                    Locale.pick l { nb = "Brutt", en = "Breached" }
            }

        "atRisk" ->
            { tone = Theme.Warning, text = leftText l (span left) left "I faresonen" "At risk" }

        _ ->
            { tone = Theme.Neutral, text = leftText l (span left) left "I rute" "On track" }


leftText : Locale -> String -> Int -> String -> String -> String
leftText l span left nb en =
    if left > 0 then
        Locale.pick l { nb = span ++ " igjen", en = span ++ " left" }

    else
        Locale.pick l { nb = nb, en = en }
