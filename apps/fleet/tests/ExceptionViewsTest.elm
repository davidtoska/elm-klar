module ExceptionViewsTest exposing (suite)

import Context exposing (Context)
import Expect
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.Settings as Settings
import Page.Exceptions.Views as Views
import Test exposing (Test, describe, test)
import Time


ctx : Context
ctx =
    Context.make Settings.default (Time.millisToPosix 0) Nothing


mine : SavedView
mine =
    SavedViews.savedView "Mine" (Rule.allOf [ Rule.is "status" "open" ])


step : Views.Msg -> Views.Model -> Views.Model
step msg model =
    case Views.update ctx msg model of
        ( next, _, _ ) ->
            next


asked : Views.Model
asked =
    Views.load ctx (Views.init "seed") |> Tuple.first


failed : Views.Model
failed =
    step (Views.Got asked.turn (Err (Remote.problem Remote.network))) asked


loaded : Views.Model
loaded =
    step (Views.Got asked.turn (Ok [ mine ])) asked


suite : Test
suite =
    describe "the saved views of the exceptions"
        [ test "nothing is saved before the views have come, or when they could not be read" <|
            \_ ->
                [ asked, failed, loaded ]
                    |> List.map (step Views.SaveAgain >> .saving)
                    |> Expect.equal [ Remote.Loaded (), Remote.Loaded (), Remote.Loading ]
        , test "they are read again after a failure, and not when they are here" <|
            \_ ->
                [ failed, loaded ]
                    |> List.map (\model -> (Views.load ctx model |> Tuple.first).turn - model.turn)
                    |> Expect.equal [ 1, 0 ]
        , test "an answer to an older question changes nothing" <|
            \_ ->
                step Views.Retry loaded
                    |> step (Views.Got loaded.turn (Ok []))
                    |> .stored
                    |> Remote.isLoading
                    |> Expect.equal True
        , test "a session that has ended is told" <|
            \_ ->
                Views.failure (Views.Got 1 ((KlarApi.views "exceptions" []).read (KlarApi.Answered 401 """{"code":"unauthorized"}""")))
                    |> Maybe.map KlarApi.sessionEnded
                    |> Expect.equal (Just True)
        ]
