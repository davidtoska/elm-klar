module Page.PortalOrder exposing (Order, decoder, view)

{-| Screen 28, Portal order (H15): tracking per delivery site. The order's own state and
delivered share on top, then a card per site with a progress bar of what was delivered, the
lines ordered for the site and its shipments with their state and planned date.
-}

import Context exposing (Context)
import Copy
import Copy.Portal as P
import Copy.Quality as Quality
import Copy.Status as Status
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.Portal exposing (andMap, money)
import Route
import Time
import Ui
import Url


type alias Shipment =
    { number : String, status : String, quantity : Int, due : String }


type alias Site =
    { id : String
    , name : String
    , ordered : Int
    , delivered : Int
    , lines : List { product : String, quantity : Int, delivered : Int }
    , shipments : List Shipment
    , late : List { quantity : Int, due : String }
    }


type alias Order =
    { id : String
    , number : String
    , title : String
    , status : String
    , currency : String
    , total : Int
    , due : String
    , ordered : Int
    , delivered : Int
    , sites : List Site
    , events : List Event
    , changes : List Page.Portal.Card
    , invoices : List Invoice
    }


type alias Invoice =
    { id : String, number : String, status : String, gross : Int, due : String }


{-| What happened: the order placed, a shipment sent or delivered.
-}
type alias Event =
    { at : String, code : String, number : String, quantity : Int }


decoder : Decoder Order
decoder =
    D.succeed Order
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "currency" D.string)
        |> andMap (D.field "total" D.int)
        |> andMap (D.field "due" D.string)
        |> andMap (D.field "ordered" D.int)
        |> andMap (D.field "delivered" D.int)
        |> andMap (D.field "sites" (D.list siteDecoder))
        |> andMap (D.field "events" (D.list (D.map4 Event (D.field "at" D.string) (D.field "code" D.string) (D.field "number" D.string) (D.field "quantity" D.int))))
        |> andMap (D.field "changes" (D.list Page.Portal.cardDecoder))
        |> andMap (D.field "invoices" (D.list (D.map5 Invoice (D.field "id" D.string) (D.field "number" D.string) (D.field "status" D.string) (D.field "gross" D.int) (D.field "due" D.string))))


siteDecoder : Decoder Site
siteDecoder =
    D.succeed Site
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "ordered" D.int)
        |> andMap (D.field "delivered" D.int)
        |> andMap (D.field "lines" (D.list (D.map3 (\p q d -> { product = p, quantity = q, delivered = d }) (D.field "product" D.string) (D.field "quantity" D.int) (D.field "delivered" D.int))))
        |> andMap (D.field "shipments" (D.list (D.map4 Shipment (D.field "number" D.string) (D.field "status" D.string) (D.field "quantity" D.int) (D.field "due" D.string))))
        |> andMap (D.field "late" (D.list (D.map2 (\quantity due -> { quantity = quantity, due = due }) (D.field "quantity" D.int) (D.field "due" D.string))))


view : Context -> { refresh : msg, noOp : msg, discussion : Html msg } -> Remote Order -> Html msg
view ctx config order =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe order |> Maybe.map (.number >> P.orderOf locale) |> Maybe.withDefault (Copy.kind locale "orders"))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "portal"), label = P.back locale }
            , PageHeader.subtitle (P.orderIntro locale)
            , PageHeader.actions (Remote.toMaybe order |> Maybe.map (sendBack ctx) |> Maybe.withDefault [])
            ]
        , Layout.stack [] (RemoteView.view [ RemoteView.id "portal-order", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] order (body ctx config))
        ]


{-| Delivered goods can be sent back: the form starts with this order.
-}
sendBack : Context -> Order -> List (Html msg)
sendBack ctx order =
    if order.delivered > 0 && ctx.can "returns.create" then
        [ Button.view [ Button.secondary, Button.id "order-return", Button.href (Link.internal (Route.href (Route.Route ctx.user.actor.org (Route.Item "returns" "new")) ++ "?order=" ++ Url.percentEncode order.id)), Button.settings ctx.settings ] (Quality.newReturn ctx.locale) ]

    else
        []


body : Context -> { a | noOp : msg, discussion : Html msg } -> Order -> List (Html msg)
body ctx config order =
    let
        locale =
            ctx.locale
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone order.status) (Copy.state locale ++ ": " ++ Status.name locale order.status)
        , Text.caption (P.due locale ++ ": " ++ Date.Text.short locale order.due)
        , Text.caption (P.total locale ++ ": " ++ money ctx order.currency order.total)
        ]
    , Page.Portal.section ctx ctx.user.actor.org "portal-delivery-changes" (P.deliveryChanges locale) order.changes (Page.Portal.changeFields ctx)
    , Progress.view [ Progress.label (P.deliveredOf locale order.delivered order.ordered), Progress.outOf order.delivered (max 1 order.ordered), Progress.showValue, Progress.settings ctx.settings ]
    , invoicesCard ctx order
    , history ctx order.events
    , Text.heading (P.sitesTitle locale)
    , Layout.stack [ Layout.gap 4 ] (List.map (siteCard ctx config) order.sites)
    , config.discussion
    ]


invoicesCard : Context -> Order -> Html msg
invoicesCard ctx order =
    let
        locale =
            ctx.locale

        line invoice =
            Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "invoices" invoice.id))) (P.invoiceOf locale invoice.number)
                , Text.paragraph (money ctx order.currency invoice.gross)
                , Text.caption (P.payBy locale (Date.Text.short locale invoice.due))
                , Badge.status (Ui.statusTone invoice.status) (Status.name locale invoice.status)
                ]
    in
    if List.isEmpty order.invoices then
        Html.text ""

    else
        Card.view [ Card.title (Copy.kind locale "invoices"), Card.id "portal-invoices" ] [ Layout.stack [ Layout.gap 2 ] (List.map line order.invoices) ]


history : Context -> List Event -> Html msg
history ctx events =
    Card.view [ Card.title (P.happened ctx.locale), Card.id "portal-events" ]
        [ Timeline.view [ Timeline.settings ctx.settings, Timeline.compact, Timeline.maxHeight 420, Timeline.ariaLabel (P.happened ctx.locale) ]
            (List.indexedMap
                (\n event ->
                    Timeline.event (String.fromInt n)
                        (Date.posixFromIso event.at |> Maybe.withDefault (Time.millisToPosix 0))
                        (P.event ctx.locale event.code event.number event.quantity)
                        |> Timeline.withTone
                            (if event.code == "delivered" then
                                Theme.Success

                             else
                                Theme.Info
                            )
                )
                events
            )
        ]


siteCard : Context -> { a | noOp : msg } -> Site -> Html msg
siteCard ctx config site =
    let
        locale =
            ctx.locale
    in
    Card.view [ Card.title site.name, Card.id ("portal-site-" ++ site.id) ]
        [ Progress.view
            [ Progress.label (P.deliveredOf locale site.delivered site.ordered)
            , Progress.outOf site.delivered (max 1 site.ordered)
            , Progress.showValue
            , Progress.settings ctx.settings
            ]
        , Layout.stack [ Layout.gap 1 ] (List.map (\l -> Text.strong (P.newDayFor locale l.quantity (Date.Text.short locale l.due))) site.late)
        , Layout.stack [ Layout.gap 1 ] (List.map (\l -> Text.caption (l.product ++ ": " ++ P.deliveredOf locale l.delivered l.quantity)) site.lines)
        , if List.isEmpty site.shipments then
            Text.caption (P.noShipments locale)

          else
            Table.view (\_ -> config.noOp)
                [ Table.rowId Ids.string .number
                , Table.remote (Remote.Loaded site.shipments)
                , Table.columns
                    [ Table.text (Table.columnId "number") (P.shipmentNumber locale) .number [ Table.unsortable ]
                    , Table.text (Table.columnId "due") (P.due locale) (.due >> Date.Text.short locale) [ Table.unsortable ]
                    , Table.text (Table.columnId "quantity") (P.quantity locale) (.quantity >> String.fromInt) [ Table.unsortable ]
                    , Table.status (Table.columnId "status") (P.status locale) (\s -> ( Ui.statusTone s.status, Status.name locale s.status )) [ Table.unsortable ]
                    ]
                , Table.ariaLabel (P.shipmentsTitle locale ++ " " ++ site.name)
                , Table.unpaged
                , Table.settings ctx.settings
                ]
                (Table.init ("portal-shipments-" ++ site.id))
        ]
