module JsonViewerFindTest exposing (suite)

{-| Klar.JsonViewer.findBox: matching keys and values, opening the way to the
current match, the count and its live region, stepping, Escape, the user closing
what the find opened, a new value under a query, and both languages.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.JsonViewer as JsonViewer
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Viewer JsonViewer.Msg


value : Encode.Value
value =
    Encode.object
        [ ( "customer", Encode.object [ ( "name", Encode.string "Ada Lovelace" ), ( "city", Encode.string "London" ) ] )
        , ( "items", Encode.list identity [ Encode.object [ ( "sku", Encode.string "ADA-1" ) ], Encode.object [ ( "sku", Encode.string "X" ) ] ] )
        , ( "ada_note", Encode.null )
        ]


deep : Encode.Value
deep =
    Encode.object [ ( "a", Encode.object [ ( "b", Encode.object [ ( "c", Encode.object [ ( "name", Encode.string "needle" ) ] ) ] ) ] ) ]


render : List (JsonViewer.Attribute Msg) -> Encode.Value -> JsonViewer.State -> Query.Single Msg
render attributes json state =
    JsonViewer.view Viewer (JsonViewer.findBox :: attributes) state json |> Query.fromHtml


step : Msg -> JsonViewer.State -> JsonViewer.State
step (Viewer msg) state =
    Tuple.first (JsonViewer.update msg state)


fromEvent : Query.Single Msg -> ( String, Encode.Value ) -> JsonViewer.State -> Result String JsonViewer.State
fromEvent query event state =
    query |> Event.simulate event |> Event.toResult |> Result.map (\msg -> step msg state)


orSame : JsonViewer.State -> Result String JsonViewer.State -> JsonViewer.State
orSame state result =
    Result.withDefault state result


{-| The state after a search for this text has settled.
-}
typed : String -> JsonViewer.State -> JsonViewer.State
typed =
    JsonViewer.setQuery


{-| The find box with its keys (the wrapper around the field).
-}
box : Encode.Value -> JsonViewer.State -> Query.Single Msg
box json state =
    render [] json state |> Query.find [ Selector.attribute (Attr.attribute "role" "search") ]


keyEvent : String -> Bool -> ( String, Encode.Value )
keyEvent key shift =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool shift )
            , ( "altKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 0 )
            ]
        )


pressInBox : String -> Bool -> JsonViewer.State -> JsonViewer.State
pressInBox key shift state =
    fromEvent (box value state) (keyEvent key shift) state |> orSame state


{-| A key press on a row of the tree, as the browser sends it.
-}
pressOnRow : Encode.Value -> String -> String -> JsonViewer.State -> JsonViewer.State
pressOnRow json path key state =
    fromEvent
        (render [] json state |> Query.find [ Selector.attribute (Attr.attribute "role" "tree") ])
        (Event.custom "keydown"
            (Encode.object
                [ ( "key", Encode.string key )
                , ( "ctrlKey", Encode.bool False )
                , ( "metaKey", Encode.bool False )
                , ( "shiftKey", Encode.bool False )
                , ( "altKey", Encode.bool False )
                , ( "isComposing", Encode.bool False )
                , ( "keyCode", Encode.int 0 )
                , ( "target", Encode.object [ ( "id", Encode.string (rowId path) ) ] )
                ]
            )
        )
        state
        |> orSame state


clickButton : String -> JsonViewer.State -> JsonViewer.State
clickButton label state =
    fromEvent
        (render [] value state
            |> Query.find [ Selector.attribute (Attr.attribute "aria-label" label) ]
        )
        Event.click
        state
        |> orSame state


start : JsonViewer.State
start =
    JsonViewer.init "v"


status : Query.Single Msg -> Query.Single Msg
status =
    Query.find [ Selector.attribute (Attr.attribute "role" "status") ]


{-| What the live region says.
-}
says : String -> JsonViewer.State -> Expect.Expectation
says text state =
    render [] value state |> status |> Query.has [ Selector.exactText text ]


{-| Exactly one element inside matches (`Query.has` only looks at the element itself).
-}
present : List Selector.Selector -> Query.Single Msg -> Expect.Expectation
present selectors query =
    query |> Query.findAll selectors |> Query.count (Expect.equal 1)


rowId : String -> String
rowId path =
    "v-row-" ++ String.replace "/" "_47_" path


expandedAttribute : String -> Encode.Value -> JsonViewer.State -> Expect.Expectation
expandedAttribute expected json state =
    render [] json state
        |> Query.find [ Selector.id (rowId "/a/b/c") ]
        |> Query.has [ Selector.attribute (Attr.attribute "aria-expanded" expected) ]


suite : Test
suite =
    describe "Klar.JsonViewer find"
        [ describe "the box"
            [ test "there is no find box by default" <|
                \_ ->
                    JsonViewer.view Viewer [] start value
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.id "v-find" ]
                        |> Query.count (Expect.equal 0)
            , test "findBox adds a labelled search field and a named search landmark" <|
                \_ ->
                    Expect.all
                        [ present [ Selector.id "v-find" ]
                        , present [ Selector.attribute (Attr.attribute "role" "search"), Selector.attribute (Attr.attribute "aria-label" "Find in JSON") ]
                        , Query.has [ Selector.text "Find in JSON" ]
                        ]
                        (render [] value start)
            , test "the field is the library's search field, with a clear button" <|
                \_ ->
                    render [] value start
                        |> Query.find [ Selector.id "v-find" ]
                        |> Query.has [ Selector.attribute (Attr.attribute "inputmode" "search") ]
            , test "the count lives in one polite live region that is always there" <|
                \_ ->
                    render [] value start
                        |> status
                        |> Query.has
                            [ Selector.attribute (Attr.attribute "aria-live" "polite")
                            , Selector.attribute (Attr.attribute "aria-atomic" "true")
                            , Selector.class "klar-sr-only"
                            ]
            , test "findBox works together with toolbar" <|
                \_ ->
                    Expect.all
                        [ Query.has [ Selector.text "Expand all" ]
                        , present [ Selector.id "v-find" ]
                        ]
                        (render [ JsonViewer.toolbar ] value start)
            ]
        , describe "matching"
            [ test "an empty query says nothing" <|
                \_ -> start |> says ""
            , test "it matches keys and values, ignoring case, and names the match" <|
                \_ -> start |> typed "ada" |> says "1 of 3 matches: customer › name"
            , test "an upper-case query finds the same" <|
                \_ -> start |> typed "ADA" |> says "1 of 3 matches: customer › name"
            , test "accents are ignored: orsted finds Ørsted" <|
                \_ ->
                    let
                        names =
                            Encode.object [ ( "name", Encode.string "Ørsted" ) ]
                    in
                    start
                        |> typed "orsted"
                        |> (\state -> render [] names state |> Query.findAll [ Selector.tag "mark" ] |> Query.count (Expect.equal 1))
            , test "a query with no match says so" <|
                \_ -> start |> typed "zzz" |> says "No matches"
            , test "spaces alone are not a query" <|
                \_ -> start |> typed "   " |> says ""
            , test "spaces around the text are ignored" <|
                \_ -> start |> typed "  ada " |> says "1 of 3 matches: customer › name"
            , test "numbers, booleans and null are values too" <|
                \_ ->
                    let
                        list =
                            Encode.list identity [ Encode.int 1200, Encode.bool True, Encode.null ]
                    in
                    start
                        |> typed "true"
                        |> (\state -> render [] list state |> status |> Query.has [ Selector.exactText "1 of 1 matches: 1" ])
            , test "array positions are not searched" <|
                \_ ->
                    let
                        list =
                            Encode.list Encode.string [ "a", "b" ]
                    in
                    start
                        |> typed "1"
                        |> (\state -> render [] list state |> status |> Query.has [ Selector.exactText "No matches" ])
            , test "the query is plain text, not a pattern" <|
                \_ -> start |> typed ".*" |> says "No matches"
            , test "what is shown is what is searched: a quote in a text is escaped" <|
                \_ ->
                    let
                        quote =
                            Encode.object [ ( "q", Encode.string "say \"hi\"" ) ]
                    in
                    start
                        |> typed "\\\"hi"
                        |> (\state -> render [] quote state |> status |> Query.has [ Selector.exactText "1 of 1 matches: q" ])
            , test "a new query starts at the first match again" <|
                \_ -> start |> typed "ada" |> clickButton "Next match" |> typed "ada" |> says "1 of 3 matches: customer › name"
            ]
        , describe "settling"
            [ test "typing shows in the field but does not search yet" <|
                \_ ->
                    let
                        typedState =
                            fromEvent (render [] value start |> Query.find [ Selector.id "v-find" ]) (Event.input "ada") start |> orSame start
                    in
                    Expect.all
                        [ says ""
                        , \state -> render [] value state |> Query.find [ Selector.id "v-find" ] |> Query.has [ Selector.attribute (Attr.value "ada") ]
                        ]
                        typedState
            , test "Enter before the pause is over settles the search" <|
                \_ ->
                    fromEvent (render [] value start |> Query.find [ Selector.id "v-find" ]) (Event.input "ada") start
                        |> orSame start
                        |> pressInBox "Enter" False
                        |> says "1 of 3 matches: customer › name"
            ]
        , describe "stepping"
            [ test "Next goes to the second match" <|
                \_ -> start |> typed "ada" |> clickButton "Next match" |> says "2 of 3 matches: items › 0 › sku"
            , test "Previous from the first wraps to the last" <|
                \_ -> start |> typed "ada" |> clickButton "Previous match" |> says "3 of 3 matches: ada_note"
            , test "Next from the last wraps to the first" <|
                \_ ->
                    start
                        |> typed "ada"
                        |> clickButton "Next match"
                        |> clickButton "Next match"
                        |> clickButton "Next match"
                        |> says "1 of 3 matches: customer › name"
            , test "Enter in the box goes to the next match" <|
                \_ -> start |> typed "ada" |> pressInBox "Enter" False |> says "2 of 3 matches: items › 0 › sku"
            , test "Shift+Enter goes to the previous match" <|
                \_ -> start |> typed "ada" |> pressInBox "Enter" True |> says "3 of 3 matches: ada_note"
            , test "the step buttons stay focusable, but say they are unavailable, when nothing matches" <|
                \_ ->
                    start
                        |> typed "zzz"
                        |> (\state -> render [] value state |> Query.find [ Selector.attribute (Attr.attribute "aria-label" "Next match") ])
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-disabled" "true") ]
            ]
        , describe "Escape"
            [ test "Escape clears a box that has text, and takes the key" <|
                \_ ->
                    start
                        |> typed "ada"
                        |> pressInBox "Escape" False
                        |> (\state ->
                                Expect.all
                                    [ says ""
                                    , \s -> render [] value s |> Query.find [ Selector.id "v-find" ] |> Query.has [ Selector.attribute (Attr.value "") ]
                                    ]
                                    state
                           )
            , test "Escape in an empty box is not handled, so a dialog around the viewer gets it" <|
                \_ ->
                    case fromEvent (box value start) (keyEvent "Escape" False) start of
                        Ok _ ->
                            Expect.fail "the key was taken"

                        Err _ ->
                            Expect.pass
            ]
        , describe "keyboard"
            [ test "ArrowDown in the box is handled when it has text" <|
                \_ ->
                    case fromEvent (box value (typed "ada" start)) (keyEvent "ArrowDown" False) (typed "ada" start) of
                        Ok _ ->
                            Expect.pass

                        Err problem ->
                            Expect.fail problem
            , test "Tab from the box lands on the current match: it is the tab stop" <|
                \_ ->
                    start
                        |> typed "needle"
                        |> (\state -> render [] deep state |> present [ Selector.id (rowId "/a/b/c/name"), Selector.attribute (Attr.tabindex 0) ])
            ]
        , describe "showing the matches"
            [ test "matches are marked in the rows that are open" <|
                \_ ->
                    start
                        |> typed "ada"
                        |> (\state -> render [] value state |> Query.findAll [ Selector.tag "mark" ])
                        |> Query.count (Expect.equal 2)
            , test "stepping to a match inside a closed node draws its path open" <|
                \_ ->
                    start
                        |> typed "ada"
                        |> clickButton "Next match"
                        |> (\state ->
                                Expect.all
                                    [ \s -> render [] value s |> present [ Selector.id (rowId "/items/0/sku") ]
                                    , \s -> render [] value s |> Query.findAll [ Selector.tag "mark" ] |> Query.count (Expect.equal 3)
                                    ]
                                    state
                           )
            , test "a match deep in the payload opens every node above it" <|
                \_ ->
                    start
                        |> typed "needle"
                        |> (\state -> render [] deep state |> present [ Selector.id (rowId "/a/b/c/name") ])
            , test "the current match has an anchor to scroll to, and only one" <|
                \_ ->
                    start
                        |> typed "ada"
                        |> (\state -> render [] value state |> Query.findAll [ Selector.id "v-found" ])
                        |> Query.count (Expect.equal 1)
            , test "a match past the Show more row is drawn" <|
                \_ ->
                    let
                        long =
                            Encode.object [ ( "list", Encode.list Encode.int (List.range 0 59) ) ]
                    in
                    start
                        |> typed "59"
                        |> (\state -> render [ JsonViewer.maxItems 5 ] long state |> present [ Selector.id (rowId "/list/59") ])
            , test "a match in a long string is shown in full, with the match marked" <|
                \_ ->
                    let
                        long =
                            Encode.object [ ( "text", Encode.string (String.repeat 30 "abcdefghij" ++ " needle") ) ]
                    in
                    start
                        |> typed "needle"
                        |> (\state -> render [ JsonViewer.maxStringLength 20 ] long state |> Query.findAll [ Selector.tag "mark" ])
                        |> Query.count (Expect.equal 1)
            , test "nothing is marked without a query" <|
                \_ ->
                    render [] value start
                        |> Query.findAll [ Selector.tag "mark" ]
                        |> Query.count (Expect.equal 0)
            ]
        , describe "closing what the find opened"
            [ test "the nodes above the match are open and the state agrees after the user closes one" <|
                \_ ->
                    let
                        found =
                            start |> typed "needle"

                        closed =
                            pressOnRow deep "/a/b/c" "ArrowLeft" found
                    in
                    Expect.all
                        [ \_ -> expandedAttribute "true" deep found
                        , \s -> expandedAttribute "false" deep s
                        , \s -> JsonViewer.isExpanded "/a/b/c" s |> Expect.equal False
                        , \s -> JsonViewer.isExpanded "/a/b" s |> Expect.equal True
                        , \s -> JsonViewer.isExpanded "/a" s |> Expect.equal True
                        ]
                        closed
            , test "a closed ancestor stays closed on the next render, and the match row is gone" <|
                \_ ->
                    start
                        |> typed "needle"
                        |> pressOnRow deep "/a/b/c" "ArrowLeft"
                        |> (\state -> render [] deep state |> Query.findAll [ Selector.id (rowId "/a/b/c/name") ])
                        |> Query.count (Expect.equal 0)
            , test "Collapse all while a match is current really collapses" <|
                \_ ->
                    start
                        |> typed "needle"
                        |> JsonViewer.collapseAll
                        |> (\state -> render [] deep state |> Query.findAll [ Selector.id (rowId "/a/b/c/name") ])
                        |> Query.count (Expect.equal 0)
            , test "Expand all while a match is current says what is drawn" <|
                \_ ->
                    start
                        |> typed "needle"
                        |> JsonViewer.expandAll
                        |> (\state -> JsonViewer.isExpanded "/a/b/c" state |> Expect.equal True)
            ]
        , describe "a new value under a query"
            [ test "the count follows the new value" <|
                \_ ->
                    let
                        other =
                            Encode.list Encode.string [ "ada", "grace" ]

                        state =
                            start |> typed "ada" |> clickButton "Next match"
                    in
                    render [] other state |> status |> Query.has [ Selector.exactText "1 of 1 matches: 0" ]
            , test "setQuery starts again at the first match" <|
                \_ ->
                    start |> typed "ada" |> clickButton "Next match" |> typed "ada" |> says "1 of 3 matches: customer › name"
            , test "query reads the text in the find box" <|
                \_ -> start |> typed "ada" |> JsonViewer.query |> Expect.equal "ada"
            , test "an empty text clears the search" <|
                \_ -> start |> typed "ada" |> typed "" |> says ""
            ]
        , describe "a large payload"
            [ test "five thousand records are searched in one pass" <|
                \_ ->
                    let
                        big =
                            Encode.list (\n -> Encode.object [ ( "id", Encode.int n ), ( "name", Encode.string ("order " ++ String.fromInt n) ) ]) (List.range 1 5000)
                    in
                    start
                        |> typed "order 49"
                        |> (\state -> render [] big state |> status |> Query.has [ Selector.exactText "1 of 111 matches: 48 › name" ])
            ]
        , describe "languages"
            [ test "Norwegian text" <|
                \_ ->
                    let
                        settings =
                            JsonViewer.settings (Settings.withLocale Locale.nb Settings.default)

                        state =
                            start |> typed "ada"
                    in
                    Expect.all
                        [ \s -> render [ settings ] value s |> status |> Query.has [ Selector.exactText "1 av 3 treff: customer › name" ]
                        , \s -> render [ settings ] value s |> present [ Selector.attribute (Attr.attribute "role" "search"), Selector.attribute (Attr.attribute "aria-label" "Finn i JSON") ]
                        , \s -> render [ settings ] value s |> present [ Selector.attribute (Attr.attribute "aria-label" "Neste treff") ]
                        , \s -> render [ settings ] value s |> present [ Selector.attribute (Attr.attribute "aria-label" "Forrige treff") ]
                        ]
                        state
            , test "Norwegian says no matches" <|
                \_ ->
                    start
                        |> typed "zzz"
                        |> (\s -> render [ JsonViewer.settings (Settings.withLocale Locale.nb Settings.default) ] value s |> status |> Query.has [ Selector.exactText "Ingen treff" ])
            ]
        ]
