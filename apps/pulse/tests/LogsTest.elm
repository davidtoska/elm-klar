module LogsTest exposing (suite)

import Api.Logs as Logs
import Copy.Logs as Copy
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Settings as Settings
import Route
import Test exposing (Test, describe, test)
import Time
import Ui
import Url


suite : Test
suite =
    describe "Logs"
        [ test "a range is rounded outwards to five-minute marks" <|
            \_ ->
                Expect.equal { since = 600000, until = 1200000 }
                    (Logs.roundWindow { since = 600001, until = 900001 + 299999 })
        , test "a range already on the marks stays" <|
            \_ ->
                Expect.equal { since = 3600000, until = 7200000 } (Logs.roundWindow { since = 3600000, until = 7200000 })
        , test "the clock shows hours, minutes, seconds and milliseconds" <|
            \_ ->
                Expect.equal "01:02:03.045" (Ui.clock Settings.default (Time.millisToPosix (3600000 + 120000 + 3000 + 45)))
        , test "a capped answer has no total and says how many lines were searched" <|
            \_ ->
                case D.decodeString Logs.linesDecoder "{\"items\":[],\"total\":null,\"capped\":true,\"scanned\":250000}" of
                    Ok lines ->
                        Expect.equal ( True, 250000, Nothing )
                            ( lines.capped, lines.scanned, lines.answer.total )

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "the capped alert names the newest 250 000 lines" <|
            \_ ->
                Expect.equal True
                    (String.contains "Searched the newest 250 000 lines" (Copy.cappedAlert Locale.en 250000))
        , test "the logs address needs logs.read" <|
            \_ ->
                Expect.equal ( Just Route.Logs, Just "logs.read" )
                    ( Url.fromString "http://pulse.test/logs?range=6h" |> Maybe.map Route.parse
                    , Route.permission Route.Logs
                    )
        ]
