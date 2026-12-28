module UploadsTest exposing (suite)

import Copy.Exceptions as Words
import Expect
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote
import Page.MyStop.Uploads as Uploads exposing (Phase(..))
import Test exposing (Test, describe, test)


failure : KlarApi.Answer -> Remote.Problem
failure answer =
    case KlarApi.read (D.succeed ()) answer of
        Err problem ->
            problem

        Ok () ->
            Remote.problem Remote.unknown


suite : Test
suite =
    describe "What an action leaves behind"
        [ test "a recording would lose the files on their way and those that failed" <|
            \_ ->
                Uploads.unstored
                    [ { name = "waiting", phase = Waiting }
                    , { name = "sending", phase = Sending 7 }
                    , { name = "failed", phase = Broken (failure KlarApi.NoAnswer) }
                    , { name = "cancelled", phase = Dropped }
                    , { name = "there already", phase = Broken (failure (KlarApi.Answered 409 """{"code":"duplicateFile","message":"The stop has this file."}""")) }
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
