module Page.Supplier exposing (Config, Model, Msg, init, update, view)

{-| Screen 45, Supplier (H30): the terms and the contact, the agreed and the measured lead time, the
share of purchases on time by month, what was paid for each product, and the documents.
-}

import Api.Sourcing exposing (Document, Month, PricePoint, Supplier)
import Context exposing (Context)
import Copy.Sourcing as T
import Copy.Supply
import Date.Text
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Tabs as Tabs
import Page.Customer
import Route
import Ui


type alias Model =
    Tabs.State String


type Msg
    = TabsMsg (Tabs.Msg String)
    | TableMsg


init : Model
init =
    Tabs.init "supplier-tabs" "overview"


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TabsMsg inner ->
            Tabs.update inner model |> Tuple.mapSecond (Cmd.map TabsMsg)

        TableMsg ->
            ( model, Cmd.none )


type alias Config msg =
    { toMsg : Msg -> msg, refresh : msg, editor : Html msg }


view : Context -> Config msg -> Model -> Remote Supplier -> Html msg
view ctx config model remote =
    let
        edit supplier =
            if List.any (\action -> action.id == "edit") supplier.actions then
                [ Button.view [ Button.primary, Button.icon Icon.edit, Button.id "supplier-edit", Button.href (Link.internal (Route.href (Route.Route ctx.user.actor.org (Route.Edit "suppliers" supplier.id)))), Button.settings ctx.settings ] (T.editSupplier ctx.locale) ]

            else
                []
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe remote |> Maybe.map .title |> Maybe.withDefault (T.loadingSupplier ctx.locale))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "suppliers"), label = T.suppliers ctx.locale }
            , PageHeader.actions (Remote.toMaybe remote |> Maybe.map edit |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "supplier-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config.toMsg model))
        ]


body : Context -> (Msg -> msg) -> Model -> Supplier -> List (Html msg)
body ctx toMsg model supplier =
    let
        locale =
            ctx.locale

        counted id label rows =
            Tabs.tab id label |> Tabs.withCount (List.length rows)
    in
    [ Tabs.view (TabsMsg >> toMsg)
        [ Tabs.ariaLabel (T.supplierTabs locale)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ Tabs.tab "overview" (T.overview locale) |> Tabs.withPanel (\_ -> overview ctx supplier)
            , counted "prices" (T.prices locale) supplier.prices |> Tabs.withPanel (\_ -> prices ctx toMsg supplier.prices)
            , counted "purchases" (T.purchases locale) supplier.purchases |> Tabs.withPanel (\_ -> documents ctx toMsg "purchases" (T.purchases locale) (T.noPurchases locale) supplier.purchases)
            , counted "offers" (T.offers locale) supplier.offers |> Tabs.withPanel (\_ -> documents ctx toMsg "offers" (T.offers locale) (T.noOffers locale) supplier.offers)
            , Tabs.tab "history" (T.history locale) |> Tabs.withCount (List.length supplier.history) |> Tabs.withPanel (\_ -> Page.Customer.historyPanel ctx (T.history locale) supplier.history)
            ]
        ]
        model
    ]


overview : Context -> Supplier -> Html msg
overview ctx supplier =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 6 ]
        [ Card.view [ Card.title (T.terms locale), Card.id "supplier-facts" ]
            [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
                [ DescriptionList.text (T.number locale) supplier.number
                , DescriptionList.text (T.currency locale) supplier.currency
                , DescriptionList.text (T.minOrder locale) (String.fromInt supplier.minOrder)
                , DescriptionList.text (T.agreedLead locale) (T.days locale supplier.leadDays)
                , DescriptionList.text (T.measuredLead locale) (T.leadText locale supplier.lead)
                , DescriptionList.text (T.onTime locale) (T.onTimeText locale supplier.onTime supplier.due)
                , DescriptionList.text (T.contact locale) supplier.contact
                , DescriptionList.text (T.email locale) supplier.email
                , DescriptionList.text (T.phone locale) supplier.phone
                , DescriptionList.text (T.preferredFor locale) (T.products locale supplier.products)
                ]
            ]
        , Card.view [ Card.id "supplier-on-time" ]
            [ Chart.line
                [ Chart.id "supplier-on-time-chart"
                , Chart.title (T.onTimeChart locale)
                , Chart.description (T.onTimeNote locale)
                , Chart.dates (List.filterMap (.month >> Date.fromIso) supplier.months)
                , Chart.unit (T.percent locale)
                , Chart.yMin 0
                , Chart.yMax 100
                , Chart.emptyText (T.noOnTime locale)
                , Chart.settings ctx.settings
                ]
                [ Chart.seriesMaybe (T.share locale) (List.map share supplier.months) ]
            ]
        ]


share : Month -> Maybe Float
share month =
    if month.due == 0 then
        Nothing

    else
        Just (toFloat (round (100 * toFloat month.onTime / toFloat month.due)))


{-| What was paid, grouped by product, the newest purchase first.
-}
prices : Context -> (Msg -> msg) -> List PricePoint -> Html msg
prices ctx toMsg rows =
    let
        locale =
            ctx.locale

        link kind id =
            Link.internal (Route.href (Route.forRecord ctx.user.actor.org kind id))
    in
    small ctx
        toMsg
        "supplier-prices"
        (T.prices locale)
        (T.noPrices locale)
        (\p -> p.purchase ++ "/" ++ p.product)
        [ Table.link (Table.columnId "product") (T.product locale) { text = \p -> p.sku ++ " · " ++ p.title, target = \p -> link "products" p.product } [ Table.minWidth 240 ]
        , Table.money (Table.columnId "cost") (T.unitPrice locale) .cost []
        , Table.int (Table.columnId "quantity") (T.quantity locale) .quantity [ Table.alignRight, Table.width 100 ]
        , Table.text (Table.columnId "date") (T.ordered locale) (.date >> Date.Text.short locale) [ Table.width 130 ]
        , Table.link (Table.columnId "purchase") (T.purchase locale) { text = .number, target = \p -> link "purchases" p.purchase } [ Table.width 130 ]
        ]
        (List.sortBy (\p -> p.title) rows)


documents : Context -> (Msg -> msg) -> String -> String -> String -> List Document -> Html msg
documents ctx toMsg kind label nothing rows =
    let
        locale =
            ctx.locale

        state row =
            ( Ui.statusTone row.status
            , if kind == "offers" then
                T.stateName locale row.status

              else
                Copy.Supply.stepLabel locale row.status
            )
    in
    small ctx
        toMsg
        ("supplier-" ++ kind)
        label
        nothing
        .id
        [ Table.link (Table.columnId "number") (T.number locale) { text = .number, target = \d -> Link.internal (Route.href (Route.forRecord ctx.user.actor.org kind d.id)) } [ Table.width 130 ]
        , Table.text (Table.columnId "title") (T.document locale) .title [ Table.minWidth 220 ]
        , Table.text (Table.columnId "date") (T.date locale) (.date >> Date.Text.short locale) [ Table.width 130 ]
        , Table.money (Table.columnId "amount") (T.amount locale) .amount []
        , Table.status (Table.columnId "status") (T.state locale) state [ Table.width 170 ]
        ]
        rows


small : Context -> (Msg -> msg) -> String -> String -> String -> (row -> String) -> List (Table.Column row msg) -> List row -> Html msg
small ctx toMsg id label nothing key columns rows =
    Table.view (\_ -> toMsg TableMsg)
        [ Table.ariaLabel label
        , Table.rowId Ids.string key
        , Table.remote (Remote.Loaded rows)
        , Table.columns columns
        , Table.sortableColumns []
        , Table.unpaged
        , Table.emptyState [ EmptyState.title nothing ]
        , Table.settings ctx.settings
        ]
        (Table.init id)
