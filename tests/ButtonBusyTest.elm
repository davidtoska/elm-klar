module ButtonBusyTest exposing (suite)

import Expect
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Link as Link
import Support.Css as Css
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Button busy width"
        [ test "the label stays in the DOM while busy, and the button is still aria-busy" <|
            \_ ->
                Button.view [ Button.loading True ] "Save"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "aria-busy" "true") ]
                        , Query.find [ Selector.class "klar-button__label" ] >> Query.has [ Selector.text "Save" ]
                        ]
        , test "without an icon the spinner is laid over the label" <|
            \_ ->
                Button.view [ Button.loading True ] "Save"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-button--spin-over" ]
                        , Query.find [ Selector.class "klar-button__spinner" ] >> Query.has [ Selector.class "klar-spinner" ]
                        ]
        , test "with an icon the spinner replaces the icon as before" <|
            \_ ->
                Button.view [ Button.loading True, Button.icon Icon.plus ] "Save"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-button--loading" ]
                        , Query.findAll [ Selector.class "klar-button__spinner" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.class "klar-spinner" ] >> Query.count (Expect.equal 1)
                        ]
        , test "a button that is not busy has no overlay" <|
            \_ ->
                Button.view [] "Save"
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-button__spinner" ]
                    |> Query.count (Expect.equal 0)
        , test "the overlaid spinner is hidden from screen readers and the label is not" <|
            \_ ->
                Button.view [ Button.loading True ] "Save"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.class "klar-button__spinner" ]
                            >> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                        , Query.find [ Selector.class "klar-button__label" ]
                            >> Query.hasNot [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                        , Query.findAll [ Selector.class "klar-spinner" ] >> Query.count (Expect.equal 1)
                        ]
        , test "a trailing icon alone still gets the overlay (there is no leading icon to swap)" <|
            \_ ->
                Button.view [ Button.loading True, Button.iconRight Icon.chevronDown ] "Export"
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-button--spin-over" ]
        , test "a busy link gets the overlay too" <|
            \_ ->
                Button.view [ Button.loading True, Button.href (Link.internal "#/orders") ] "Orders"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-button--spin-over" ]
                        , Query.find [ Selector.class "klar-button__label" ] >> Query.has [ Selector.text "Orders" ]
                        ]
        , test "an icon-only button swaps its icon, with no overlay" <|
            \_ ->
                Button.iconOnly [ Button.loading True ] Icon.refresh "Reload"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.class "klar-button--spin-over" ]
                        , Query.findAll [ Selector.class "klar-button__spinner" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.class "klar-spinner" ] >> Query.count (Expect.equal 1)
                        ]
        , describe "the stylesheet"
            [ test "the busy button is the containing block of the spinner" <|
                \_ ->
                    Css.rules
                        |> String.contains ".klar-button--spin-over{position: relative}"
                        |> Expect.equal True
            , test "everything but the spinner keeps its room at opacity 0 (never visibility: hidden)" <|
                \_ ->
                    Expect.all
                        [ String.contains "{opacity: 0}" >> Expect.equal True
                        , String.contains "visibility: hidden" >> Expect.equal False
                        ]
                        (ruleOf ".klar-button--spin-over > :not(.klar-button__spinner)")
            , test "the spinner is laid over the whole button, centred, and lets clicks through" <|
                \_ ->
                    ruleOf ".klar-button__spinner"
                        |> Expect.all
                            [ String.contains "position: absolute" >> Expect.equal True
                            , String.contains "inset: 0" >> Expect.equal True
                            , String.contains "align-items: center" >> Expect.equal True
                            , String.contains "justify-content: center" >> Expect.equal True
                            , String.contains "pointer-events: none" >> Expect.equal True
                            ]
            ]
        ]


{-| The first top-level rule of the stylesheet whose selector is exactly this one,
with its selector (`""` when there is none).
-}
ruleOf : String -> String
ruleOf selector =
    String.lines Css.rules
        |> List.concatMap (String.split "}")
        |> List.filter (\r -> String.startsWith (selector ++ "{") r)
        |> List.head
        |> Maybe.withDefault ""
        |> (\r -> r ++ "}")
