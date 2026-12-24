module RuleBuilderEmptyTextTest exposing (suite)

{-| `RuleBuilder.emptyText` names what an empty rule lets through: it replaces the
whole line of the empty builder and "All rows" in the summary, in both languages; a
rule with only incomplete conditions shows it in the summary, and a rule with a
complete condition, or a filled in one the fields do not know, keeps its sentence.
-}

import Expect
import Html exposing (Html)
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Rule)
import Klar.RuleBuilder as RuleBuilder
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Service =
    { name : String }


serviceFields : List (Rule.Field Service)
serviceFields =
    [ Rule.textField "service" "Service" .name ]


builder : Locale -> List (RuleBuilder.Attribute Service ()) -> Rule -> Html ()
builder locale attributes rule =
    RuleBuilder.view (\_ -> ())
        ([ RuleBuilder.fields serviceFields, RuleBuilder.settings (Settings.withLocale locale Settings.default) ] ++ attributes)
        (RuleBuilder.init "scope" |> RuleBuilder.setRule rule)


emptyLine : Html () -> Query.Single ()
emptyLine html =
    html |> Query.fromHtml |> Query.find [ Selector.class "klar-rules__empty" ]


summary : Html () -> Query.Single ()
summary html =
    html |> Query.fromHtml |> Query.find [ Selector.class "klar-rules__sentence" ]


noValueYet : Rule
noValueYet =
    Rule.allOf [ Rule.when "service" Rule.Is [] ]


oneService : Rule
oneService =
    Rule.allOf [ Rule.when "service" Rule.Is [ "checkout" ] ]


suite : Test
suite =
    describe "RuleBuilder.emptyText"
        [ test "the empty builder reads the built-in words without it" <|
            \_ ->
                builder Locale.en [] Rule.emptyGroup
                    |> Expect.all
                        [ emptyLine >> Query.has [ Selector.text "No conditions yet. Every row is included." ]
                        , summary >> Query.has [ Selector.text "All rows" ]
                        ]
        , test "the empty builder and the summary read the given text (English)" <|
            \_ ->
                builder Locale.en [ RuleBuilder.emptyText "Every service is watched" ] Rule.emptyGroup
                    |> Expect.all
                        [ emptyLine >> Query.has [ Selector.text "Every service is watched" ]
                        , emptyLine >> Query.hasNot [ Selector.text "No conditions yet" ]
                        , summary >> Query.has [ Selector.text "Every service is watched" ]
                        , summary >> Query.hasNot [ Selector.text "All rows" ]
                        ]
        , test "the empty builder and the summary read the given text (Norwegian)" <|
            \_ ->
                builder Locale.nb [ RuleBuilder.emptyText "Alle tjenester følges" ] Rule.emptyGroup
                    |> Expect.all
                        [ emptyLine >> Query.has [ Selector.text "Alle tjenester følges" ]
                        , emptyLine >> Query.hasNot [ Selector.text "Ingen regler" ]
                        , summary >> Query.has [ Selector.text "Alle tjenester følges" ]
                        , summary >> Query.hasNot [ Selector.text "Alle rader" ]
                        ]
        , test "a rule with a complete condition keeps its own sentence" <|
            \_ ->
                builder Locale.en [ RuleBuilder.emptyText "Every service is watched" ] oneService
                    |> summary
                    |> Expect.all
                        [ Query.hasNot [ Selector.text "Every service is watched" ]
                        , Query.has [ Selector.text "Service" ]
                        ]
        , test "a rule with only a condition with no value: no empty line, the summary reads the text" <|
            \_ ->
                builder Locale.en [ RuleBuilder.emptyText "Every service is watched" ] noValueYet
                    |> Expect.all
                        [ Query.fromHtml >> Query.findAll [ Selector.class "klar-rules__empty" ] >> Query.count (Expect.equal 0)
                        , summary >> Query.has [ Selector.text "Every service is watched" ]
                        ]
        , test "a filled in condition the fields do not know is written and marked, not the text" <|
            \_ ->
                builder Locale.en [ RuleBuilder.emptyText "Every service is watched" ] (Rule.allOf [ Rule.when "region" Rule.Is [ "north" ] ])
                    |> summary
                    |> Expect.all
                        [ Query.hasNot [ Selector.text "Every service is watched" ]
                        , Query.has [ Selector.text "(unknown condition, not applied)" ]
                        ]
        ]
