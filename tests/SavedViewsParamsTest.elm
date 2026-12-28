module SavedViewsParamsTest exposing (suite)

{-| A saved view can carry the page's own parameters (`SavedViews.withParams`,
`currentParams`, `ServerList.setViewParamNames`): they are stored and read back (a view
stored before views held them reads as `Nothing`), saved from the list, compared for
"modified", and applying a view in a `ServerList` sets the parameters that views keep
while the other parameters (the scope of the page) stay.
-}

import Expect exposing (Expectation)
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList exposing (Step)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type alias Order =
    { id : String }


type alias List_ =
    ServerList.State String Order


late : SavedViews.SavedView
late =
    SavedViews.savedView "Late" Rule.emptyGroup |> SavedViews.withParams [ ( "quick", "late" ) ]


everything : SavedViews.SavedView
everything =
    SavedViews.savedView "Everything" Rule.emptyGroup |> SavedViews.withParams []


plain : SavedViews.SavedView
plain =
    SavedViews.savedView "Plain" (Rule.allOf [ Rule.is "status" "open" ])


emptyRule : String
emptyRule =
    "{\"type\":\"group\",\"combinator\":\"all\",\"children\":[]}"


answered : Step String Order -> List_
answered step =
    List.foldl
        (\request state -> (ServerList.update (ServerList.got request (Ok { rows = [ { id = "a" } ], total = Just 1 })) state).state)
        step.state
        step.requests


{-| A list with a scope (`customer`) and a quick filter that views keep (`quick`),
showing customer 7 and the shortages.
-}
list : List_
list =
    (ServerList.init "orders" [ late, everything, plain ]).state
        |> ServerList.setParamNames [ "quick", "customer" ]
        |> ServerList.setViewParamNames [ "quick" ]
        |> ServerList.setParams [ ( "customer", "7" ), ( "quick", "shortage" ) ]
        |> answered


lastParams : Step String Order -> Maybe (List ( String, String ))
lastParams step =
    step.requests |> List.reverse |> List.head |> Maybe.map .params


{-| Run a markup event on the saved views of a list and let the list handle it.
-}
onList : ( String, Encode.Value ) -> List Selector -> Result String (Step String Order) -> Result String (Step String Order)
onList event selectors =
    Result.andThen
        (\step ->
            ServerList.viewSavedViews identity [] step.state
                |> Query.fromHtml
                |> Query.find selectors
                |> Event.simulate event
                |> Event.toResult
                |> Result.map (\msg -> ServerList.update msg step.state)
        )


saveAs : String -> List_ -> Result String (Step String Order)
saveAs name state =
    Ok { state = state, cmd = Cmd.none, requests = [], save = Nothing }
        |> onList Event.click [ Selector.id "orders-views-trigger" ]
        |> onList Event.click [ Selector.id "orders-views-save" ]
        |> onList (Event.input name) [ Selector.id "orders-views-name" ]
        |> Result.andThen
            (\step ->
                -- the second button of the form is "Save"
                ServerList.viewSavedViews identity [] step.state
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-savedviews__form-actions" ]
                    |> Query.findAll [ Selector.tag "button" ]
                    |> Query.index 1
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> Result.map (\msg -> ServerList.update msg step.state)
            )


savedNamed : String -> Step String Order -> Maybe SavedViews.SavedView
savedNamed name step =
    ServerList.savedViews step.state |> List.filter (\saved -> saved.name == name) |> List.head


expectOk : (a -> Expectation) -> Result String a -> Expectation
expectOk check result =
    case result of
        Ok value ->
            check value

        Err why ->
            Expect.fail why


sneaky : SavedViews.SavedView
sneaky =
    SavedViews.savedView "Sneaky" Rule.emptyGroup |> SavedViews.withParams [ ( "customer", "9" ) ]


{-| The text of the saved views button of a list.
-}
listTrigger : List_ -> Query.Single (ServerList.Msg Order)
listTrigger state =
    ServerList.viewSavedViews identity [] state
        |> Query.fromHtml
        |> Query.find [ Selector.id "orders-views-trigger" ]


{-| A standalone SavedViews driven through its markup.
-}
onViews : ( String, Encode.Value ) -> List Selector -> Result String SavedViews.State -> Result String SavedViews.State
onViews event selectors =
    Result.andThen
        (\current ->
            SavedViews.view identity [ SavedViews.currentRule Rule.emptyGroup ] current
                |> Query.fromHtml
                |> Query.find selectors
                |> Event.simulate event
                |> Event.toResult
                |> Result.map (\msg -> Tuple.first (SavedViews.update msg current))
        )


trigger : List (SavedViews.Attribute SavedViews.Msg) -> SavedViews.State -> Query.Single SavedViews.Msg
trigger attributes state =
    SavedViews.view identity (SavedViews.currentRule Rule.emptyGroup :: attributes) state
        |> Query.fromHtml
        |> Query.find [ Selector.id "views-trigger" ]


suite : Test
suite =
    describe "saved views with the page's parameters"
        [ describe "stored"
            [ test "withParams is kept through encode and decoder, sorted" <|
                \_ ->
                    (SavedViews.savedView "Two" Rule.emptyGroup |> SavedViews.withParams [ ( "b", "2" ), ( "a", "1" ) ])
                        |> SavedViews.encode
                        |> Decode.decodeValue SavedViews.decoder
                        |> Result.map .params
                        |> Expect.equal (Ok (Just [ ( "a", "1" ), ( "b", "2" ) ]))
            , test "a view stored before views held parameters reads as Nothing" <|
                \_ ->
                    Decode.decodeString SavedViews.decoder ("{\"v\":1,\"name\":\"Old\",\"rule\":" ++ emptyRule ++ "}")
                        |> Result.map .params
                        |> Expect.equal (Ok Nothing)
            , test "no parameters ([]) is not the same as none held" <|
                \_ ->
                    everything
                        |> SavedViews.encode
                        |> Decode.decodeValue SavedViews.decoder
                        |> Result.map .params
                        |> Expect.equal (Ok (Just []))
            , test "parameters that are there but cannot be read fail the view" <|
                \_ ->
                    Decode.decodeString SavedViews.decoder ("{\"name\":\"Bad\",\"rule\":" ++ emptyRule ++ ",\"params\":{\"quick\":1}}")
                        |> Result.toMaybe
                        |> Expect.equal Nothing
            , test "a pair is exactly two strings" <|
                \_ ->
                    Decode.decodeString SavedViews.decoder ("{\"name\":\"Bad\",\"rule\":" ++ emptyRule ++ ",\"params\":[[\"a\",\"b\",\"c\"]]}")
                        |> Result.toMaybe
                        |> Expect.equal Nothing
            , test "empty values and repeats are dropped, in stored data and in withParams" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            Decode.decodeString SavedViews.decoder ("{\"name\":\"A\",\"rule\":" ++ emptyRule ++ ",\"params\":[[\"quick\",\"\"],[\"b\",\"1\"],[\"b\",\"1\"]]}")
                                |> Result.map .params
                                |> Expect.equal (Ok (Just [ ( "b", "1" ) ]))
                        , \_ ->
                            (SavedViews.savedView "A" Rule.emptyGroup |> SavedViews.withParams [ ( "quick", "" ) ]).params
                                |> Expect.equal (Just [])
                        ]
                        ()
            , test "a rename keeps the parameters" <|
                \_ ->
                    Ok (SavedViews.setViews [ late ] (SavedViews.init "views"))
                        |> onViews Event.click [ Selector.id "views-trigger" ]
                        |> onViews Event.click [ Selector.tag "button", Selector.attribute (Attr.attribute "aria-label" "Rename: Late") ]
                        |> onViews (Event.input "Later") [ Selector.id "views-rename" ]
                        |> onViews Event.click [ Selector.tag "button", Selector.class "klar-button--primary" ]
                        |> expectOk
                            (\renamed ->
                                Expect.equal (List.map (\saved -> ( saved.name, saved.params )) (SavedViews.views renamed))
                                    [ ( "Later", Just [ ( "quick", "late" ) ] ) ]
                            )
            ]
        , describe "SavedViews.currentParams"
            [ test "the active view is modified when its parameters differ" <|
                \_ ->
                    SavedViews.init "views"
                        |> SavedViews.setViews [ late ]
                        |> SavedViews.apply "Late"
                        |> trigger [ SavedViews.currentParams [ ( "quick", "shortage" ) ] ]
                        |> Query.has [ Selector.text "Late (modified)" ]
            , test "the same parameters, in another order, are not a change" <|
                \_ ->
                    SavedViews.init "views"
                        |> SavedViews.setViews [ SavedViews.savedView "Two" Rule.emptyGroup |> SavedViews.withParams [ ( "a", "1" ), ( "b", "2" ) ] ]
                        |> SavedViews.apply "Two"
                        |> trigger [ SavedViews.currentParams [ ( "b", "2" ), ( "a", "1" ) ] ]
                        |> Query.hasNot [ Selector.text "Two (modified)" ]
            , test "a view that holds no parameters is never modified by them" <|
                \_ ->
                    SavedViews.init "views"
                        |> SavedViews.setViews [ plain ]
                        |> SavedViews.apply "Plain"
                        |> trigger [ SavedViews.currentRule (Rule.allOf [ Rule.is "status" "open" ]), SavedViews.currentParams [ ( "quick", "late" ) ] ]
                        |> Query.hasNot [ Selector.text "Plain (modified)" ]
            ]
        , describe "ServerList.setViewParamNames"
            [ test "applying a view sets its parameter and keeps the scope" <|
                \_ ->
                    ServerList.applyView "Late" list
                        |> Expect.all
                            [ \step -> Expect.equal (ServerList.params step.state) [ ( "customer", "7" ), ( "quick", "late" ) ]
                            , \step -> Expect.equal (lastParams step) (Just [ ( "customer", "7" ), ( "quick", "late" ) ])
                            ]
            , test "a view saved with no parameters clears the ones views keep" <|
                \_ ->
                    ServerList.applyView "Everything" list
                        |> .state
                        |> ServerList.params
                        |> Expect.equal [ ( "customer", "7" ) ]
            , test "a view without parameters leaves them as they are" <|
                \_ ->
                    ServerList.applyView "Plain" list
                        |> .state
                        |> ServerList.params
                        |> Expect.equal [ ( "customer", "7" ), ( "quick", "shortage" ) ]
            , test "a parameter views do not keep is never set by a view" <|
                \_ ->
                    ServerList.setViews [ sneaky ] list
                        |> .state
                        |> ServerList.applyView "Sneaky"
                        |> .state
                        |> ServerList.params
                        |> Expect.equal [ ( "customer", "7" ) ]
            , test "a view with a pair the list does not keep is not modified after it is applied" <|
                \_ ->
                    ServerList.setViews [ sneaky, SavedViews.savedView "Blank" Rule.emptyGroup |> SavedViews.withParams [ ( "quick", "" ) ] ] list
                        |> .state
                        |> Expect.all
                            [ \state -> ServerList.applyView "Sneaky" state |> .state |> listTrigger |> Query.hasNot [ Selector.text "Sneaky (modified)" ]
                            , \state -> ServerList.applyView "Blank" state |> .state |> listTrigger |> Query.hasNot [ Selector.text "Blank (modified)" ]
                            , \state -> ServerList.applyView "Blank" state |> .state |> listTrigger |> Query.has [ Selector.text "Blank" ]
                            ]
            , test "the applied view is modified when the user changes a parameter it keeps" <|
                \_ ->
                    ServerList.applyView "Late" list
                        |> .state
                        |> ServerList.setParams [ ( "customer", "7" ), ( "quick", "shortage" ) ]
                        |> .state
                        |> listTrigger
                        |> Query.has [ Selector.text "Late (modified)" ]
            , test "Update view replaces the parameters of the view" <|
                \_ ->
                    let
                        changed =
                            ServerList.applyView "Late" list
                                |> .state
                                |> ServerList.setParams [ ( "customer", "7" ), ( "quick", "shortage" ) ]
                                |> answered
                    in
                    Ok { state = changed, cmd = Cmd.none, requests = [], save = Nothing }
                        |> onList Event.click [ Selector.id "orders-views-trigger" ]
                        |> onList Event.click [ Selector.id "orders-views-update" ]
                        |> expectOk (\step -> Expect.equal (savedNamed "Late" step |> Maybe.andThen .params) (Just [ ( "quick", "shortage" ) ]))
            , test "an address with only view=Late applies the view's parameters" <|
                \_ ->
                    ServerList.fromQueryString "view=Late" list
                        |> .state
                        |> ServerList.params
                        |> Expect.equal [ ( "quick", "late" ) ]
            , test "a default view that comes late does not replace a kept parameter the user set" <|
                \_ ->
                    (ServerList.init "orders" []).state
                        |> ServerList.setParamNames [ "quick", "customer" ]
                        |> ServerList.setViewParamNames [ "quick" ]
                        |> ServerList.setParams [ ( "quick", "shortage" ) ]
                        |> .state
                        |> ServerList.setViews [ SavedViews.asDefault late ]
                        |> .state
                        |> Expect.all
                            [ \state -> Expect.equal (ServerList.params state) [ ( "quick", "shortage" ) ]
                            , \state -> Expect.equal (ServerList.activeView state |> Maybe.map .name) Nothing
                            ]
            , test "a default view that comes before the user set anything sets its parameters" <|
                \_ ->
                    (ServerList.init "orders" []).state
                        |> ServerList.setParamNames [ "quick", "customer" ]
                        |> ServerList.setViewParamNames [ "quick" ]
                        |> ServerList.setParams [ ( "customer", "7" ) ]
                        |> .state
                        |> ServerList.setViews [ SavedViews.asDefault late ]
                        |> .state
                        |> ServerList.params
                        |> Expect.equal [ ( "customer", "7" ), ( "quick", "late" ) ]
            , test "a default view given to init sets its parameters without fromQueryString" <|
                \_ ->
                    (ServerList.init "orders" [ SavedViews.asDefault late, plain ]).state
                        |> ServerList.setParamNames [ "quick", "customer" ]
                        |> ServerList.setViewParamNames [ "quick" ]
                        |> Expect.all
                            [ \state -> Expect.equal (ServerList.params state) [ ( "quick", "late" ) ]
                            , \state -> Expect.equal (ServerList.activeView state |> Maybe.map .name) (Just "Late")
                            , \state -> Expect.equal (ServerList.refresh state |> lastParams) (Just [ ( "quick", "late" ) ])
                            ]
            , test "a default view given to init keeps a scope set before its names" <|
                \_ ->
                    (ServerList.init "orders" [ SavedViews.asDefault late ]).state
                        |> ServerList.setParamNames [ "quick", "customer" ]
                        |> ServerList.setParams [ ( "customer", "7" ) ]
                        |> .state
                        |> ServerList.setViewParamNames [ "quick" ]
                        |> ServerList.params
                        |> Expect.equal [ ( "customer", "7" ), ( "quick", "late" ) ]
            , test "saving the current view keeps only the parameters views keep" <|
                \_ ->
                    saveAs "Shortages" list
                        |> expectOk (\step -> Expect.equal (savedNamed "Shortages" step |> Maybe.andThen .params) (Just [ ( "quick", "shortage" ) ]))
            , test "without setViewParamNames a saved view keeps no parameters" <|
                \_ ->
                    (ServerList.init "orders" []).state
                        |> ServerList.setParamNames [ "quick" ]
                        |> ServerList.setParams [ ( "quick", "late" ) ]
                        |> answered
                        |> saveAs "Mine"
                        |> expectOk (\step -> Expect.equal (savedNamed "Mine" step |> Maybe.map .params) (Just Nothing))
            ]
        ]
