module ListViewsTest exposing (suite)

import Expect
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.Settings as Settings
import Page.ListViews as ListViews
import Page.LogFilters as LogFilters
import Page.StudentFilters as StudentFilters
import Test exposing (Test, describe, test)


{-| The students list of a role that may not read absence.
-}
source : ListViews.Source
source =
    { list = "students", builtIn = \_ -> [], usable = \saved -> saved.name /= "Absence" }


named : String -> SavedView
named name =
    SavedViews.savedView name (Rule.allOf [ Rule.is "status" "active" ])


step : ListViews.Msg -> ListViews.Model -> ListViews.Model
step msg model =
    (ListViews.update source msg model).views


opened : ListViews.Model
opened =
    ListViews.open source Settings.default "seed" (ListViews.init "views") |> Tuple.first


loaded : ListViews.Model
loaded =
    step (ListViews.Got opened.turn (Ok [ named "Mine", named "Absence" ])) opened


saving : ListViews.Model
saving =
    ListViews.keep source loaded |> Tuple.first


{-| The answer to the save that is on its way, as the server gives it.
-}
answered : KlarApi.Answer -> ListViews.Model -> ListViews.Msg
answered answer model =
    KlarApi.saveViews source.list [] model.keys
        |> Tuple.second
        |> (\request -> ListViews.Saved model.turn (request.read answer))


shown : ListViews.Model -> List String
shown model =
    List.map .name (SavedViews.views model.shown)


suite : Test
suite =
    describe "the saved views of a list"
        [ test "nothing is saved before the views have come, or when they could not be read" <|
            \_ ->
                [ opened, step (ListViews.Got opened.turn (Err (Remote.problem Remote.network))) opened ]
                    |> List.map (ListViews.keep source >> Tuple.first >> (\model -> ( model.saving, model.turn == opened.turn )))
                    |> Expect.equal [ ( Remote.Loaded (), True ), ( Remote.Loaded (), True ) ]
        , test "views that could not be read are a failure, never the built-in ones" <|
            \_ ->
                step (ListViews.Got opened.turn (Err (Remote.problem Remote.network))) opened
                    |> (\model -> ( Remote.isFailed model.stored, shown model ))
                    |> Expect.equal ( True, [] )
        , test "a changed list is saved when the views have come" <|
            \_ -> saving.saving |> Expect.equal Remote.Loading
        , test "a view the person may not use is not offered, and is kept in the list that is saved" <|
            \_ -> ( shown loaded, List.map .name loaded.hidden ) |> Expect.equal ( [ "Mine" ], [ "Absence" ] )
        , test "only the answer to the latest question counts" <|
            \_ ->
                step ListViews.Read loaded
                    |> step (ListViews.Got loaded.turn (Ok []))
                    |> .stored
                    |> Remote.isLoading
                    |> Expect.equal True
        , test "the views are not read while a save is on its way, but after it" <|
            \_ ->
                let
                    asked =
                        step ListViews.Read saving

                    after =
                        step (answered (KlarApi.Answered 200 "{}") asked) asked
                in
                ( ( asked.turn == saving.turn, shown asked ), ( after.turn > asked.turn, Remote.isLoading after.stored ) )
                    |> Expect.equal ( ( True, [ "Mine" ] ), ( True, True ) )
        , test "a failed save is told, keeps the views from being read, and goes away when it is tried again" <|
            \_ ->
                let
                    failed =
                        step (answered KlarApi.NoAnswer saving) saving

                    asked =
                        step ListViews.Read failed

                    again =
                        step ListViews.SaveAgain asked

                    done =
                        step (answered (KlarApi.Answered 200 "{}") again) again
                in
                ( ( Remote.isFailed failed.saving, shown asked )
                , ( again.saving, done.saving )
                )
                    |> Expect.equal ( ( True, [ "Mine" ] ), ( Remote.Loading, Remote.Loaded () ) )
        , test "an ended session is passed on" <|
            \_ ->
                (ListViews.update source (answered (KlarApi.Answered 401 """{"code":"unauthorized"}""") saving) saving).ended
                    |> Expect.equal True
        , test "the built-in views are unlocked and keep their keys in both languages, so a default is found again" <|
            \_ ->
                [ StudentFilters.seededViews, LogFilters.seededViews ]
                    |> List.map (\builtIn -> ( List.map .key (builtIn Locale.nb) == List.map .key (builtIn Locale.en), List.any .isLocked (builtIn Locale.nb) ))
                    |> Expect.equal [ ( True, False ), ( True, False ) ]
        , test "a page whose built-in views have other names in the new language reads them again" <|
            \_ ->
                let
                    students =
                        { source | builtIn = StudentFilters.seededViews }

                    english =
                        ListViews.open students Settings.default "seed" (ListViews.init "views") |> Tuple.first

                    here =
                        (ListViews.update students (ListViews.Got english.turn (Ok [])) english).views

                    turnIn locale =
                        ListViews.open students (Settings.withLocale locale Settings.default) "" here |> Tuple.first |> .turn
                in
                ( turnIn Locale.en - here.turn, turnIn Locale.nb - here.turn )
                    |> Expect.equal ( 0, 1 )
        ]
