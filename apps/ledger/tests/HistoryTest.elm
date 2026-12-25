module HistoryTest exposing (suite)

import Expect
import Klar.Date as Date
import Klar.Settings as Settings
import Ledger.History as History
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Ledger.History"
        [ test "ledger-f2-1: a document dated with a plain day is an event of that day" <|
            \_ ->
                History.onDay "2026-12-25" Date.toIso
                    |> Maybe.map (List.singleton >> History.newestFirst Settings.default)
                    |> Expect.equal (Just [ "2026-12-25" ])
        , test "days and moments stand newest first, the documents of a day before its changes" <|
            \_ ->
                [ History.moment (at "2026-12-24T08:00:00Z") "early on the 24th"
                , History.moment (at "2026-12-24T15:00:00Z") "late on the 24th"
                , History.moment (at "2026-12-26T00:00:00Z") "the 26th"
                ]
                    ++ List.filterMap (\( day, name ) -> History.onDay day (always name))
                        [ ( "2026-12-23", "document of the 23rd" ), ( "2026-12-24", "document of the 24th" ), ( "2026-12-25", "document of the 25th" ) ]
                    |> History.newestFirst Settings.default
                    |> Expect.equal [ "the 26th", "document of the 25th", "document of the 24th", "late on the 24th", "early on the 24th", "document of the 23rd" ]
        , test "a text that is not a day is no event" <|
            \_ -> History.onDay "2026-12" (always ()) |> Expect.equal Nothing
        ]


at : String -> Time.Posix
at iso =
    Date.posixFromIso iso |> Maybe.withDefault (Time.millisToPosix 0)
