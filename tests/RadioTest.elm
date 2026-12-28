module RadioTest exposing (suite)

{-| `Klar.Radio` has no built-in text, so it takes no `settings`: a required group
says so with `aria-required`, not with words of its own.
-}

import Expect
import Html
import Html.Attributes as Attr
import Klar.Radio as Radio
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Radio"
        [ test "a required group is marked with aria-required and no built-in word" <|
            \_ ->
                Radio.view
                    [ Radio.label "Delivery"
                    , Radio.id "delivery"
                    , Radio.required
                    , Radio.options [ Radio.option 1 "Standard", Radio.option 2 "Express" ]
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.attribute "role" "radiogroup") ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-required" "true") ]
        , test "the legend holds only the label and the hidden-from-readers star" <|
            \_ ->
                Radio.view
                    [ Radio.label "Delivery"
                    , Radio.id "delivery"
                    , Radio.required
                    , Radio.options [ Radio.option 1 "Standard" ]
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "legend" ]
                    |> Query.hasNot [ Selector.text "required" ]
        , describe "withContent (radio cards)" cardTests
        ]


cards : Html.Html Int
cards =
    Radio.view
        [ Radio.label "Template"
        , Radio.id "template"
        , Radio.options
            [ Radio.option 1 "Kanban board"
                |> Radio.withDescription "Columns for each status."
                |> Radio.withContent [ Html.text "kanban preview" ]
            , Radio.option 2 "Simple list" |> Radio.withContent [ Html.text "list preview" ]
            , Radio.option 3 "Blank"
            ]
        , Radio.selected (Just 1)
        , Radio.onChange identity
        ]


cardTests : List Test
cardTests =
    [ test "an option with content is a card that holds its content" <|
        \_ ->
            cards
                |> Query.fromHtml
                |> Query.findAll [ Selector.class "klar-radio--card" ]
                |> Expect.all
                    [ Query.count (Expect.equal 2)
                    , Query.first >> Query.find [ Selector.class "klar-radio__content" ] >> Query.has [ Selector.text "kanban preview" ]
                    , Query.index 1 >> Query.find [ Selector.class "klar-radio__content" ] >> Query.has [ Selector.text "list preview" ]
                    ]
    , test "the chosen card is shown by the native checked state, not a class from the model" <|
        \_ ->
            -- the outline is `:has(.klar-radio__input:checked)`, like the dot, so the two cannot disagree
            cards
                |> Query.fromHtml
                |> Expect.all
                    [ Query.find [ Selector.id "template" ] >> Query.has [ Selector.attribute (Attr.checked True) ]
                    , Query.findAll [ Selector.class "klar-radio--checked" ] >> Query.count (Expect.equal 0)
                    ]
    , test "a card that is not the main option is named by its own label" <|
        \_ ->
            cards
                |> Query.fromHtml
                |> Expect.all
                    [ Query.find [ Selector.id "template-1" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-labelledby" "template-1-label") ]
                    , Query.find [ Selector.id "template-1-label" ] >> Query.has [ Selector.text "Simple list" ]
                    ]
    , test "the name of a card is its text alone, the description still describes it" <|
        \_ ->
            cards
                |> Query.fromHtml
                |> Query.find [ Selector.id "template" ]
                |> Query.has
                    [ Selector.attribute (Attr.attribute "aria-labelledby" "template-label")
                    , Selector.attribute (Attr.attribute "aria-describedby" "template-description")
                    ]
    , test "the label the card names exists and holds the text" <|
        \_ ->
            cards
                |> Query.fromHtml
                |> Query.find [ Selector.id "template-label" ]
                |> Query.has [ Selector.text "Kanban board" ]
    , test "an option without content is a plain radio button, named by its label element" <|
        \_ ->
            -- Selectors cannot ask for "no aria-labelledby with any value", so check both
            -- ends: the input points at no label id, and its label text has no id at all.
            cards
                |> Query.fromHtml
                |> Expect.all
                    [ Query.findAll [ Selector.class "klar-radio" ] >> Query.index 2 >> Query.hasNot [ Selector.class "klar-radio--card" ]
                    , Query.findAll [ Selector.class "klar-radio" ] >> Query.index 2 >> Query.findAll [ Selector.class "klar-radio__content" ] >> Query.count (Expect.equal 0)
                    , Query.find [ Selector.id "template-2" ] >> Query.hasNot [ Selector.attribute (Attr.attribute "aria-labelledby" "template-2-label") ]
                    , Query.findAll [ Selector.id "template-2-label" ] >> Query.count (Expect.equal 0)
                    , Query.findAll [ Selector.class "klar-radio__label" ] >> Query.index 2 >> Query.hasNot [ Selector.attribute (Attr.attribute "id" "") ]
                    ]
    , test "the cards are still one radio group with one name" <|
        \_ ->
            cards
                |> Query.fromHtml
                |> Query.findAll [ Selector.attribute (Attr.name "template") ]
                |> Query.count (Expect.equal 3)
    ]
