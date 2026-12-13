module SearchInputTest exposing (suite)

{-| The busy state of `Klar.SearchInput`. The field shows only that a search is
on its way; the failure, no hits and old hits belong to the component that draws
the hits (Table, ListItem, RemoteView), so the field never draws them.
-}

import Expect exposing (Expectation)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Locale as Locale
import Klar.SearchInput as SearchInput
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type Msg
    = Search SearchInput.Msg


field : SearchInput.State
field =
    SearchInput.init "search"


view : List (SearchInput.Attribute Msg) -> Html Msg
view attributes =
    SearchInput.view Search attributes field


attr : String -> String -> Selector
attr name value =
    Selector.attribute (Attr.attribute name value)


count : Int -> List Selector -> Html Msg -> Expectation
count n find html =
    html |> Query.fromHtml |> Query.findAll find |> Query.count (Expect.equal n)


status : List Selector
status =
    [ attr "role" "status" ]


suite : Test
suite =
    describe "Klar.SearchInput busy"
        [ test "busy draws the spinner in the field and says \"Searching ...\"" <|
            \_ ->
                view [ SearchInput.busy True ]
                    |> Expect.all
                        [ count 1 [ Selector.class "klar-search__spinner" ]
                        , \html -> html |> Query.fromHtml |> Query.find status |> Query.has [ Selector.text "Searching ..." ]
                        ]
        , test "not busy: no spinner, and the status is there but silent" <|
            \_ ->
                view [ SearchInput.busy False ]
                    |> Expect.all
                        [ count 0 [ Selector.class "klar-search__spinner" ]
                        , count 1 status
                        , \html -> html |> Query.fromHtml |> Query.find status |> Query.hasNot [ Selector.text "Searching ..." ]
                        ]
        , test "the default is not busy" <|
            \_ -> view [] |> count 0 [ Selector.class "klar-search__spinner" ]
        , test "the status is the same single element busy or not, so the first search is read out" <|
            \_ ->
                Expect.all
                    [ \_ -> view [ SearchInput.busy True ] |> count 1 status
                    , \_ -> view [ SearchInput.busy False ] |> count 1 status
                    ]
                    ()
        , test "the last busy wins" <|
            \_ -> view [ SearchInput.busy True, SearchInput.busy False ] |> count 0 [ Selector.class "klar-search__spinner" ]
        , test "the announcement follows the language of the settings" <|
            \_ ->
                view [ SearchInput.busy True, SearchInput.settings (Settings.withLocale Locale.nb Settings.default) ]
                    |> Query.fromHtml
                    |> Query.find status
                    |> Query.has [ Selector.text "Søker ..." ]
        , test "the spinner takes the place of the shortcut keys" <|
            \_ ->
                Expect.all
                    [ \_ -> view [ SearchInput.shortcut (Shortcut.char '/'), SearchInput.busy True ] |> count 0 [ Selector.class "klar-search__keys" ]
                    , \_ -> view [ SearchInput.shortcut (Shortcut.char '/'), SearchInput.busy False ] |> count 1 [ Selector.class "klar-search__keys" ]
                    ]
                    ()
        , test "the field draws no failure and no retry of its own: that is the hits' component's" <|
            \_ ->
                view [ SearchInput.busy True ]
                    |> Expect.all
                        [ count 0 [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ]
                        , count 0 [ attr "role" "alert" ]
                        ]
        ]
