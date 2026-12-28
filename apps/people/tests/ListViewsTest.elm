module ListViewsTest exposing (suite)

import Api.Leave as Leave
import Expect
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Page.ListViews as ListViews
import Test exposing (Test, describe, test)


here : { settings : Settings, keySeed : String }
here =
    { settings = Settings.default, keySeed = "seed" }


list : ServerList.State Int { id : Int }
list =
    (ServerList.init "directory" []).state


mine : SavedView
mine =
    SavedViews.savedView "Mine" (Rule.allOf [ Rule.is "status" "active" ])


{-| A view HR shares, as the server gives it to somebody else.
-}
shared : SavedView
shared =
    let
        view =
            SavedViews.savedView "Everyone new" (Rule.allOf [])
    in
    { view | isLocked = True }


step : ListViews.Msg -> ListViews.Model -> ListViews.Model
step msg model =
    (ListViews.update here msg list model).views


opened : ListViews.Model
opened =
    ListViews.init here "directory" |> Tuple.first


loaded : ListViews.Model
loaded =
    step (ListViews.Got opened.turn (Ok [ shared, mine ])) opened


saving : ListViews.Model
saving =
    ListViews.keep here (Just [ shared, mine ]) loaded |> Tuple.first


{-| The answer to the save that is on its way, as the server gives it.
-}
answered : KlarApi.Answer -> ListViews.Model -> ListViews.Msg
answered answer model =
    KlarApi.write { method = "PUT", url = "/api/saved-views?list=directory", body = Just E.null } Leave.viewsDecoder model.keys
        |> Tuple.second
        |> (\request -> ListViews.Saved model.turn (request.read answer))


saved : List SavedView -> KlarApi.Answer
saved views =
    KlarApi.Answered 200 (E.encode 0 (E.object [ ( "items", E.list SavedViews.encode views ) ]))


stored : ListViews.Model -> List String
stored model =
    Remote.withDefault [] model.stored |> List.map .name


suite : Test
suite =
    describe "the saved views of a list"
        [ test "nothing is saved before the views have come, or when they could not be read" <|
            \_ ->
                [ opened, step (ListViews.Got opened.turn (Err (Remote.problem Remote.network))) opened ]
                    |> List.map (ListViews.keep here (Just []) >> Tuple.first >> .saving)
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
        , test "the answer of a save is the list, with the views HR shares as they are now" <|
            \_ ->
                let
                    msg =
                        answered (saved [ mine ]) saving

                    after =
                        ListViews.update here msg list saving
                in
                ( ( after.views.saving, stored after.views ), ( ServerList.savedViews after.step.state |> List.map .name, after.step.save ) )
                    |> Expect.equal ( ( Remote.Loaded (), [ "Mine" ] ), ( [ "Mine" ], Nothing ) )
        , test "the views are not read while a save is on its way" <|
            \_ ->
                let
                    asked =
                        step ListViews.Read saving
                in
                ( asked.turn == saving.turn, stored asked )
                    |> Expect.equal ( True, [ "Everyone new", "Mine" ] )
        , test "a save that a later one has passed does not put its own list in place" <|
            \_ ->
                let
                    later =
                        ListViews.keep here (Just []) saving |> Tuple.first

                    after =
                        step (answered (saved [ mine ]) saving) later
                in
                ( after.saving, stored after )
                    |> Expect.equal ( Remote.Loading, stored later )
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
                        step (answered (saved [ mine ]) again) again
                in
                ( ( Remote.isFailed failed.saving, stored asked )
                , ( again.saving, done.saving )
                )
                    |> Expect.equal ( ( True, [ "Everyone new", "Mine" ] ), ( Remote.Loading, Remote.Loaded () ) )
        , test "an ended session is passed on" <|
            \_ ->
                (ListViews.update here (answered (KlarApi.Answered 401 """{"code":"unauthorized"}""") saving) list saving).ended
                    |> Expect.equal True
        ]
