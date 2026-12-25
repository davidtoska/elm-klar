module Page.Batch exposing (view)

{-| Screen 11, Batch (H16): the balance of one batch, the ledger behind it with its running
balance, the reservations a hold would affect (counted before the person confirms) and the
server's own actions as typed dialogs: hold, split hold, release, adjust and transfer. A button
is disabled with a tooltip when the batch is in a warehouse outside the person's list.
-}

import Api.Records exposing (Action)
import Api.Stock exposing (Batch)
import Command
import Context exposing (Context)
import Copy
import Copy.Status as Status
import Copy.Stock as S
import Date.Text
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Tooltip as Tooltip
import Route
import Ui


type alias Config msg =
    { command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    , noOp : msg
    }


view : Context -> Config msg -> Remote Batch -> Html msg
view ctx config batch =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe batch |> Maybe.map .title |> Maybe.withDefault (S.batch locale))
            , PageHeader.backLink { href = Route.href (Route.forKind org "stock"), label = S.stockLevels locale }
            , PageHeader.subtitle (S.batchIntro locale)
            , PageHeader.actions (Remote.toMaybe batch |> Maybe.map (\b -> List.map (actionButton ctx config b) b.actions) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "batch-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] batch (body config ctx))
        ]


actionButton : Context -> Config msg -> Batch -> Action -> Html msg
actionButton ctx config batch action =
    let
        button attrs =
            Button.view ([ Button.id ("action-" ++ action.id), Button.settings ctx.settings ] ++ attrs) action.label
    in
    if batch.inScope then
        button [ Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)) ]

    else
        Tooltip.wrap [ Tooltip.settings ctx.settings ]
            (S.notInScope ctx.locale batch.warehouseTitle)
            (\attrs -> Html.span attrs [ button [ Button.ariaDisabled True ] ])


body : Config msg -> Context -> Batch -> List (Html msg)
body config ctx batch =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        canHold =
            List.any (\a -> a.id == "hold") batch.actions

        static id label rows columns empty =
            Table.view (\_ -> config.noOp)
                [ Table.ariaLabel label
                , Table.rowId Ids.int Tuple.first
                , Table.remote (Remote.Loaded (List.indexedMap Tuple.pair rows))
                , Table.columns columns
                , Table.unpaged
                , Table.maxHeight 420
                , Table.emptyState [ EmptyState.title empty ]
                , Table.settings settings
                ]
                (Table.init id)

        plain key label read extra =
            Table.text (Table.columnId key) label (Tuple.second >> read) (Table.unsortable :: extra)
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone batch.status) (Copy.state locale ++ ": " ++ Status.name locale batch.status) ]
    , if batch.inScope then
        Html.text ""

      else
        Alert.view [ Alert.tone Theme.Warning, Alert.id "batch-out-of-scope", Alert.settings settings ] (S.notInScope locale batch.warehouseTitle)
    , if canHold then
        Alert.view [ Alert.tone Theme.Info, Alert.id "batch-affected", Alert.settings settings ]
            (S.affectedHold locale (List.length batch.reservations) (List.sum (List.map .quantity batch.reservations)) (List.length batch.shipments))

      else
        Html.text ""
    , Stat.row
        [ Stat.view [ Stat.id "batch-on-hand", Stat.label (S.onHand locale), Stat.int batch.onHand, Stat.settings settings ]
        , Stat.view [ Stat.id "batch-reserved", Stat.label (S.reserved locale), Stat.int batch.reserved, Stat.settings settings ]
        , Stat.view [ Stat.id "batch-available", Stat.label (S.available locale), Stat.int (batch.onHand - batch.reserved), Stat.settings settings ]
        ]
    , Card.view [ Card.title (S.batch locale), Card.id "batch-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ]
            [ DescriptionList.html (S.product locale) (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.forRecord org "products" batch.product))) batch.productTitle)
            , DescriptionList.text (S.warehouse locale) batch.warehouseTitle
            , DescriptionList.text (S.bin locale) batch.bin
            , DescriptionList.text (S.received locale) (Date.Text.short locale batch.received)
            ]
        ]
    , Card.view [ Card.title (S.reservations locale), Card.id "batch-reservations" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Html.text (S.reservationsIntro locale)
            , static "batch-reservations-table"
                (S.reservations locale)
                batch.reservations
                [ plain "number" (S.number locale) .number [ Table.width 120 ]
                , Table.link (Table.columnId "title") (Copy.kind locale "orders") { text = Tuple.second >> .title, target = \( _, r ) -> Link.internal (Route.href (Route.forRecord org "orders" r.order)) } [ Table.unsortable, Table.minWidth 220 ]
                , plain "quantity" (S.quantity locale) (.quantity >> String.fromInt) [ Table.alignRight, Table.width 100 ]
                ]
                (S.noReservations locale)
            , static "batch-shipments-table"
                (S.shipmentsAffected locale)
                batch.shipments
                [ Table.link (Table.columnId "title") (S.shipmentsAffected locale) { text = Tuple.second >> .title, target = \( _, r ) -> Link.internal (Route.href (Route.forRecord org "shipments" r.id)) } [ Table.unsortable, Table.minWidth 240 ]
                , plain "status" (Copy.state locale) (.status >> Status.name locale) [ Table.width 140 ]
                ]
                (S.noReservations locale)
            ]
        ]
    , Card.view [ Card.title (S.batchLedger locale), Card.id "batch-ledger" ]
        [ static "batch-ledger-table"
            (S.batchLedger locale)
            (List.map2 Tuple.pair batch.ledger batch.balances)
            [ Table.text (Table.columnId "at") (S.date locale) (Tuple.second >> Tuple.first >> .at >> Date.Text.moment settings) [ Table.unsortable, Table.width 150 ]
            , Table.text (Table.columnId "kind") (S.kind locale) (Tuple.second >> Tuple.first >> .kind >> S.kindLabel locale) [ Table.unsortable, Table.width 130 ]
            , Table.text (Table.columnId "quantity") (S.quantity locale) (Tuple.second >> Tuple.first >> .quantity >> String.fromInt) [ Table.unsortable, Table.alignRight, Table.width 90 ]
            , Table.text (Table.columnId "balance") (S.balance locale) (Tuple.second >> Tuple.second >> String.fromInt) [ Table.unsortable, Table.alignRight, Table.width 90 ]
            , Table.text (Table.columnId "reason") (S.reason locale) (Tuple.second >> Tuple.first >> .reason) [ Table.unsortable, Table.minWidth 200 ]
            , Table.text (Table.columnId "actor") (S.actor locale) (Tuple.second >> Tuple.first >> .actor) [ Table.unsortable, Table.width 90 ]
            ]
            (S.noMovements locale)
        ]
    ]
