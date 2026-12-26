module Page.Purchase exposing (view)

{-| Screen 15, Purchase (H17): a `Stepper` of the purchase's states, the lines in a `Table` with
sums in its footer, the facts, and the approval panel (`ApprovalFlow`, the steps of the purchase
policies with the people who can decide each). The decisions are the server's own `submit`,
`approve`, `place` and `receive` actions, opened as typed forms from the header; Approve is
disabled with the reason when the person cannot decide the current step. There is one way to receive: the
form when the purchase has one line, else a link that opens it at the receiving desk.
-}

import Api.Records exposing (Action)
import Api.Supply exposing (Purchase)
import Command
import Context exposing (Context)
import Copy.Status as Status
import Copy.Supply as T
import Date.Text
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Klar.Tooltip as Tooltip
import Page.Approval as Approval
import Page.PurchaseTabs as PurchaseTabs
import Page.ReceivingParts as ReceivingParts
import Route
import Ui


type alias Config msg =
    { command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    , noOp : msg
    , tabs : Tabs.State String
    , onTabs : Tabs.Msg String -> msg
    , linesEditor : Maybe (Html msg)
    }


view : Context -> Config msg -> Remote Purchase -> Html msg
view ctx config purchase =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe purchase |> Maybe.map .title |> Maybe.withDefault (T.purchaseFacts locale))
            , PageHeader.backLink { href = Route.href (Route.forKind org "purchases"), label = T.backToPurchases locale }
            , PageHeader.actions (Remote.toMaybe purchase |> Maybe.map (\p -> List.filterMap (actionButton ctx config p) p.actions ++ [ previewButton ctx p ]) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "purchase-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] purchase (body config ctx))
        ]


{-| Setting the lines is done by the replenishment screen and the server; the header offers the
decisions and the placement.
-}
actionButton : Context -> Config msg -> Purchase -> Action -> Maybe (Html msg)
actionButton ctx config purchase action =
    let
        button attrs =
            Button.view ([ Button.id ("action-" ++ action.id), Button.settings ctx.settings ] ++ attrs) action.label
    in
    if action.id == "set-lines" then
        Nothing

    else if action.id == "receive-lines" then
        if List.any (\a -> a.id == "receive") purchase.actions then
            Nothing

        else
            Just
                (Button.view
                    [ Button.id "purchase-receive"
                    , Button.href (Link.internal (Route.href (Route.forKind ctx.user.actor.org "receiving") ++ Route.withQuery (ReceivingParts.addressOf (Just purchase.id))))
                    , Button.settings ctx.settings
                    ]
                    (T.receiveGoods ctx.locale)
                )

    else
        case ( action.id, Approval.blockReason ctx purchase.approval ) of
            ( "approve", Just reason ) ->
                Just
                    (Tooltip.wrap [ Tooltip.settings ctx.settings ]
                        reason
                        (\attrs -> Html.span attrs [ button [ Button.ariaDisabled True ] ])
                    )

            _ ->
                Just (button [ Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)) ])


{-| The order as the supplier gets it, in a tab of its own.
-}
previewButton : Context -> Purchase -> Html msg
previewButton ctx purchase =
    Button.view [ Button.secondary, Button.id "purchase-preview", Button.newTab, Button.href (Link.internal (Route.href (Route.Route ctx.user.actor.org (Route.Print "purchase-order" purchase.id)))), Button.settings ctx.settings ] (T.previewOrder ctx.locale)


stateOrder : List String
stateOrder =
    [ "draft", "awaiting approval", "approved", "placed", "received" ]


stepIndex : String -> Int
stepIndex status =
    case status of
        "acknowledged" ->
            3

        "delayed" ->
            3

        "partially received" ->
            3

        "cancelled remainder" ->
            4

        _ ->
            stateOrder
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, s ) -> s == status)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault 0


body : Config msg -> Context -> Purchase -> List (Html msg)
body config ctx purchase =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        money minor =
            Money.currency purchase.currency
                |> Maybe.withDefault Money.nok
                |> (\c -> Money.fromMinor c minor)
                |> Maybe.withDefault (Money.zero Money.nok)
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone purchase.status) (Status.name locale purchase.status)
        , if purchase.overlimit then
            Badge.status Theme.Warning "> 250 000 NOK"

          else
            Html.text ""
        ]
    , Approval.returnedAlert ctx purchase.returned
    , Stepper.view
        [ Stepper.current (stepIndex purchase.status), Stepper.ariaLabel (T.purchaseFacts locale), Stepper.settings settings ]
        (List.map (T.stepLabel locale >> Stepper.step) stateOrder)
    , Card.view [ Card.title (T.purchaseFacts locale), Card.id "purchase-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ]
            [ DescriptionList.html (T.supplier locale) (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.forRecord org "suppliers" purchase.supplier))) purchase.supplierTitle)
            , DescriptionList.text (T.warehouse locale) purchase.warehouseTitle
            , DescriptionList.text (T.expected locale) (Date.Text.short locale purchase.due)
            , DescriptionList.text (T.shipping locale) (Money.toString locale (money purchase.shipping))
            , DescriptionList.text (T.totalLabel locale) (Money.toString locale (money purchase.total))
            ]
        ]
    , Card.view [ Card.title (T.linesTitle locale), Card.id "purchase-lines" ]
        [ Tabs.view config.onTabs
            [ Tabs.ariaLabel (T.tabsLabel locale)
            , Tabs.settings settings
            , Tabs.tabs
                [ Tabs.tab "lines" (T.lines locale) |> Tabs.withCount (List.length purchase.lines) |> Tabs.withPanel (\_ -> linesPanel config ctx purchase)
                , Tabs.tab "receipts" (T.receiptsTab locale) |> Tabs.withCount (List.length purchase.receipts) |> Tabs.withPanel (\_ -> PurchaseTabs.receipts ctx config.noOp purchase)
                , Tabs.tab "invoices" (T.invoicesTab locale) |> Tabs.withCount (List.length purchase.invoices) |> Tabs.withPanel (\_ -> PurchaseTabs.invoices ctx config.noOp purchase)
                , Tabs.tab "history" (T.historyTab locale) |> Tabs.withPanel (\_ -> PurchaseTabs.history ctx purchase)
                ]
            ]
            config.tabs
        ]
    , Card.view [ Card.title "", Card.id "purchase-approval" ]
        [ Approval.view ctx purchase.approval ]
    ]


linesPanel : Config msg -> Context -> Purchase -> Html msg
linesPanel config ctx purchase =
    case config.linesEditor of
        Just editor ->
            editor

        Nothing ->
            readOnlyLines config ctx purchase


readOnlyLines : Config msg -> Context -> Purchase -> Html msg
readOnlyLines config ctx purchase =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org

        money minor =
            Money.currency purchase.currency
                |> Maybe.withDefault Money.nok
                |> (\c -> Money.fromMinor c minor)
                |> Maybe.withDefault (Money.zero Money.nok)
    in
    Table.view (\_ -> config.noOp)
        [ Table.ariaLabel (T.linesTitle locale)
        , Table.rowId Ids.string .id
        , Table.remote (Remote.Loaded purchase.lines)
        , Table.columns
            [ Table.link (Table.columnId "title") (T.product locale) { text = \l -> l.sku ++ " · " ++ l.title, target = \l -> Link.internal (Route.href (Route.forRecord org "products" l.product)) } [ Table.minWidth 240 ]
            , Table.int (Table.columnId "quantity") (T.orderedQty locale) .quantity [ Table.footerSum ]
            , Table.int (Table.columnId "received") (T.receivedQty locale) .received [ Table.footerSum ]
            , Table.int (Table.columnId "invoiced") (T.invoiced locale) .invoiced [ Table.footerSum ]
            , Table.money (Table.columnId "cost") (T.cost locale) (.cost >> money) []
            , Table.money (Table.columnId "amount") (T.total locale) (.amount >> money) [ Table.footerSum ]
            , Table.text (Table.columnId "due") (T.due locale) (.due >> Date.Text.short locale) [ Table.width 120 ]
            ]
        , Table.unpaged
        , Table.emptyState [ EmptyState.title (T.noPurchases locale) ]
        , Table.settings ctx.settings
        ]
        (Table.init "purchase-lines-table")
