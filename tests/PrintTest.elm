module PrintTest exposing (suite)

import Expect
import Html
import Html.Attributes as Attr
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Print as Print
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = PrintClicked


suite : Test
suite =
    describe "Klar.Print"
        [ test "portrait page renders orientation class, toolbar, back link, and localized print button" <|
            \_ ->
                Print.page
                    [ Print.orientation Print.Portrait
                    , Print.back (Link.internal "#/invoices") "Back"
                    , Print.onPrint PrintClicked
                    , Print.actions [ Html.text "Export" ]
                    , Print.settings (Settings.withLocale Locale.nb Settings.default)
                    ]
                    [ Html.text "Invoice #1" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.class "klar-print", S.class "klar-print--portrait" ]
                        , Query.has [ S.class "klar-print__bar" ]
                        , Query.has [ S.tag "a", S.attribute (Attr.href "#/invoices"), S.text "Back" ]
                        , Query.has [ S.tag "button", S.id "print-now", S.text "Skriv ut" ]
                        , Query.has [ S.text "Export" ]
                        , Query.has [ S.tag "main", S.class "klar-print__doc", S.text "Invoice #1" ]
                        ]
        , test "landscape page without bar omits klar-print__bar" <|
            \_ ->
                Print.page [ Print.orientation Print.Landscape ] [ Html.text "Wide report" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.class "klar-print--landscape" ]
                        , Query.hasNot [ S.class "klar-print__bar" ]
                        ]
        , test "visibility and page-break helpers emit expected classes" <|
            \_ ->
                Html.div []
                    [ Print.hide [ Html.text "Screen only" ]
                    , Print.only [ Html.text "Paper only" ]
                    , Print.breakBefore [ Html.text "Next page" ]
                    , Print.breakAfter [ Html.text "After page" ]
                    , Print.keepTogether [ Html.text "Block" ]
                    ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.class "klar-print__hide", S.text "Screen only" ]
                        , Query.has [ S.class "klar-print__only", S.text "Paper only" ]
                        , Query.has [ S.class "klar-print__break-before", S.text "Next page" ]
                        , Query.has [ S.class "klar-print__break-after", S.text "After page" ]
                        , Query.has [ S.class "klar-print__keep", S.text "Block" ]
                        ]
        , test "table, caption, and row render semantic printable markup" <|
            \_ ->
                Print.table "Lines"
                    [ Print.caption "Invoice lines"
                    , Html.tbody [] [ Print.row [ Html.td [] [ Html.text "Widget" ] ] ]
                    ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.tag "table", S.class "klar-print__table", S.attribute (Attr.attribute "aria-label" "Lines") ]
                        , Query.has [ S.tag "caption", S.class "klar-print__caption", S.text "Invoice lines" ]
                        , Query.has [ S.tag "tr", S.class "klar-print__row", S.text "Widget" ]
                        ]
        ]
