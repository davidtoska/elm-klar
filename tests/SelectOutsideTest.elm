module SelectOutsideTest exposing (suite)

{-| A press outside an open `Klar.Select`, `Klar.TreeSelect` or `Klar.Cascader` closes the
list and still reaches what was pressed (a Save button in the footer of a drawer, say), as
in `Klar.MultiSelect`: the shared layer behind the list lets the pointer through and takes
no click, and the list closes when focus leaves the field and its list (the wrapper
`<id>-anchor`). A click on the field closes the open list; Escape on the list closes it.
The layer takes a click only on a touch screen (CSS), and that closes the list.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Cascader as Cascader
import Klar.Select as Select
import Klar.TreeSelect as TreeSelect
import Support.PickingTrees as Trees
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = SelectMsg (Select.Msg String)
    | TreeMsg (TreeSelect.Msg String)
    | CascaderMsg (Cascader.Msg String)


{-| One open combobox: its view, and whether it is open after a message.
-}
type alias Case =
    { name : String
    , id : String
    , html : Html Msg
    , isOpenAfter : Msg -> Bool
    }


selectCase : Case
selectCase =
    let
        state =
            Select.init "kind" |> Select.open |> Tuple.first
    in
    { name = "Select"
    , id = "kind"
    , html = Select.view SelectMsg [ Select.label "Kind", Select.options [ Select.option "a" "Alpha", Select.option "b" "Beta" ] ] state
    , isOpenAfter =
        \msg ->
            case msg of
                SelectMsg inner ->
                    Select.update inner state |> Tuple.first |> Select.isOpen

                _ ->
                    True
    }


treeCase : Case
treeCase =
    let
        closed =
            TreeSelect.init "site" TreeSelect.single

        view s =
            TreeSelect.view TreeMsg [ TreeSelect.label "Site", TreeSelect.nodes Trees.cities ] s

        state =
            case fire [ Selector.id "site" ] (key "Enter") (view closed) of
                Ok (TreeMsg inner) ->
                    TreeSelect.update inner closed |> Tuple.first

                _ ->
                    closed
    in
    { name = "TreeSelect"
    , id = "site"
    , html = view state
    , isOpenAfter =
        \msg ->
            case msg of
                TreeMsg inner ->
                    TreeSelect.update inner state |> Tuple.first |> TreeSelect.isOpen

                _ ->
                    True
    }


cascaderCase : Case
cascaderCase =
    let
        closed =
            Cascader.init "place"

        view s =
            Cascader.view CascaderMsg [ Cascader.label "Place", Cascader.nodes Trees.cities ] s

        state =
            case fire [ Selector.id "place" ] (key "Enter") (view closed) of
                Ok (CascaderMsg inner) ->
                    Cascader.update inner closed |> Tuple.first

                _ ->
                    closed
    in
    { name = "Cascader"
    , id = "place"
    , html = view state
    , isOpenAfter =
        \msg ->
            case msg of
                CascaderMsg inner ->
                    Cascader.update inner state |> Tuple.first |> Cascader.isOpen

                _ ->
                    True
    }


fire : List Selector.Selector -> ( String, Encode.Value ) -> Html Msg -> Result String Msg
fire selectors event html =
    html
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "repeat", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            ]
        )


focusOut : Encode.Value -> ( String, Encode.Value )
focusOut related =
    ( "focusout", Encode.object [ ( "relatedTarget", related ) ] )


element : String -> Encode.Value -> Encode.Value
element id parent =
    Encode.object [ ( "id", Encode.string id ), ( "tagName", Encode.string "BUTTON" ), ( "className", Encode.string "" ), ( "parentElement", parent ) ]


{-| The start of the watch in the layer (`Focus.strayed`), with this active element.
-}
watched : Encode.Value -> ( String, Encode.Value )
watched active =
    Event.custom "animationstart"
        (Encode.object
            [ ( "animationName", Encode.string "klar-focus-lost" )
            , ( "target", Encode.object [ ( "ownerDocument", Encode.object [ ( "activeElement", active ) ] ) ] )
            ]
        )


{-| A button in the popup of the case, with these extra fields (`isConnected`, `disabled`).
-}
button : Case -> List ( String, Encode.Value ) -> Encode.Value
button c extra =
    Encode.object ([ ( "id", Encode.string "" ), ( "className", Encode.string "" ), ( "parentElement", element (c.id ++ "-popup") Encode.null ) ] ++ extra)


suiteFor : Case -> Test
suiteFor c =
    let
        anchor =
            [ Selector.id (c.id ++ "-anchor") ]

        closesWith result =
            result
                |> Result.map c.isOpenAfter
                |> Expect.equal (Ok False)
    in
    describe c.name
        [ test "is open in the fixture" <|
            \_ ->
                c.html
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-popup" ]
        , test "the layer behind the list lets the pointer through" <|
            \_ ->
                c.html
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-layer" ]
                    |> Query.has [ Selector.class "klar-layer--through" ]
        , test "a click on the layer (a tap on a touch screen; a mouse passes through) closes the list" <|
            \_ ->
                closesWith (fire [ Selector.class "klar-layer" ] Event.click c.html)
        , test "a button of the list that is still there and loses focus to nothing (a press outside) closes the list" <|
            \_ ->
                closesWith
                    (fire anchor
                        ( "focusout"
                        , Encode.object
                            [ ( "relatedTarget", Encode.null )
                            , ( "target", button c [ ( "isConnected", Encode.bool True ), ( "disabled", Encode.bool False ) ] )
                            ]
                        )
                        c.html
                    )
        , test "a button of the list removed under focus (Chrome: still connected, no sourceCapabilities) sends nothing: the page may be another one by then" <|
            \_ ->
                fire anchor
                    ( "focusout"
                    , Encode.object
                        [ ( "relatedTarget", Encode.null )
                        , ( "sourceCapabilities", Encode.null )
                        , ( "target", button c [ ( "isConnected", Encode.bool True ), ( "disabled", Encode.bool False ) ] )
                        ]
                    )
                    c.html
                    |> Expect.err
        , test "nor does the search box, taken away with the page" <|
            \_ ->
                fire anchor
                    ( "focusout"
                    , Encode.object
                        [ ( "relatedTarget", Encode.null )
                        , ( "sourceCapabilities", Encode.null )
                        , ( "target", element (c.id ++ "-search") (element (c.id ++ "-popup") Encode.null) )
                        ]
                    )
                    c.html
                    |> Expect.err
        , test "the watch that finds the focus on nothing keeps the list open" <|
            \_ ->
                fire [ Selector.class "klar-modal__guard" ] (watched Encode.null) c.html
                    |> Result.map c.isOpenAfter
                    |> Expect.equal (Ok True)
        , test "the watch that finds it somewhere else closes the list" <|
            \_ ->
                closesWith (fire [ Selector.class "klar-modal__guard" ] (watched (element "save" Encode.null)) c.html)
        , test "the watch that finds it in the field (the window lost it) does nothing" <|
            \_ ->
                fire [ Selector.class "klar-modal__guard" ] (watched (element c.id (element (c.id ++ "-anchor") Encode.null))) c.html
                    |> Expect.err
        , test "a button of the list that was disabled under focus keeps the list open" <|
            \_ ->
                fire anchor
                    ( "focusout"
                    , Encode.object
                        [ ( "relatedTarget", Encode.null )
                        , ( "target", button c [ ( "isConnected", Encode.bool True ), ( "disabled", Encode.bool True ) ] )
                        ]
                    )
                    c.html
                    |> Result.map c.isOpenAfter
                    |> Expect.equal (Ok True)
        , test "focus that leaves for a button outside closes the list" <|
            \_ ->
                closesWith (fire anchor (focusOut (element "save" Encode.null)) c.html)
        , test "focus that leaves for nothing (a press on a bare part of the page) closes the list" <|
            \_ ->
                closesWith (fire anchor (focusOut Encode.null) c.html)
        , test "focus that moves inside the field and its list keeps the list open" <|
            \_ ->
                fire anchor (focusOut (element c.id (element (c.id ++ "-anchor") Encode.null))) c.html
                    |> Expect.err
        , test "the window losing focus (the focused element stays inside) keeps the list open" <|
            \_ ->
                fire anchor
                    ( "focusout"
                    , Encode.object
                        [ ( "relatedTarget", Encode.null )
                        , ( "target"
                          , Encode.object
                                [ ( "id", Encode.string (c.id ++ "-search") )
                                , ( "ownerDocument", Encode.object [ ( "activeElement", element (c.id ++ "-search") (element (c.id ++ "-anchor") Encode.null) ) ] )
                                ]
                          )
                        ]
                    )
                    c.html
                    |> Expect.err
        , test "a click on the field closes the open list" <|
            \_ ->
                closesWith (fire [ Selector.class "klar-select__control" ] Event.click c.html)
        , test "a press on the field keeps focus in the search box" <|
            \_ ->
                c.html
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-select__control" ]
                    |> Event.simulate Event.mouseDown
                    |> Event.expectPreventDefault
        , test "Escape on the layer closes the list" <|
            \_ ->
                closesWith (fire [ Selector.class "klar-layer" ] (key "Escape") c.html)
        ]


{-| The × of a clearable Select can be pressed while its list is open (no layer covers
it): it clears the value and the list stays open (focus goes to the search box, see the
browser test).
-}
clearWhileOpen : Test
clearWhileOpen =
    test "Select: the × while the list is open clears the value and keeps the list open" <|
        \_ ->
            let
                state =
                    Select.init "kind" |> Select.setValue (Just "a") |> Select.open |> Tuple.first
            in
            Select.view SelectMsg [ Select.label "Kind", Select.clearable, Select.options [ Select.option "a" "Alpha" ] ] state
                |> fire [ Selector.class "klar-select__clear" ] Event.click
                |> Result.map
                    (\msg ->
                        case msg of
                            SelectMsg inner ->
                                Select.update inner state |> Tuple.first |> (\after -> ( Select.value after, Select.isOpen after ))

                            _ ->
                                ( Just "?", False )
                    )
                |> Expect.equal (Ok ( Nothing, True ))


suite : Test
suite =
    describe "A press outside an open combobox list"
        (clearWhileOpen :: List.map suiteFor [ selectCase, treeCase, cascaderCase ])
