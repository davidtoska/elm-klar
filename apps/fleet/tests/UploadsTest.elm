module UploadsTest exposing (suite)

import Api exposing (Failure)
import Copy.Exceptions as Words
import Dict
import Expect
import Klar.Locale as Locale
import Page.MyStop.Uploads as Uploads exposing (Phase(..))
import Test exposing (Test, describe, test)


failure : String -> Failure
failure code =
    { status = 0, code = code, message = "", fields = Dict.empty }


suite : Test
suite =
    describe "What an action leaves behind"
        [ test "a recording would lose the files on their way and those that failed" <|
            \_ ->
                Uploads.unstored
                    [ { name = "waiting", phase = Waiting }
                    , { name = "sending", phase = Sending 7 }
                    , { name = "failed", phase = Broken (failure "network") }
                    , { name = "cancelled", phase = Dropped }
                    , { name = "there already", phase = Broken (failure "duplicateFile") }
                    ]
                    |> List.map .name
                    |> Expect.equal [ "waiting", "sending", "failed" ]
        , test "acknowledging all says how many were left, and why" <|
            \_ ->
                Words.ackAllDone Locale.en { done = 5, high = 1, gone = 0 }
                    |> Expect.equal "5 acknowledged, 1 skipped (high severity)"
        , test "each reason has its own number" <|
            \_ ->
                Words.ackAllDone Locale.nb { done = 2, high = 1, gone = 3 }
                    |> Expect.equal "2 kvittert, 1 hoppet over (høy alvorlighet), 3 hoppet over (ikke lenger åpne)"
        ]
