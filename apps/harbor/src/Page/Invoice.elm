module Page.Invoice exposing (view)

{-| Screen 22, Invoice (H20): the facts, what is left to pay, the lines (with the match against the
purchase for a supplier invoice), VAT per rate, the settlements and credit notes, and the history.
The decisions and "Record settlement" are the server's actions, drawn as typed forms.
-}

import Api.Finance exposing (Document, Invoice, money)
import Context exposing (Context)
import Copy
import Copy.Finance as F
import Copy.Invoice as I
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
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Theme as Theme
import Page.InvoiceParts as Parts
import Page.PurchaseTabs as PurchaseTabs
import Route
import Ui


view : Context -> Parts.Config msg -> Remote Invoice -> Html msg
view ctx config remote =
    let
        locale =
            ctx.locale

        invoice =
            Remote.toMaybe remote
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (invoice |> Maybe.map (Parts.title ctx) |> Maybe.withDefault (F.invoice locale))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "invoices"), label = F.invoices locale }
            , PageHeader.subtitle
                (if Maybe.map .supplier invoice == Just True then
                    I.supplierIntro locale

                 else
                    I.customerIntro locale
                )
            , PageHeader.actions (invoice |> Maybe.map (\i -> Parts.actions ctx config i ++ printButton ctx i) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "invoice-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config))
        ]


body : Context -> Parts.Config msg -> Invoice -> List (Html msg)
body ctx config invoice =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        amount =
            money invoice.currency

        shown =
            amount >> Money.toString locale

        link kind id title =
            -- An external person has no page of the order or the account behind the invoice.
            if id == "" || ctx.user.actor.role == "customer" then
                Html.text title

            else
                Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.forRecord org kind id))) title

        stat id label minor =
            Stat.view [ Stat.id id, Stat.label label, Stat.money (amount minor), Stat.settings settings ]

        ( partyKind, sourceKind ) =
            if invoice.supplier then
                ( "suppliers", "purchases" )

            else
                ( "customers", "orders" )
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone invoice.status) (F.stateName locale invoice.status)
        , if invoice.overdue then
            Badge.status Theme.Danger (I.overdue locale)

          else
            Html.text ""
        ]
    , Stat.row
        [ stat "invoice-gross" (I.toPay locale) invoice.gross
        , stat "invoice-paid" (I.paid locale) invoice.paid
        , stat "invoice-credited" (I.credited locale) invoice.credited
        , stat "invoice-open" (I.open locale) invoice.open
        ]
    , Card.view [ Card.title (I.facts locale), Card.id "invoice-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ]
            ([ DescriptionList.html (I.party locale invoice.supplier) (link partyKind invoice.party invoice.partyTitle)
             , DescriptionList.html (I.source locale invoice.supplier) (link sourceKind invoice.source invoice.sourceTitle)
             , DescriptionList.text (I.currency locale) invoice.currency
             , DescriptionList.text (I.issued locale) (Date.Text.short locale invoice.issued)
             , DescriptionList.text (I.due locale) (Date.Text.short locale invoice.due)
             , DescriptionList.text (I.net locale) (shown invoice.net)
             ]
                ++ List.map (\group -> DescriptionList.text (I.vatAt locale group.rate) (shown group.vat)) invoice.vat
            )
        ]
    , Card.view [ Card.title (I.lines locale), Card.id "invoice-lines-card" ]
        [ Layout.stack [ Layout.gap 4 ]
            (case invoice.match of
                Just match ->
                    Parts.matchPanel ctx config invoice match

                Nothing ->
                    [ Parts.customerLines ctx config invoice ]
            )
        ]
    , Card.view [ Card.title (I.settlements locale), Card.id "invoice-settlements" ]
        [ Layout.stack [ Layout.gap 3 ] (List.filterMap (waiting ctx invoice) invoice.credits ++ [ settlements ctx config invoice ]) ]
    , if List.isEmpty invoice.history then
        Html.text ""

      else
        PurchaseTabs.history ctx invoice
    ]


{-| The customer's document; a supplier invoice is the supplier's own.
-}
printButton : Context -> Invoice -> List (Html msg)
printButton ctx invoice =
    if invoice.supplier then
        []

    else
        [ Button.view [ Button.secondary, Button.id "invoice-print", Button.newTab, Button.href (Link.internal (Route.href (Route.Route ctx.user.actor.org (Route.Print "invoice" invoice.id)))), Button.settings ctx.settings ] (I.print ctx.locale) ]


{-| A credit note that is not posted yet is not a settlement; it is named above the table.
-}
waiting : Context -> Invoice -> Document -> Maybe (Html msg)
waiting ctx invoice credit =
    if credit.status == "awaiting approval" then
        Just
            (Layout.row [ Layout.gap 2, Layout.wrap ]
                [ Badge.status (Ui.statusTone credit.status) (I.creditWaits ctx.locale)
                , Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "credits" credit.id))) credit.title
                , Html.text (Money.toString ctx.locale (money invoice.currency credit.amount))
                ]
            )

    else
        Nothing


settlements : Context -> Parts.Config msg -> Invoice -> Html msg
settlements ctx config invoice =
    let
        locale =
            ctx.locale

        row kind document =
            ( kind, document )

        read : (Document -> a) -> ( String, Document ) -> a
        read field ( _, document ) =
            field document
    in
    Table.view (\_ -> config.noOp)
        [ Table.ariaLabel (I.settlements locale)
        , Table.rowId Ids.string (read .id)
        , Table.remote (Remote.Loaded (List.map (row "payments") invoice.payments ++ List.map (row "credits") (List.filter (\credit -> credit.status == "posted") invoice.credits)))
        , Table.columns
            [ Table.text (Table.columnId "date") (I.date locale) (read .at >> Date.Text.short locale) [ Table.unsortable, Table.width 120 ]
            , Table.text (Table.columnId "title") (F.direction locale) (Tuple.first >> Copy.kind locale) [ Table.unsortable, Table.minWidth 140 ]
            , Table.text (Table.columnId "reason") (I.remark locale) (read .reason) [ Table.unsortable, Table.minWidth 180 ]
            , Table.money (Table.columnId "amount") (I.amount locale) (read .amount >> money invoice.currency) [ Table.unsortable, Table.footerSum ]
            ]
        , Table.unpaged
        , Table.emptyState
            [ EmptyState.title
                (if invoice.paid > 0 then
                    I.oldSettlements locale

                 else
                    I.noSettlements locale
                )
            ]
        , Table.settings ctx.settings
        ]
        (Table.init "invoice-settlements-table")
