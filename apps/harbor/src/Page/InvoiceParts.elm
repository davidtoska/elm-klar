module Page.InvoiceParts exposing (Config, actions, customerLines, matchPanel, title)

{-| What the invoice page and the matching queue draw alike (H20): the server's actions, the header
comparison with the match table of a supplier invoice, and the lines of a customer invoice.
-}

import Api.Finance exposing (Invoice, Match, MatchLine, money)
import Command
import Context exposing (Context)
import Copy.Finance as F
import Copy.Invoice as I
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.Remote as Remote
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route


type alias Config msg =
    { command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    , noOp : msg
    }


{-| One button per action the server offers this person now; the first one is the primary one.
-}
actions : Context -> Config msg -> Invoice -> List (Html msg)
actions ctx config invoice =
    List.indexedMap
        (\index action ->
            Button.view
                [ if index == 0 then
                    Button.primary

                  else
                    Button.secondary
                , Button.id ("action-" ++ action.id)
                , Button.disabled config.blocked
                , Button.onClick (config.command (Command.OpenAction action))
                , Button.settings ctx.settings
                ]
                action.label
        )
        invoice.actions


{-| "Supplier invoice · SINV-8000" in the reader's language: the number is the record's.
-}
title : Context -> Invoice -> String
title ctx invoice =
    (if invoice.supplier then
        I.supplierInvoice ctx.locale

     else
        F.invoice ctx.locale
    )
        ++ " · "
        ++ (String.split " · " invoice.title |> List.reverse |> List.head |> Maybe.withDefault "")


type alias Side =
    { id : String, name : String, party : String, currency : String, goods : String, freight : String, reference : String }


matchPanel : Context -> Config msg -> Invoice -> Match -> List (Html msg)
matchPanel ctx config invoice match =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        shown code minor =
            Money.toString locale (money code minor)

        charged =
            List.sum (List.map .amount match.charges)

        ordered =
            shown match.purchaseCurrency match.orderedFreight

        sides =
            [ { id = "purchase", name = I.purchaseColumn locale, party = invoice.partyTitle, currency = match.purchaseCurrency, goods = shown match.purchaseCurrency match.purchaseNet, freight = ordered, reference = String.split " " invoice.sourceTitle |> List.head |> Maybe.withDefault "" }
            , { id = "receipts", name = I.receiptsColumn locale, party = invoice.partyTitle, currency = match.purchaseCurrency, goods = shown match.purchaseCurrency match.receivedNet, freight = "", reference = I.receipts locale match.receipts }
            , { id = "invoice", name = I.invoiceColumn locale, party = invoice.partyTitle, currency = invoice.currency, goods = shown invoice.currency (invoice.net - charged), freight = shown invoice.currency charged, reference = match.reference }
            ]
    in
    [ if match.waitsForManager then
        Alert.view [ Alert.tone Theme.Warning, Alert.id "match-waits", Alert.settings settings ] (I.waitsForManager locale)

      else
        Html.text ""
    , if invoice.status == "voided" then
        Html.text ""

      else if not (List.isEmpty match.codes) then
        Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "match-result", Alert.settings settings ] (I.differs locale match.codes)

      else if match.acceptedVariance > 0 then
        Alert.view [ Alert.tone Theme.Info, Alert.id "match-result", Alert.settings settings ] (I.accepted locale (shown invoice.currency match.acceptedVariance))

      else
        Alert.view [ Alert.tone Theme.Success, Alert.id "match-result", Alert.settings settings ] (I.agrees locale)
    , if match.disputeReason == "" then
        Html.text ""

      else
        Text.paragraph match.disputeReason
    , Compare.view [ Compare.id "match-compare", Compare.settings settings ]
        { ariaLabel = I.comparison locale
        , ids = Ids.string
        , id = .id
        , header = \side -> Text.strong (side.name ++ " · " ++ side.reference)
        , fields =
            [ Compare.text (I.party locale True) .party
            , Compare.text (I.currency locale) .currency
            , Compare.text (I.goods locale) .goods
            ]
                ++ (if charged == 0 && match.orderedFreight == 0 then
                        []

                    else
                        -- A receipt has no freight, which is not a difference: it is compared as the purchase's own.
                        [ Compare.html (I.freight locale)
                            (\side ->
                                if side.freight == "" then
                                    ordered

                                else
                                    side.freight
                            )
                            (\side ->
                                if side.freight == "" then
                                    Text.caption (I.noFreight locale)

                                else
                                    Html.text side.freight
                            )
                        ]
                   )
        }
        sides
    , matchTable ctx config invoice match
    , Layout.stack [ Layout.gap 1 ]
        [ Text.caption (I.tolerances locale (Format.percent locale 1 (toFloat match.pricePercentBp / 10000)) (shown "NOK" match.amountMinor) (shown "NOK" match.freightMinor))
        , Text.caption (I.vatNote locale)
        ]
    ]


matchTable : Context -> Config msg -> Invoice -> Match -> Html msg
matchTable ctx config invoice match =
    let
        locale =
            ctx.locale

        amount =
            money invoice.currency

        org =
            ctx.user.actor.org

        remark : MatchLine -> String
        remark line =
            if List.isEmpty line.codes then
                ""

            else
                String.join ", " (List.map (I.code locale) line.codes)
                    ++ (if line.varianceBp == 0 then
                            ""

                        else
                            " (" ++ Format.signed (Format.percent locale 1) (toFloat line.varianceBp / 10000) ++ ")"
                       )
    in
    Table.view (\_ -> config.noOp)
        [ Table.ariaLabel (I.lines locale)
        , Table.rowId Ids.string .id
        , Table.remote (Remote.Loaded match.lines)
        , Table.columns
            [ Table.link (Table.columnId "title") (I.product locale) { text = \l -> l.sku ++ " · " ++ l.title, target = \l -> Link.internal (Route.href (Route.forRecord org "products" l.product)) } [ Table.unsortable, Table.minWidth 200 ]
            , Table.text (Table.columnId "remark") (I.remark locale) remark [ Table.unsortable, Table.minWidth 170 ]
            , Table.int (Table.columnId "received") (I.received locale) .received [ Table.unsortable, Table.footerSum ]
            , Table.int (Table.columnId "quantity") (I.thisInvoice locale) .quantity [ Table.unsortable, Table.footerSum ]
            , Table.money (Table.columnId "orderPrice") (I.orderPrice locale) (.orderPrice >> amount) [ Table.unsortable ]
            , Table.money (Table.columnId "price") (I.invoicePrice locale) (.price >> amount) [ Table.unsortable ]
            , Table.money (Table.columnId "variance") (I.variance locale) (.variance >> amount) [ Table.unsortable, Table.footerSum ]
            , Table.money (Table.columnId "amount") (I.amount locale) (.amount >> amount) [ Table.unsortable, Table.footerSum ]
            , Table.int (Table.columnId "ordered") (I.ordered locale) .ordered [ Table.unsortable, Table.footerSum ]
            , Table.int (Table.columnId "before") (I.before locale) .before [ Table.unsortable, Table.footerSum ]
            ]
        , Table.rowTone
            (\line ->
                if List.isEmpty line.codes then
                    Nothing

                else
                    Just Theme.Danger
            )
        , Table.unpaged
        , Table.emptyState [ EmptyState.title (I.noLines locale) ]
        , Table.settings ctx.settings
        ]
        (Table.init "match-lines")


customerLines : Context -> Config msg -> Invoice -> Html msg
customerLines ctx config invoice =
    let
        locale =
            ctx.locale

        amount =
            money invoice.currency
    in
    Table.view (\_ -> config.noOp)
        [ Table.ariaLabel (I.lines locale)
        , Table.rowId Ids.string .id
        , Table.remote (Remote.Loaded invoice.lines)
        , Table.columns
            [ Table.text (Table.columnId "title") (I.product locale) (\l -> l.sku ++ " · " ++ l.title) [ Table.unsortable, Table.minWidth 220 ]
            , Table.text (Table.columnId "site") (I.site locale) .site [ Table.unsortable, Table.width 110 ]
            , Table.int (Table.columnId "quantity") (I.quantity locale) .quantity [ Table.unsortable, Table.footerSum ]
            , Table.money (Table.columnId "price") (I.price locale) (.price >> amount) [ Table.unsortable ]
            , Table.text (Table.columnId "discount") (I.discount locale) (\l -> Format.percent locale 2 (toFloat l.discount / 10000)) [ Table.unsortable, Table.alignRight, Table.width 100 ]
            , Table.text (Table.columnId "vat") (I.vat locale) (\l -> Format.percent locale 0 (toFloat l.vatBp / 10000)) [ Table.unsortable, Table.alignRight, Table.width 80 ]
            , Table.money (Table.columnId "net") (I.net locale) (.net >> amount) [ Table.unsortable, Table.footerSum ]
            ]
        , Table.unpaged
        , Table.maxHeight 520
        , Table.emptyState [ EmptyState.title (I.noLines locale) ]
        , Table.settings ctx.settings
        ]
        (Table.init "invoice-lines")
