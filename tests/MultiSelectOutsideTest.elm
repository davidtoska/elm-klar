module MultiSelectOutsideTest exposing (suite)

{-| A press outside an open `Klar.MultiSelect` closes the list and still reaches
what was pressed (a Save button in the footer of a drawer, say): the layer behind
the list lets the pointer through (a mouse never clicks it; a tap on a touch screen
does, and closes the list), and the list closes when focus
leaves the field and its list. A click on the field closes the open list; Escape
on the list closes it.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.MultiSelect as MultiSelect
import Klar.Select as Select
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Multi (MultiSelect.Msg String)


options : List (Select.Option String)
options =
    [ Select.option "a" "Alpha", Select.option "b" "Beta" ]


viewOf : MultiSelect.State String -> Html Msg
viewOf state =
    MultiSelect.view Multi [ MultiSelect.label "Tags", MultiSelect.options options ] state


opened : MultiSelect.State String
opened =
    MultiSelect.init "tags" |> MultiSelect.open |> Tuple.first


{-| The state after this event on the element found by the selectors.
-}
after : List Selector.Selector -> ( String, Encode.Value ) -> MultiSelect.State String -> Result String (MultiSelect.State String)
after selectors event state =
    viewOf state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(Multi msg) -> MultiSelect.update msg state |> Tuple.first)


focusOut : Encode.Value -> ( String, Encode.Value )
focusOut related =
    ( "focusout", Encode.object [ ( "relatedTarget", related ) ] )


element : String -> Encode.Value -> Encode.Value
element id parent =
    Encode.object [ ( "id", Encode.string id ), ( "className", Encode.string "" ), ( "parentElement", parent ) ]


anchor : List Selector.Selector
anchor =
    [ Selector.id "tags-anchor" ]


suite : Test
suite =
    describe "Klar.MultiSelect, a press outside the open list"
        [ test "the layer behind the list lets the pointer through" <|
            \_ ->
                viewOf opened
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-layer" ]
                    |> Query.has [ Selector.class "klar-layer--through" ]
        , test "a click on the layer (a tap on a touch screen; a mouse passes through) closes the list" <|
            \_ ->
                after [ Selector.class "klar-layer" ] Event.click opened
                    |> Result.map MultiSelect.isOpen
                    |> Expect.equal (Ok False)
        , test "focus that leaves for a button outside closes the list" <|
            \_ ->
                after anchor (focusOut (element "save" Encode.null)) opened
                    |> Result.map MultiSelect.isOpen
                    |> Expect.equal (Ok False)
        , test "focus that leaves for nothing (a press on a bare part of the page) closes the list" <|
            \_ ->
                after anchor (focusOut Encode.null) opened
                    |> Result.map MultiSelect.isOpen
                    |> Expect.equal (Ok False)
        , test "focus that moves inside the field and its list keeps the list open" <|
            \_ ->
                viewOf opened
                    |> Query.fromHtml
                    |> Query.find anchor
                    |> Event.simulate (focusOut (element "tags" (element "tags-anchor" Encode.null)))
                    |> Event.toResult
                    |> Expect.err
        , test "the window losing focus (the focused element stays inside) keeps the list open" <|
            \_ ->
                viewOf opened
                    |> Query.fromHtml
                    |> Query.find anchor
                    |> Event.simulate
                        ( "focusout"
                        , Encode.object
                            [ ( "relatedTarget", Encode.null )
                            , ( "target"
                              , Encode.object
                                    [ ( "id", Encode.string "tags-search" )
                                    , ( "ownerDocument", Encode.object [ ( "activeElement", element "tags-search" (element "tags-anchor" Encode.null) ) ] )
                                    ]
                              )
                            ]
                        )
                    |> Event.toResult
                    |> Expect.err
        , test "a button of the list that loses focus to nothing (taken out of the page) sends nothing: the page may be another one by then" <|
            \_ ->
                after anchor
                    ( "focusout"
                    , Encode.object
                        [ ( "relatedTarget", Encode.null )
                        , ( "target", Encode.object ([ ( "id", Encode.string "" ), ( "className", Encode.string "" ), ( "parentElement", element "tags-popup" Encode.null ) ] ++ [ ( "isConnected", Encode.bool False ) ]) )
                        ]
                    )
                    opened
                    |> Expect.err
        , test "the watch of the list then finds the focus on nothing and keeps the list open" <|
            \_ ->
                after [ Selector.class "klar-modal__guard" ] (Event.custom "animationstart" (Encode.object [ ( "animationName", Encode.string "klar-focus-lost" ) ])) opened
                    |> Result.map MultiSelect.isOpen
                    |> Expect.equal (Ok True)
        , test "a button of the list that loses focus to nothing but is still there (a press outside) closes the list" <|
            \_ ->
                after anchor
                    ( "focusout"
                    , Encode.object
                        [ ( "relatedTarget", Encode.null )
                        , ( "target", Encode.object ([ ( "id", Encode.string "" ), ( "className", Encode.string "" ), ( "parentElement", element "tags-popup" Encode.null ) ] ++ [ ( "isConnected", Encode.bool True ), ( "disabled", Encode.bool False ) ]) )
                        ]
                    )
                    opened
                    |> Result.map MultiSelect.isOpen
                    |> Expect.equal (Ok False)
        , test "a closed field does not watch focus" <|
            \_ ->
                viewOf (MultiSelect.init "tags")
                    |> Query.fromHtml
                    |> Query.find anchor
                    |> Event.simulate (focusOut Encode.null)
                    |> Event.toResult
                    |> Expect.err
        , test "a click on the field closes the open list" <|
            \_ ->
                after [ Selector.class "klar-select__control" ] ( "click", Encode.object [ ( "target", element "tags" Encode.null ) ] ) opened
                    |> Result.map MultiSelect.isOpen
                    |> Expect.equal (Ok False)
        , test "a press on the field while the list is open is handled (its default, moving focus, is prevented: see the browser test)" <|
            \_ ->
                viewOf opened
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-select__control" ]
                    |> Event.simulate (Event.custom "mousedown" (Encode.object []))
                    |> Event.toResult
                    |> Expect.ok
        , test "Escape on the list closes it" <|
            \_ ->
                after [ Selector.class "klar-layer" ]
                    ( "keydown"
                    , Encode.object
                        [ ( "key", Encode.string "Escape" )
                        , ( "ctrlKey", Encode.bool False )
                        , ( "metaKey", Encode.bool False )
                        , ( "altKey", Encode.bool False )
                        , ( "shiftKey", Encode.bool False )
                        , ( "isComposing", Encode.bool False )
                        , ( "repeat", Encode.bool False )
                        , ( "defaultPrevented", Encode.bool False )
                        ]
                    )
                    opened
                    |> Result.map MultiSelect.isOpen
                    |> Expect.equal (Ok False)
        ]
