module FilterBarNamesTest exposing (suite)

{-| The accessible names and the documented DOM ids of the condition editor
in `Klar.RuleBuilder` (numbered by the condition's place in its group) and in
the `Klar.FilterBar` editor (one editor at a time, so no number), in English
and Norwegian Bokmål.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.FilterBar as FilterBar
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Combinator(..), Operator(..), Rule(..))
import Klar.RuleBuilder as RuleBuilder
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


fields : List (Rule.Field ())
fields =
    [ Rule.numberField "quantity" "Quantity" (always Nothing)
    , Rule.choiceField "status" "Status" [ { value = "open", label = "Open" }, { value = "paid", label = "Paid" } ] (always "")
    ]


rule : Rule
rule =
    GroupRule
        { id = 0
        , combinator = All
        , negated = False
        , children =
            [ ConditionRule { id = 1, field = "quantity", operator = Between, values = [ "1", "5" ] }
            , ConditionRule { id = 2, field = "status", operator = Is, values = [ "open" ] }
            , GroupRule
                { id = 3
                , combinator = Any
                , negated = False
                , children =
                    [ ConditionRule { id = 4, field = "status", operator = IsAnyOf, values = [ "open", "paid" ] } ]
                }
            ]
        }


builder : Locale -> Html RuleBuilder.Msg
builder locale =
    RuleBuilder.view identity
        [ RuleBuilder.fields fields
        , RuleBuilder.settings (Settings.withLocale locale Settings.default)
        ]
        (RuleBuilder.init "pr" |> RuleBuilder.setRule rule)


{-| The label element of the control with this id names it, and says this.
-}
labelled : String -> String -> Html msg -> Expect.Expectation
labelled id name html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.id (id ++ "-label") ]
        |> Query.has [ Selector.tag "label", Selector.attribute (Attr.for id), Selector.text name ]


openedBar : Locale -> Result String FilterBar.State
openedBar locale =
    let
        state =
            FilterBar.init "bar" |> FilterBar.setRule (Rule.allOf [ Rule.is "status" "paid" ])
    in
    bar locale state
        |> Query.fromHtml
        |> Query.find [ Selector.id "bar-chip-1" ]
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> FilterBar.update msg state |> Tuple.first)


bar : Locale -> FilterBar.State -> Html FilterBar.Msg
bar locale state =
    FilterBar.view identity
        [ FilterBar.fields fields
        , FilterBar.settings (Settings.withLocale locale Settings.default)
        ]
        state


suite : Test
suite =
    describe "The names and ids of the condition editor"
        [ describe "RuleBuilder"
            [ test "field, operator and value are named with the condition's number" <|
                \_ ->
                    builder Locale.en
                        |> Expect.all
                            [ labelled "pr-n2-field" "Field, condition 2"
                            , labelled "pr-n2-op" "Operator, condition 2"
                            , labelled "pr-n2-v0" "Value, condition 2"
                            ]
            , test "the two values of between are From and To" <|
                \_ ->
                    builder Locale.en
                        |> Expect.all
                            [ labelled "pr-n1-field" "Field, condition 1"
                            , labelled "pr-n1-v0" "From, condition 1"
                            , labelled "pr-n1-v1" "To, condition 1"
                            ]
            , test "the names follow the language of settings" <|
                \_ ->
                    builder Locale.nb
                        |> Expect.all
                            [ labelled "pr-n2-field" "Felt, betingelse 2"
                            , labelled "pr-n2-op" "Operator, betingelse 2"
                            , labelled "pr-n2-v0" "Verdi, betingelse 2"
                            , labelled "pr-n1-v1" "Til, betingelse 1"
                            ]
            , test "the condition group keeps its name" <|
                \_ ->
                    builder Locale.en
                        |> Query.fromHtml
                        |> Query.find [ Selector.id "pr-n2" ]
                        |> Query.has [ Selector.attribute (Attr.attribute "role" "group"), Selector.attribute (Attr.attribute "aria-label" "Condition 2 of 3") ]
            , test "in a nested group the number starts again, and the group has the documented name" <|
                \_ ->
                    builder Locale.en
                        |> Expect.all
                            [ labelled "pr-n4-field" "Field, condition 1"
                            , \html ->
                                html
                                    |> Query.fromHtml
                                    |> Query.find [ Selector.id "pr-n3" ]
                                    |> Query.has [ Selector.attribute (Attr.attribute "role" "group"), Selector.attribute (Attr.attribute "aria-label" "Group 3: any of the following") ]
                            , \html ->
                                html
                                    |> Query.fromHtml
                                    |> Query.find [ Selector.id "pr-n0" ]
                                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "All of the following") ]
                            ]
            , test "the values of is any of are Values" <|
                \_ ->
                    builder Locale.en |> labelled "pr-n4-v0" "Values, condition 1"
            ]
        , describe "FilterBar"
            [ test "the editor's controls have the documented ids and bare names" <|
                \_ ->
                    case openedBar Locale.en of
                        Ok state ->
                            bar Locale.en state
                                |> Expect.all
                                    [ labelled "bar-draft-n1-field" "Field"
                                    , labelled "bar-draft-n1-op" "Operator"
                                    , labelled "bar-draft-n1-v0" "Value"
                                    , \html ->
                                        html
                                            |> Query.fromHtml
                                            |> Query.find [ Selector.id "bar-draft-n1-field-label" ]
                                            |> Query.hasNot [ Selector.text "condition" ]
                                    ]

                        Err problem ->
                            Expect.fail problem
            , test "in Norwegian Bokmål" <|
                \_ ->
                    case openedBar Locale.nb of
                        Ok state ->
                            bar Locale.nb state
                                |> Expect.all
                                    [ labelled "bar-draft-n1-field" "Felt"
                                    , labelled "bar-draft-n1-op" "Operator"
                                    , labelled "bar-draft-n1-v0" "Verdi"
                                    ]

                        Err problem ->
                            Expect.fail problem
            , test "a new filter's draft takes the next free id, in a dialog named Add filter" <|
                \_ ->
                    let
                        state =
                            FilterBar.init "bar" |> FilterBar.setRule (Rule.allOf [ Rule.is "status" "paid" ])
                    in
                    bar Locale.en state
                        |> Query.fromHtml
                        |> Query.find [ Selector.id "bar-add" ]
                        |> Event.simulate Event.click
                        |> Event.toResult
                        |> Result.map (\msg -> FilterBar.update msg state |> Tuple.first |> bar Locale.en)
                        |> Result.map
                            (Expect.all
                                [ labelled ("bar-draft-n" ++ String.fromInt (Rule.nextId (FilterBar.rule state)) ++ "-field") "Field"
                                , labelled "bar-draft-n2-field" "Field"
                                , \html ->
                                    html
                                        |> Query.fromHtml
                                        |> Query.find [ Selector.id "bar-popup" ]
                                        |> Query.has [ Selector.attribute (Attr.attribute "role" "dialog"), Selector.attribute (Attr.attribute "aria-label" "Add filter") ]
                                ]
                            )
                        |> Result.withDefault (Expect.fail "the editor did not open")
            , test "the editor is a dialog with the documented id" <|
                \_ ->
                    openedBar Locale.en
                        |> Result.map
                            (\state ->
                                bar Locale.en state
                                    |> Query.fromHtml
                                    |> Query.find [ Selector.id "bar-popup" ]
                                    |> Query.has [ Selector.attribute (Attr.attribute "role" "dialog"), Selector.attribute (Attr.attribute "aria-label" "Edit filter") ]
                            )
                        |> Result.withDefault (Expect.fail "the editor did not open")
            ]
        ]
