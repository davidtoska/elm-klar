module Page.JournalSums exposing (exampleText, viewNotices, viewPreview, viewProblems, viewToolbar, viewTotals)

{-| The parts of the journal entry grid that only read the lines: the list of problems with a
button for each cell, the sums, the VAT lines the server will post, and the text to paste.
-}

import Copy.JournalNew as Text_
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Money as Money exposing (Currency)
import Klar.Popover as Popover
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Toolbar as Toolbar
import Ledger.Balance as Balance
import Ledger.Vat as Vat
import Page.JournalLines as Lines exposing (Meta, Problem, Row)
import Route
import Ui


viewProblems : Settings -> (Int -> String -> msg) -> List Problem -> Html msg
viewProblems settings focus found =
    let
        locale =
            Settings.locale settings

        item p =
            Html.li [ Attr.style "margin" "0.25rem 0" ]
                [ Html.text (Text_.lineNumber locale p.line ++ ", " ++ Lines.columnLabel locale p.column ++ ": " ++ p.message ++ " ")
                , Button.view
                    [ Button.link
                    , Button.small
                    , Button.id ("go-" ++ String.fromInt p.row ++ "-" ++ p.column)
                    , Button.ariaLabel (Text_.goToCell locale ++ ": " ++ Text_.lineNumber locale p.line ++ ", " ++ Lines.columnLabel locale p.column)
                    , Button.onClick (focus p.row p.column)
                    , Button.settings settings
                    ]
                    (Text_.goToCell locale)
                ]
    in
    if List.isEmpty found then
        Html.text ""

    else
        Alert.viewWith
            [ Alert.tone Theme.Danger
            , Alert.title (Text_.problemsTitle locale (List.length found))
            , Alert.polite
            , Alert.id "entry-problems"
            , Alert.settings settings
            ]
            [ Html.ul [ Attr.style "margin" "0", Attr.style "padding-left" "1.25rem" ] (List.map item found) ]


{-| The notices above the header: the entry just posted (Post and new), the entry copied from,
and a chart that did not load.
-}
viewNotices : Settings -> { posted : Maybe ( Int, String ), copied : String, chartFailed : Bool, onRetry : msg } -> Html msg
viewNotices settings notices =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 2 ]
        [ case notices.posted of
            Just ( id, number ) ->
                Alert.view
                    [ Alert.tone Theme.Success
                    , Alert.polite
                    , Alert.id "entry-posted"
                    , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.href (Link.internal (Route.href (Route.JournalDetail id))), Button.settings settings ] (Text_.openEntry locale) ]
                    , Alert.settings settings
                    ]
                    (Text_.postedEntry locale number)

            Nothing ->
                Html.text ""
        , if notices.copied /= "" then
            Alert.view [ Alert.tone Theme.Info, Alert.id "entry-copied", Alert.settings settings ] (Text_.copiedFrom locale notices.copied)

          else
            Html.text ""
        , if notices.chartFailed then
            Alert.view
                [ Alert.tone Theme.Danger
                , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.onClick notices.onRetry, Button.settings settings ] (Text_.retry locale) ]
                , Alert.settings settings
                ]
                (Text_.chartFailed locale)

          else
            Html.text ""
        ]


{-| The buttons above the grid and the popover with the text to paste.
-}
viewToolbar :
    Settings
    ->
        { add : msg
        , remove : msg
        , balance : msg
        , nothingUsed : Bool
        , toMsg : Popover.Msg -> msg
        , example : Popover.State
        , exampleText : String
        }
    -> Html msg
viewToolbar settings t =
    let
        locale =
            Settings.locale settings
    in
    Toolbar.view [ Toolbar.ariaLabel (Text_.gridLabel locale) ]
        [ Toolbar.group
            [ Button.view [ Button.secondary, Button.small, Button.icon Icon.plus, Button.id "add-lines", Button.onClick t.add, Button.settings settings ] (Text_.addLines locale)
            , Button.view [ Button.secondary, Button.small, Button.id "remove-line", Button.onClick t.remove, Button.settings settings ] (Text_.removeLine locale)
            , Button.view [ Button.secondary, Button.small, Button.id "balance-last", Button.ariaDisabled t.nothingUsed, Button.onClick t.balance, Button.settings settings ] (Text_.balanceOnLast locale)
            ]
        , Toolbar.spacer
        , Popover.view t.toMsg
            [ Popover.title (Text_.exampleLabel locale)
            , Popover.closeButton
            , Popover.width 520
            , Popover.alignEnd
            , Popover.settings settings
            ]
            t.example
            (Text_.exampleLabel locale)
            [ Text.caption (Text_.exampleHint locale)
            , TextArea.view
                [ TextArea.id "paste-example-text"
                , TextArea.label (Text_.exampleLabel locale)
                , TextArea.labelHidden
                , TextArea.readOnly True
                , TextArea.rows 8
                , TextArea.verbatim
                , TextArea.value t.exampleText
                , TextArea.settings settings
                ]
            ]
        ]


{-| Debit, credit and difference in the entry's currency, and in NOK when it is another.
-}
viewTotals : Settings -> Currency -> Int -> List Row -> Html msg
viewTotals settings currency ratePpm rows =
    let
        locale =
            Settings.locale settings

        inBase amount =
            if currency == Money.nok then
                Nothing

            else
                Vat.toBase ratePpm Money.nok amount |> Result.toMaybe

        tile id label amount =
            Stat.view [ Stat.id id, Stat.label label, Stat.money amount, Stat.size Theme.Small, Stat.settings settings ]
    in
    case Balance.totals currency (Lines.amounts rows) of
        Ok t ->
            Layout.stack [ Layout.gap 2 ]
                [ Stat.row
                    [ tile "total-debit" (Text_.totalDebit locale) t.debit
                    , tile "total-credit" (Text_.totalCredit locale) t.credit
                    , tile "total-difference" (Text_.difference locale) t.difference
                    ]
                , case ( inBase t.debit, inBase t.credit, inBase t.difference ) of
                    ( Just d, Just c, Just x ) ->
                        Stat.row
                            [ tile "base-debit" (Text_.inBase locale (Text_.totalDebit locale)) d
                            , tile "base-credit" (Text_.inBase locale (Text_.totalCredit locale)) c
                            , tile "base-difference" (Text_.inBase locale (Text_.difference locale)) x
                            ]

                    _ ->
                        Html.text ""
                ]

        Err _ ->
            Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] (Text_.tooLarge locale)


{-| The net and tax lines of the rows with a VAT code, as the server will post them.
-}
viewPreview : Settings -> Currency -> Maybe Meta -> List Row -> Html msg
viewPreview settings currency maybeMeta rows =
    let
        locale =
            Settings.locale settings

        show m =
            Ui.amount settings m

        side r =
            if Lines.positive r.debit then
                r.debit

            else if Lines.positive r.credit then
                r.credit

            else
                Nothing

        postings meta ( i, r ) =
            case ( r.vat |> Maybe.andThen (\code -> List.filter (\v -> v.code == code) meta.vatCodes |> List.head), side r ) of
                ( Just v, Just amount ) ->
                    if v.rateBp == 0 then
                        []

                    else if v.direction == "reverse" then
                        Vat.taxOnNet v.rateBp amount
                            |> Result.toMaybe
                            |> Maybe.map (\tax -> [ Text_.vatPreviewLine locale (i + 1) (v.account ++ " / " ++ v.reverseAccount ++ " " ++ show tax ++ " " ++ Text_.vatPreviewTax locale ++ " (" ++ v.code ++ ")") ])
                            |> Maybe.withDefault []

                    else
                        Vat.splitGross v.rateBp amount
                            |> Result.toMaybe
                            |> Maybe.map
                                (\s ->
                                    [ Text_.vatPreviewLine locale
                                        (i + 1)
                                        (String.trim r.account ++ " " ++ show s.net ++ " " ++ Text_.vatPreviewNet locale ++ ", " ++ v.account ++ " " ++ show s.tax ++ " " ++ Text_.vatPreviewTax locale ++ " (" ++ v.code ++ ")")
                                    ]
                                )
                            |> Maybe.withDefault []

                _ ->
                    []

        entries =
            maybeMeta |> Maybe.map (\meta -> Lines.used rows |> List.concatMap (postings meta)) |> Maybe.withDefault []
    in
    Layout.stack [ Layout.gap 1 ]
        (Text.subheading (Text_.vatPreview locale ++ " (" ++ Money.currencyCode currency ++ ")")
            :: (if List.isEmpty entries then
                    [ Text.muted (Text_.vatPreviewEmpty locale) ]

                else
                    [ Html.ul [ Attr.id "vat-preview", Attr.style "margin" "0", Attr.style "padding-left" "1.25rem" ] (List.map (\e -> Html.li [] [ Html.text e ]) entries) ]
               )
        )


{-| Six tab-separated lines in the order of the grid's columns (the account name is read-only and
a paste skips it), amounts in the user's number format. Debits 13 750,50, credits 13 750,50.
-}
exampleText : Settings -> Currency -> Maybe Meta -> String
exampleText settings currency maybeMeta =
    let
        locale =
            Settings.locale settings

        pick nb en =
            Locale.pick locale { nb = nb, en = en }

        name code =
            maybeMeta
                |> Maybe.andThen (\meta -> Dict.get code meta.byCode)
                |> Maybe.map (Lines.accountLabel locale)
                |> Maybe.withDefault ""

        number minor =
            Money.fromMinor currency minor |> Maybe.map (Money.toAmountString locale) |> Maybe.withDefault ""

        line code memo debit credit vat =
            String.join "\t" [ code, name code, memo, debit, credit, vat ]
    in
    String.join "\n"
        [ line "1920" (pick "Innbetalinger fra kunder" "Customer payments") (number 500000) "" ""
        , line "1910" (pick "Kontantsalg" "Cash sales") (number 750000) "" ""
        , line "3100" (pick "Konsulenttimer" "Consulting hours") "" (number 800000) "3"
        , line "3110" (pick "Workshop" "Workshop") "" (number 450000) "3"
        , line "6540" (pick "Kontorrekvisita" "Office supplies") (number 125050) "" "1"
        , line "1920" (pick "Betalt med kort" "Paid by card") "" (number 125050) ""
        ]
