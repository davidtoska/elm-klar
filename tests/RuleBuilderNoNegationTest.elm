module RuleBuilderNoNegationTest exposing (suite)

{-| `RuleBuilder.noNegation` leaves out the "Not" checkbox of the groups; a group
that is negated anyway (`setRule`) keeps its checked box, and unchecking it takes
the negation away. The "Import JSON" panel refuses a negated rule. It works the
same through `Form.ruleBuilder`.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Klar.Rule as Rule exposing (Rule)
import Klar.RuleBuilder as RuleBuilder
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Order =
    { category : String }


orderFields : List (Rule.Field Order)
orderFields =
    [ Rule.textField "category" "Category" .category ]


nested : Rule
nested =
    Rule.allOf
        [ Rule.when "category" Rule.Is [ "books" ]
        , Rule.anyOf [ Rule.when "category" Rule.Is [ "games" ] ]
        ]


{-| The id of the nested group of `nested` once it is in a builder.
-}
nestedGroupId : Int
nestedGroupId =
    case RuleBuilder.rule (RuleBuilder.init "scope" |> RuleBuilder.setRule nested) of
        Rule.GroupRule root ->
            root.children
                |> List.filterMap
                    (\child ->
                        case child of
                            Rule.GroupRule group ->
                                Just group.id

                            Rule.ConditionRule _ ->
                                Nothing
                    )
                |> List.head
                |> Maybe.withDefault -1

        Rule.ConditionRule _ ->
            -1


builder : List (RuleBuilder.Attribute Order RuleBuilder.Msg) -> RuleBuilder.State -> Html RuleBuilder.Msg
builder attributes state =
    RuleBuilder.view identity (RuleBuilder.fields orderFields :: attributes) state


notBoxes : Html msg -> Query.Multiple msg
notBoxes html =
    html |> Query.fromHtml |> Query.findAll [ Selector.class "klar-rules__negate" ]


{-| Simulates an event on the element with this id and applies the message.
-}
act : List (RuleBuilder.Attribute Order RuleBuilder.Msg) -> String -> ( String, Encode.Value ) -> RuleBuilder.State -> Result String RuleBuilder.State
act attributes domId event state =
    builder attributes state
        |> Query.fromHtml
        |> Query.find [ Selector.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> RuleBuilder.update msg state |> Tuple.first)


importRule : List (RuleBuilder.Attribute Order RuleBuilder.Msg) -> String -> Result String RuleBuilder.State
importRule attributes text =
    Ok (RuleBuilder.init "scope")
        |> Result.andThen (act attributes "scope-import-toggle" Event.click)
        |> Result.andThen (act attributes "scope-import" (Event.input text))
        |> Result.andThen
            (\state ->
                builder attributes state
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "scope-import-panel" ]
                    |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Apply" ] ]
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> Result.map (\msg -> RuleBuilder.update msg state |> Tuple.first)
            )


negatedJson : String
negatedJson =
    """{"type":"group","combinator":"all","not":true,"children":[{"type":"condition","field":"category","operator":"is","values":["books"]}]}"""



-- A form with one rule, for Form.ruleBuilder


type alias FormFields =
    { conditions : Form.Field Rule }


type alias FormValues =
    { conditions : Maybe Rule }


ruleFields : List (Rule.Field ())
ruleFields =
    [ Rule.textField "category" "Category" (always "") ]


form : Form.Form () FormFields FormValues
form =
    Spec.define "scope" FormFields FormValues
        |> Spec.with (Spec.conditions "Conditions" ruleFields)
        |> Spec.build


suite : Test
suite =
    describe "RuleBuilder.noNegation"
        [ test "every group has a Not box by default" <|
            \_ ->
                builder [] (RuleBuilder.init "scope" |> RuleBuilder.setRule nested)
                    |> notBoxes
                    |> Query.count (Expect.equal 2)
        , test "no group has a Not box with noNegation" <|
            \_ ->
                builder [ RuleBuilder.noNegation ] (RuleBuilder.init "scope" |> RuleBuilder.setRule nested)
                    |> Expect.all
                        [ notBoxes >> Query.count (Expect.equal 0)
                        , Query.fromHtml >> Query.findAll [ Selector.id "scope-n0-not" ] >> Query.count (Expect.equal 0)

                        -- the rest of the head stays
                        , Query.fromHtml >> Query.findAll [ Selector.id "scope-n0-toggle" ] >> Query.count (Expect.equal 1)
                        , Query.fromHtml >> Query.findAll [ Selector.id "scope-n0-combinator" ] >> Query.count (Expect.equal 1)
                        ]
        , test "a negated root keeps its checked box with noNegation" <|
            \_ ->
                builder [ RuleBuilder.noNegation ] (RuleBuilder.init "scope" |> RuleBuilder.setRule (Rule.toggleNegated 0 nested))
                    |> Expect.all
                        [ notBoxes >> Query.count (Expect.equal 1)
                        , Query.fromHtml >> Query.find [ Selector.id "scope-n0-not" ] >> Query.has [ Selector.checked True ]
                        ]
        , test "a negated nested group keeps its box, and only it" <|
            \_ ->
                builder [ RuleBuilder.noNegation ] (RuleBuilder.init "scope" |> RuleBuilder.setRule (Rule.toggleNegated nestedGroupId nested))
                    |> Expect.all
                        [ notBoxes >> Query.count (Expect.equal 1)
                        , Query.fromHtml
                            >> Query.find [ Selector.id ("scope-n" ++ String.fromInt nestedGroupId ++ "-not") ]
                            >> Query.has [ Selector.checked True ]
                        , Query.fromHtml >> Query.findAll [ Selector.id "scope-n0-not" ] >> Query.count (Expect.equal 0)
                        ]
        , test "unchecking it takes the negation away and the box goes" <|
            \_ ->
                let
                    state =
                        RuleBuilder.init "scope" |> RuleBuilder.setRule (Rule.toggleNegated 0 nested)
                in
                case act [ RuleBuilder.noNegation ] "scope-n0-not" (Event.check False) state of
                    Ok next ->
                        Expect.all
                            [ \_ -> RuleBuilder.rule next |> Expect.equal (Rule.toggleNegated 0 (RuleBuilder.rule state))
                            , \_ -> builder [ RuleBuilder.noNegation ] next |> notBoxes |> Query.count (Expect.equal 0)
                            ]
                            ()

                    Err problem ->
                        Expect.fail problem
        , test "Import JSON refuses a negated rule with noNegation" <|
            \_ ->
                case importRule [ RuleBuilder.noNegation, RuleBuilder.importJson ] negatedJson of
                    Ok next ->
                        Expect.all
                            [ \_ -> RuleBuilder.rule next |> Expect.equal Rule.emptyGroup
                            , \_ ->
                                builder [ RuleBuilder.noNegation, RuleBuilder.importJson ] next
                                    |> Query.fromHtml
                                    |> Query.has [ Selector.text "The rule negates a group" ]
                            ]
                            ()

                    Err problem ->
                        Expect.fail problem
        , test "the refusal is in Norwegian with Norwegian settings" <|
            \_ ->
                let
                    attributes =
                        [ RuleBuilder.noNegation, RuleBuilder.importJson, RuleBuilder.settings (Settings.withLocale Locale.nb Settings.default) ]
                in
                case
                    Ok (RuleBuilder.init "scope")
                        |> Result.andThen (act attributes "scope-import-toggle" Event.click)
                        |> Result.andThen (act attributes "scope-import" (Event.input negatedJson))
                        |> Result.andThen
                            (\state ->
                                builder attributes state
                                    |> Query.fromHtml
                                    |> Query.find [ Selector.id "scope-import-panel" ]
                                    |> Query.findAll [ Selector.tag "button" ]
                                    |> Query.first
                                    |> Event.simulate Event.click
                                    |> Event.toResult
                                    |> Result.map (\msg -> RuleBuilder.update msg state |> Tuple.first)
                            )
                of
                    Ok next ->
                        builder attributes next
                            |> Query.fromHtml
                            |> Query.has [ Selector.text "Regelen snur en gruppe" ]

                    Err problem ->
                        Expect.fail problem
        , test "Import JSON takes a negated rule without noNegation" <|
            \_ ->
                case importRule [ RuleBuilder.importJson ] negatedJson of
                    Ok next ->
                        builder [ RuleBuilder.importJson ] next
                            |> Query.fromHtml
                            |> Query.find [ Selector.id "scope-n0-not" ]
                            |> Query.has [ Selector.checked True ]

                    Err problem ->
                        Expect.fail problem
        , test "Form.ruleBuilder passes noNegation on" <|
            \_ ->
                let
                    state =
                        Form.init form
                in
                Expect.all
                    [ \_ ->
                        Form.ruleBuilder (Form.bind Locale.en identity form state) (Form.fields form).conditions ruleFields []
                            |> notBoxes
                            |> Query.count (Expect.equal 1)
                    , \_ ->
                        Form.ruleBuilder (Form.bind Locale.en identity form state) (Form.fields form).conditions ruleFields [ RuleBuilder.noNegation ]
                            |> notBoxes
                            |> Query.count (Expect.equal 0)
                    ]
                    ()
        ]
