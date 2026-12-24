module Page.VatRevisions exposing (badges, view)

{-| The filed revisions of a VAT return (S32) and what the last correction changed: between the two
last filed ones, or, while the term is open for correction, since the filed one.
-}

import Api.Vat exposing (Return, Row, Version)
import Copy.Vat as V
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.Diff as Diff
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money exposing (Money)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.StatementKit as Kit
import Route
import Ui


{-| Beside the status: the revision when there is more than one, and that a filed term is open again.
-}
badges : Settings -> Return -> List (Html msg)
badges settings r =
    let
        locale =
            Settings.locale settings
    in
    if r.status == "open" && r.revision > 0 then
        [ Badge.status Theme.Warning (V.reopenedFor locale) ]

    else if r.revision > 1 then
        [ Badge.status Theme.Info (V.revisionWord locale ++ " " ++ String.fromInt r.revision) ]

    else
        []


view : Settings -> (Table.Msg -> msg) -> Table.State Int -> Return -> List (Html msg)
view settings toMsg table r =
    let
        locale =
            Settings.locale settings

        newest =
            List.reverse r.versions
    in
    if List.isEmpty r.versions then
        []

    else
        [ Card.view [ Card.title (V.versionsTitle locale), Card.headingLevel 2, Card.id "vat-revisions" ]
            [ revisionTable settings toMsg table newest ]
        , case ( r.status, newest ) of
            ( "open", last :: _ ) ->
                changes settings (V.changedSince locale) r.reason (fieldsOf settings last.rows last.payable) (fieldsOf settings r.rows r.payable)

            ( _, last :: before :: _ ) ->
                changes settings (V.changedBetween locale) last.reason (fieldsOf settings before.rows before.payable) (fieldsOf settings last.rows last.payable)

            _ ->
                Html.text ""
        ]


revisionTable : Settings -> (Table.Msg -> msg) -> Table.State Int -> List Version -> Html msg
revisionTable settings toMsg table versions =
    let
        locale =
            Settings.locale settings
    in
    Table.view toMsg
        [ Table.ariaLabel (V.versionsTitle locale)
        , Table.settings settings
        , Table.columns
            [ Table.int (Table.columnId "revision") (V.revisionWord locale) .revision [ Table.unsortable, Table.width 90 ]
            , Table.text (Table.columnId "filed") (V.filedOn locale) (\v -> Ui.dateTime settings v.filedAt) [ Table.unsortable, Table.width 140 ]
            , Table.text (Table.columnId "by") (V.filedByWord locale) .filedBy [ Table.unsortable, Table.width 130 ]
            , Table.text (Table.columnId "reason") (V.reasonWord locale) .reason [ Table.unsortable, Table.minWidth 140 ]
            , Table.text (Table.columnId "entry")
                (V.colEntry locale)
                .entryNumber
                [ Table.unsortable
                , Table.width 110
                , Table.cell
                    (\v ->
                        if v.entryId == 0 then
                            Html.text "-"

                        else
                            Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.JournalDetail v.entryId))) v.entryNumber
                    )
                ]
            , Table.money (Table.columnId "amount") (V.settledWord locale) .amount [ Table.unsortable, Table.width 140 ]
            , Table.money (Table.columnId "payable") (V.colPayable locale) .payable [ Table.unsortable, Table.width 170 ]
            ]
        , Table.rowId Ids.int .revision
        , Table.remote (Remote.Loaded versions)
        , Table.unpaged
        ]
        table


{-| The text of each code, in the order they are drawn, and the payable last.
-}
fieldsOf : Settings -> List Row -> Money -> List ( String, String )
fieldsOf settings rows payable =
    let
        locale =
            Settings.locale settings
    in
    List.map (\row -> ( row.code ++ " " ++ Kit.nameOf locale row, V.basisAndTax locale (Ui.amount settings row.basis) (Ui.amount settings row.tax) )) rows
        ++ [ ( V.payableLabel locale, Ui.amount settings payable ) ]


changes : Settings -> String -> String -> List ( String, String ) -> List ( String, String ) -> Html msg
changes settings title reason before after =
    let
        old =
            Dict.fromList before

        new =
            Dict.fromList after

        labels =
            List.map Tuple.first after ++ (List.map Tuple.first before |> List.filter (\l -> not (Dict.member l new)))

        changed =
            List.filter (\l -> Dict.get l old /= Dict.get l new) labels
    in
    Card.view [ Card.title title, Card.headingLevel 2, Card.id "vat-changes" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ if String.isEmpty reason then
                Html.text ""

              else
                Text.paragraph reason
            , if List.isEmpty changed then
                Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (V.noChanges (Settings.locale settings))

              else
                Diff.viewStatic [ Diff.settings settings ]
                    (Diff.fields (List.map (\l -> { label = l, before = Dict.get l old, after = Dict.get l new }) changed))
            ]
        ]
