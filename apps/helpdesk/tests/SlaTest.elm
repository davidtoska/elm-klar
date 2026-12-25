module SlaTest exposing (suite)

import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Theme as Theme
import Sla exposing (Sla)
import Test exposing (Test, describe, test)
import Time


sla : String -> Int -> Bool -> Sla
sla state remaining running =
    { state = state, clock = "resolution", dueAt = Nothing, remainingMinutes = remaining, running = running, planName = "Standard", calendarName = "Norway", asOf = Time.millisToPosix 1000000, resumesAt = Nothing, pausedMinutes = 0 }


text : Sla -> String
text =
    Sla.chip Locale.en 0 >> .text >> plain


{-| The library writes durations with a no-break space.
-}
plain : String -> String
plain =
    String.replace "\u{00A0}" " " >> String.replace "\u{202F}" " "


suite : Test
suite =
    describe "Sla"
        [ test "a running clock says how long is left" <|
            \_ -> text (sla "ok" 42 True) |> Expect.equal "42 min working time left"
        , test "at risk keeps the time left and the warning tone" <|
            \_ ->
                Sla.chip Locale.en 0 (sla "atRisk" 10 True)
                    |> (\c -> ( c.tone, plain c.text ))
                    |> Expect.equal ( Theme.Warning, "10 min working time left" )
        , test "breached says by how much working time" <|
            \_ -> text (sla "breached" -180 True) |> Expect.equal "Breached by 3 h working time"
        , test "a long span stays in hours, because a working day is not 24 of them" <|
            \_ -> text (sla "breached" (-82 * 60 - 5) True) |> Expect.equal "Breached by 82 h working time"
        , test "the Norwegian chip says arbeidstid" <|
            \_ -> Sla.chip Locale.nb 0 (sla "breached" -180 True) |> .text |> plain |> Expect.equal "Brutt med 3 t arbeidstid"
        , test "paused says whom the desk waits on" <|
            \_ -> text (sla "paused" 300 False) |> Expect.equal "Paused: waiting on customer"
        , test "met and missed are words" <|
            \_ -> [ text (sla "met" 0 False), text (sla "missed" -5 False) ] |> Expect.equal [ "Met", "Missed" ]
        , test "the text is Norwegian in Norwegian" <|
            \_ -> Sla.chip Locale.nb 0 (sla "paused" 300 False) |> .text |> Expect.equal "Pauset: venter på kunden"
        , test "the countdown moves only while the clock runs" <|
            \_ -> ( Sla.countdown 10 (sla "ok" 42 True), Sla.countdown 10 (sla "paused" 42 False) ) |> Expect.equal ( 32, 42 )
        , test "an elapsed time below zero does not add time" <|
            \_ -> Sla.countdown -5 (sla "ok" 42 True) |> Expect.equal 42
        , test "a paused chip is never colour only: it has a tone and words" <|
            \_ ->
                let
                    chip =
                        Sla.chip Locale.en 0 (sla "paused" 300 False)
                in
                Expect.all [ \c -> Expect.equal Theme.Neutral c.tone, \c -> Expect.equal False (String.isEmpty c.text) ] chip
        , test "the decoder reads the whole sla object, with a null due time" <|
            \_ ->
                D.decodeString Sla.decoder """{"state":"paused","clock":"resolution","dueAt":null,"remainingMinutes":120,"running":false,"planName":"Standard","calendarName":"Norway","asOf":1000000,"resumesAt":null,"pausedMinutes":0}"""
                    |> Expect.equal (Ok { state = "paused", clock = "resolution", dueAt = Nothing, remainingMinutes = 120, running = False, planName = "Standard", calendarName = "Norway", asOf = Time.millisToPosix 1000000, resumesAt = Nothing, pausedMinutes = 0 })
        , test "elapsed minutes count from the answer and ignore a clock that disagrees" <|
            \_ ->
                let
                    at minutes =
                        Just (Time.millisToPosix (1000000 + minutes * 60000))
                in
                [ Sla.elapsedSince (at 7) (sla "ok" 42 True)
                , Sla.elapsedSince (at -3) (sla "ok" 42 True)
                , Sla.elapsedSince (at 5000) (sla "ok" 42 True)
                , Sla.elapsedSince Nothing (sla "ok" 42 True)
                ]
                    |> Expect.equal [ 7, 0, 0, 0 ]
        ]
