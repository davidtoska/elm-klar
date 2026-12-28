module PaginationLowerBoundTest exposing (suite)

{-| The internal `lowerBound` of `Klar.Pagination`: the total is the least there can
be (a server that does not count), so no page is called the last one.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Internal.Pagination as Core
import Klar.Locale as Locale
import Klar.Pagination as Pagination
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Klar.Pagination with a lower bound for a total"
        [ lowerBoundTests
        , countedTests
        ]


type Msg
    = PageChanged Int


{-| Page 1 of 50 rows, with at least one row after it (51).
-}
pager : List (Pagination.Attribute Msg) -> Html Msg
pager attributes =
    Pagination.view
        ([ Pagination.id "p", Pagination.onPage PageChanged, Pagination.jumpToPage ] ++ attributes)
        { page = 1, pageSize = 50, total = 51 }


ariaLabelled : String -> List Selector
ariaLabelled label =
    [ Selector.attribute (Attr.attribute "aria-label" label) ]


ariaDisabled : Selector
ariaDisabled =
    Selector.attribute (Attr.attribute "aria-disabled" "true")


summary : List Selector
summary =
    [ Selector.class "klar-pagination__summary" ]


jumpTo : String -> Html Msg -> Result String Msg
jumpTo value html =
    Query.fromHtml html
        |> Query.find [ Selector.id "p-jump" ]
        |> Event.simulate (Event.custom "change" (Encode.object [ ( "target", Encode.object [ ( "value", Encode.string value ) ] ) ]))
        |> Event.toResult


norwegian : Pagination.Attribute msg
norwegian =
    Pagination.settings (Settings.withLocale Locale.nb Settings.default)


lowerBoundTests : Test
lowerBoundTests =
    let
        bounded =
            pager [ Core.lowerBound ]
    in
    describe "lowerBound"
        [ test "the range says 'of more than', never the guessed total" <|
            \_ ->
                Query.fromHtml bounded
                    |> Query.find summary
                    |> Query.has [ Selector.text "1–50 of more than 50" ]
        , test "the same in Norwegian" <|
            \_ ->
                Query.fromHtml (pager [ Core.lowerBound, norwegian ])
                    |> Query.find summary
                    |> Query.has [ Selector.text "1–50 av flere enn 50" ]
        , test "a custom range text cannot say 'more than', so the own words win" <|
            \_ ->
                Query.fromHtml (pager [ Pagination.rangeText (\_ _ total -> String.fromInt total ++ " in all"), Core.lowerBound ])
                    |> Query.find summary
                    |> Query.has [ Selector.text "1–50 of more than 50" ]
        , test "'Last page' is aria-disabled" <|
            \_ ->
                Query.fromHtml bounded
                    |> Query.find (ariaLabelled "Last page")
                    |> Query.has [ ariaDisabled ]
        , test "'Next page' still reaches the page known to exist" <|
            \_ ->
                Query.fromHtml bounded
                    |> Query.find (ariaLabelled "Next page")
                    |> Event.simulate Event.click
                    |> Event.expect (PageChanged 2)
        , test "the page numbers end in a gap after the next page" <|
            \_ ->
                Query.fromHtml bounded
                    |> Query.find [ Selector.class "klar-pagination__pages" ]
                    |> Query.children []
                    |> Query.index -1
                    |> Query.has [ Selector.class "klar-pagination__gap" ]
        , test "page 2 is still a button" <|
            \_ ->
                Query.fromHtml bounded
                    |> Query.findAll (ariaLabelled "Page 2")
                    |> Query.count (Expect.equal 1)
        , test "'Go to page' has no maximum" <|
            \_ ->
                Query.fromHtml bounded
                    |> Query.findAll [ Selector.id "p-jump", Selector.attribute (Attr.max "2") ]
                    |> Query.count (Expect.equal 0)
        , test "'Go to page' sends a page past the known ones as typed" <|
            \_ -> Expect.equal (Ok (PageChanged 9)) (jumpTo "9" bounded)
        , test "'Go to page' still sends at least page 1" <|
            \_ -> Expect.equal (Ok (PageChanged 1)) (jumpTo "-3" bounded)
        , test "'Go to page' is offered with a single known page" <|
            \_ ->
                Pagination.view [ Pagination.id "p", Pagination.onPage PageChanged, Pagination.jumpToPage, Core.lowerBound ]
                    { page = 1, pageSize = 50, total = 20 }
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.id "p-jump" ]
                    |> Query.count (Expect.equal 1)
        ]


{-| Without `lowerBound` nothing changes: the total is a count.
-}
countedTests : Test
countedTests =
    let
        counted =
            pager []
    in
    describe "a counted total (the default)"
        [ test "the range says the count" <|
            \_ ->
                Query.fromHtml counted
                    |> Query.find summary
                    |> Query.has [ Selector.text "1–50 of 51" ]
        , test "'Last page' goes to the last page" <|
            \_ ->
                Query.fromHtml counted
                    |> Query.find (ariaLabelled "Last page")
                    |> Event.simulate Event.click
                    |> Event.expect (PageChanged 2)
        , test "no gap after the last page" <|
            \_ ->
                Query.fromHtml counted
                    |> Query.findAll [ Selector.class "klar-pagination__gap" ]
                    |> Query.count (Expect.equal 0)
        , test "'Go to page' has the last page as its maximum" <|
            \_ ->
                Query.fromHtml counted
                    |> Query.findAll [ Selector.id "p-jump", Selector.attribute (Attr.max "2") ]
                    |> Query.count (Expect.equal 1)
        , test "'Go to page' sends a page past the end as the last page" <|
            \_ -> Expect.equal (Ok (PageChanged 2)) (jumpTo "9" counted)
        ]
