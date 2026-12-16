module Page.Record exposing (Config, settle, view)

{-| The generic record page: the list of a kind (no record in the route) or one record
with its facts, actions, notes, sections, related work and history. The open action form
sits above either.
-}

import Api exposing (Failure)
import Api.Records exposing (Credit, Detail, Page)
import Command
import Context exposing (Context)
import Copy
import Copy.Sales
import Dict
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.List
import Route exposing (Route)
import Ui
import Ui.ActionForm as ActionForm


type alias Config msg =
    { refresh : msg
    , chooseFile : msg
    , command : Command.Msg -> msg
    , table : Table.Msg -> msg
    , noOp : msg
    , scope : String -> String
    , canUpload : Bool
    , uploading : Bool
    }


view : Context -> Config msg -> Route -> Command.State -> Remote Page -> Remote Detail -> Table.State String -> Html msg
view ctx config route command page detail table =
    let
        settings =
            ctx.settings

        locale =
            ctx.locale

        kind =
            Route.kind route

        title =
            Remote.toMaybe detail |> Maybe.map (.record >> .title) |> Maybe.withDefault (Copy.kind locale kind)

        blocked =
            Command.isOpen command || Command.isBusy command
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            ([ PageHeader.title
                (if Route.record route == "" then
                    Copy.kind locale kind

                 else
                    title
                )
             , PageHeader.subtitle (Copy.description locale kind)
             , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick config.refresh, Button.settings settings ] (Copy.refresh locale) ]
             ]
                ++ (if Route.record route == "" then
                        []

                    else
                        [ PageHeader.backLink { href = Route.href (Route.forKind route.org kind), label = Copy.kind locale kind } ]
                   )
            )
        , case command.editor of
            Just editor ->
                if (Route.record route == "" && Remote.toMaybe page /= Nothing) || Remote.toMaybe detail /= Nothing then
                    ActionForm.view settings command editor |> Html.map config.command

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , if Route.record route == "" then
            Page.List.view ctx { table = config.table, openAction = Command.OpenAction >> config.command, refresh = config.refresh, exportPath = config.scope "exports", blocked = blocked } route page table

          else
            Layout.stack [] (RemoteView.view [ RemoteView.id "record-detail", RemoteView.onRetry config.refresh, RemoteView.settings settings ] detail (detailView ctx config route blocked))
        ]


{-| A detail answer: a missing record replaces the old one; other failures keep it.
-}
settle : Remote Detail -> Result Failure Detail -> Remote Detail
settle current reply =
    case reply of
        Err failure ->
            if failure.status == 404 then
                Remote.Failed (Api.failureProblem failure)

            else
                Remote.settle current (Err (Api.failureProblem failure))

        Ok detail ->
            Remote.settle current (Ok detail)


detailView : Context -> Config msg -> Route -> Bool -> Detail -> List (Html msg)
detailView ctx config route blocked detail =
    let
        settings =
            ctx.settings

        locale =
            ctx.locale
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone detail.record.status) detail.record.status
        , Text.mono detail.record.id
        , Text.caption ("Revision " ++ String.fromInt detail.record.revision)
        , if detail.record.kind == "attachments" && detail.record.status == "attached" then
            Button.view [ Button.secondary, Button.settings settings, Button.newTab, Button.href (Link.internal ("/api/v1/" ++ config.scope ("files/" ++ detail.record.id))), Button.icon Icon.download ] "Download attachment"

          else if detail.record.kind /= "attachments" && config.canUpload then
            Button.view [ Button.secondary, Button.settings settings, Button.onClick config.chooseFile, Button.icon Icon.paperclip, Button.loading config.uploading, Button.disabled (blocked || config.uploading) ] "Upload evidence"

          else
            Html.text ""
        ]
    , Layout.grid [ Layout.minColumn 300, Layout.gap 6 ]
        [ Card.view [ Card.title "Record summary" ] [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ] (List.map (\fact -> DescriptionList.text fact.label fact.value) detail.facts) ]
        , detail.credit |> Maybe.map (creditCard settings locale) |> Maybe.withDefault (Html.text "")
        , Card.view [ Card.title (Copy.nextAction locale), Card.id "record-actions" ]
            (if List.isEmpty detail.actions then
                [ Text.paragraph "No transition is available to your current role in this state. Related records and evidence remain available below." ]

             else
                List.indexedMap
                    (\index action ->
                        Layout.stack [ Layout.gap 2 ]
                            [ Button.view
                                [ if index == 0 then
                                    Button.primary

                                  else
                                    Button.secondary
                                , Button.onClick (config.command (Command.OpenAction action))
                                , Button.disabled blocked
                                , Button.settings settings
                                , Button.id ("action-" ++ action.id)
                                ]
                                action.label
                            , Text.caption action.description
                            ]
                    )
                    detail.actions
            )
        ]
    , Layout.stack []
        ([ "notes", "body", "rationale", "evidence", "deliveryEvidence", "holdReason", "inspection", "decision", "internalNotes" ]
            |> List.filterMap
                (\key ->
                    let
                        value =
                            Api.Records.stringData key detail.record
                    in
                    if value == "" then
                        Nothing

                    else
                        Just
                            (Card.view
                                [ Card.title
                                    (if key == "body" then
                                        "Document"

                                     else
                                        keyLabel key
                                    )
                                ]
                                [ Markdown.view [ Markdown.headingOffset 2, Markdown.settings settings ] value ]
                            )
                )
        )
    , Layout.stack [ Layout.gap 6 ] (List.indexedMap (sectionView settings config) detail.sections)
    , Card.view [ Card.title (Copy.relatedWork locale) ]
        (if List.isEmpty detail.related then
            [ Text.secondary "No related records yet. Business actions create linked records here." ]

         else
            List.map (\r -> Layout.row [ Layout.justifyBetween, Layout.wrap ] [ Link.view [ Link.icon (Ui.kindIcon r.kind), Link.settings settings ] (Link.internal (Page.List.recordHref route r)) r.title, Badge.status (Ui.statusTone r.status) r.status ]) detail.related
        )
    , if List.isEmpty detail.history then
        Html.text ""

      else
        Card.view [ Card.title (Copy.evidenceHistory locale), Card.subtitle "Append-only action history · latest 100 events" ]
            (List.map (\event -> Layout.stack [ Layout.gap 1 ] [ Layout.row [ Layout.gap 3, Layout.wrap ] [ Text.strong (event.actor ++ " · " ++ event.action), Text.caption ("revision " ++ String.fromInt event.revision ++ " · " ++ event.at) ], Text.paragraph event.summary, Text.caption ("Command " ++ event.command), Layout.divider ]) detail.history)
    ]


keyLabel : String -> String
keyLabel key =
    Dict.get key (Dict.fromList [ ( "notes", "Working notes" ), ( "rationale", "Why this was suggested" ), ( "evidence", "Source evidence" ), ( "deliveryEvidence", "Delivery evidence" ), ( "holdReason", "Quality hold" ), ( "inspection", "Inspection evidence" ), ( "decision", "Review decision" ), ( "internalNotes", "Internal notes" ) ]) |> Maybe.withDefault key


sectionView : Settings -> Config msg -> Int -> Api.Records.Section -> Html msg
sectionView settings config index section =
    Card.view [ Card.title section.title, Card.flush ]
        [ Table.view (\_ -> config.noOp)
            [ Table.rowId Ids.int Tuple.first
            , Table.remote (Remote.Loaded (List.indexedMap Tuple.pair section.rows))
            , Table.columns (List.indexedMap (\column label -> Table.text (Table.columnId (String.fromInt column)) label (Tuple.second >> List.drop column >> List.head >> Maybe.withDefault "") [ Table.unsortable, Table.wrap ]) section.columns)
            , Table.ariaLabel section.title
            , Table.unpaged
            , Table.maxHeight 520
            , Table.settings settings
            ]
            (Table.init ("detail-table-" ++ String.fromInt index))
        ]


{-| A customer's credit (H10): exposure against the limit; a limit of 0 means none.
-}
creditCard : Settings -> Locale -> Credit -> Html msg
creditCard settings locale credit =
    let
        nok minor =
            Money.fromMinor Money.nok minor |> Maybe.map (Money.toString locale) |> Maybe.withDefault (String.fromInt minor)
    in
    Card.view [ Card.title (Copy.Sales.credit locale), Card.id "customer-credit" ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (Copy.Sales.exposure locale) (nok credit.exposure)
            , DescriptionList.text (Copy.Sales.creditLimit locale)
                (if credit.creditLimit == 0 then
                    Copy.Sales.noLimit locale

                 else
                    nok credit.creditLimit
                )
            , DescriptionList.text (Copy.Sales.openOrders locale) (String.fromInt credit.openOrders)
            , DescriptionList.text (Copy.Sales.overdueInvoices locale) (String.fromInt credit.overdueInvoices)
            ]
        , if credit.creditLimit > 0 then
            Progress.view
                [ Progress.value (min 100 (toFloat credit.exposure * 100 / toFloat credit.creditLimit))
                , Progress.label (Copy.Sales.exposure locale)
                , Progress.showValue
                , Progress.tone
                    (if credit.overLimit then
                        Theme.Danger

                     else
                        Theme.Info
                    )
                , Progress.settings settings
                ]

          else
            Html.text ""
        ]
