module ListViewsTest exposing (suite)

import Expect
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Page.ListViews as ListViews
import SharedViews
import Test exposing (Test, describe, test)


source : ListViews.Source
source =
    { list = "incidents", builtIn = \_ -> [] }


list : ServerList.State Int { id : Int }
list =
    (ServerList.init "incidents" []).state


mine : SavedView
mine =
    SavedViews.savedView "Mine" (Rule.allOf [ Rule.is "status" "active" ])


step : ListViews.Msg -> ListViews.Model -> ListViews.Model
step msg model =
    (ListViews.update source msg list model).views


opened : ListViews.Model
opened =
    ListViews.open source Settings.default "seed" ListViews.init |> Tuple.first


loaded : ListViews.Model
loaded =
    step (ListViews.Got opened.turn (Ok [ mine ])) opened


saving : ListViews.Model
saving =
    ListViews.keep source (Just [ mine ]) loaded |> Tuple.first


{-| The answer to the save that is on its way, as the server gives it.
-}
answered : KlarApi.Answer -> ListViews.Model -> ListViews.Msg
answered answer model =
    KlarApi.saveViews source.list [ mine ] model.keys
        |> Tuple.second
        |> (\request -> ListViews.Saved model.turn (request.read answer))


stored : ListViews.Model -> List String
stored model =
    Remote.withDefault [] model.stored |> List.map .name


suite : Test
suite =
    describe "the saved views of a list"
        [ test "nothing is saved before the views have come, or when they could not be read" <|
            \_ ->
                [ opened, step (ListViews.Got opened.turn (Err (Remote.problem Remote.network))) opened ]
                    |> List.map (ListViews.keep source (Just []) >> Tuple.first >> .saving)
                    |> Expect.equal [ Remote.Loaded (), Remote.Loaded () ]
        , test "a changed list is saved when the views have come" <|
            \_ ->
                saving.saving |> Expect.equal Remote.Loading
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
                ( ( asked.turn == saving.turn, stored asked ), ( after.turn > asked.turn, Remote.isLoading after.stored ) )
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
                ( ( Remote.isFailed failed.saving, stored asked )
                , ( again.saving, done.saving )
                )
                    |> Expect.equal ( ( True, [ "Mine" ] ), ( Remote.Loading, Remote.Loaded () ) )
        , test "an ended session is passed on" <|
            \_ ->
                (ListViews.update source (answered (KlarApi.Answered 401 """{"code":"unauthorized"}""") saving) list saving).ended
                    |> Expect.equal True
        , test "the shared views keep their keys in both languages and are locked, so a default is found again" <|
            \_ ->
                let
                    inNorwegian =
                        SharedViews.incidents.builtIn Locale.nb

                    keys language =
                        List.map .key (SharedViews.incidents.builtIn language ++ SharedViews.logs.builtIn language ++ SharedViews.deploys.builtIn language)
                in
                ( keys Locale.nb == keys Locale.en && not (List.member Nothing (keys Locale.nb))
                , List.all .isLocked inNorwegian
                , (KlarApi.views "incidents" inNorwegian).read (KlarApi.Answered 200 """{"views":null,"default":"shared-severe"}""")
                    |> Result.withDefault []
                    |> List.filter .isDefault
                    |> List.map .key
                )
                    |> Expect.equal ( True, True, [ Just "shared-severe" ] )
        ]
