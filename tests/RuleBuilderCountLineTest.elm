module RuleBuilderCountLineTest exposing (suite)

{-| A markup guard for the match count: the number and "of N matches" are in one text
element (`klar-rule-count__text`) with a single `<strong>` and no `<br>`. It does not
measure layout (that the number and the sentence share one line is CSS, `inline`, and
needs a browser to check).
-}

import Expect
import Html exposing (Html)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote exposing (Remote(..))
import Klar.RuleBuilder.Count as Count
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


count : Locale -> Maybe Int -> Html ()
count locale total =
    Count.view { locale = locale, count = Loaded 1482, total = total, onRetry = Nothing, retryId = "c-retry", classes = [] }


oneLine : String -> Locale -> Maybe Int -> Test
oneLine name locale total =
    test name <|
        \_ ->
            count locale total
                |> Query.fromHtml
                |> Query.find [ Selector.class "klar-rule-count__text" ]
                |> Expect.all
                    [ Query.findAll [ Selector.tag "strong" ] >> Query.count (Expect.equal 1)
                    , Query.findAll [ Selector.tag "br" ] >> Query.count (Expect.equal 0)
                    ]


suite : Test
suite =
    describe "RuleBuilder match count markup (one text element, no line break)"
        [ oneLine "English with a total" Locale.en (Just 3000)
        , oneLine "Norwegian with a total" Locale.nb (Just 3000)
        , oneLine "English without a total" Locale.en Nothing
        , test "the whole sentence is in the one text element" <|
            \_ ->
                count Locale.en (Just 3000)
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-rule-count__text" ]
                    |> Query.has [ Selector.text "of 3,000 matches" ]
        , test "the Norwegian sentence is in the one text element" <|
            \_ ->
                count Locale.nb (Just 3000)
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-rule-count__text" ]
                    |> Query.has [ Selector.text "av 3" ]
        ]
