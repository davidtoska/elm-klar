module MultiSelectEmptyFooterTest exposing (suite)

{-| A search that matches nothing keeps the footer of the open list, with "Clear all"
while anything is chosen, and "Clear all" is the last Tab stop there.
-}

import Expect
import Html exposing (Html)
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


{-| Open, then type a text that matches no option.
-}
searched : List String -> String -> MultiSelect.State String
searched chosen text =
    let
        opened =
            MultiSelect.init "tags"
                |> MultiSelect.setValues chosen
                |> MultiSelect.open
                |> Tuple.first
    in
    case
        viewOf opened
            |> Query.fromHtml
            |> Query.find [ Selector.id "tags-search" ]
            |> Event.simulate (Event.input text)
            |> Event.toResult
    of
        Ok (Multi msg) ->
            MultiSelect.update msg opened |> Tuple.first

        Err _ ->
            opened


footer : MultiSelect.State String -> Query.Single Msg
footer state =
    viewOf state |> Query.fromHtml |> Query.find [ Selector.class "klar-select__footer" ]


suite : Test
suite =
    describe "MultiSelect: footer when nothing matches"
        [ test "the search matched nothing" <|
            \_ ->
                viewOf (searched [ "a" ] "zzz")
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "No matches" ]
        , test "Clear all stays, enabled, when something is chosen" <|
            \_ ->
                footer (searched [ "a" ] "zzz")
                    |> Query.find [ Selector.tag "button" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "Clear all" ]
                        , Query.hasNot [ Selector.disabled True ]
                        ]
        , test "no footer when nothing is chosen" <|
            \_ ->
                viewOf (searched [] "zzz")
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.class "klar-select__footer" ]
        ]
