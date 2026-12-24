module Page.Product exposing (Config, Model, Msg, init, update, view)

{-| Screen 41, Product (H28): what is known about one product in five tabs: the facts with its
substitutes, the stock per warehouse, its prices with their history, the open demand and supply
with the movements of twelve months, and the history. A warehouse member reads the stock of their
own warehouses only, and the cost comes for the roles that may see margins (the server).
-}

import Api.Catalog exposing (Flow, Price, Product, StockRow)
import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy.Catalog as T
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Customer
import Route


{-| The open tab. The small tables show every row and keep no state.
-}
type alias Model =
    { tabs : Tabs.State String }


type Msg
    = TabsMsg (Tabs.Msg String)
    | TableMsg


init : Model
init =
    { tabs = Tabs.init "product-tabs" "overview" }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TabsMsg inner ->
            Tabs.update inner model.tabs |> Tuple.mapBoth (\tabs -> { model | tabs = tabs }) (Cmd.map TabsMsg)

        TableMsg ->
            ( model, Cmd.none )


type alias Config msg =
    { toMsg : Msg -> msg
    , command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    }


view : Context -> Config msg -> Model -> Remote Product -> Html msg
view ctx config model remote =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe remote |> Maybe.map .title |> Maybe.withDefault (T.loadProduct ctx.locale))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "products"), label = T.catalogue ctx.locale }
            , PageHeader.actions (Remote.toMaybe remote |> Maybe.map (headerActions ctx config) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "product-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config model))
        ]


{-| The form covers `edit`, `set-substitutes` and `set-reorder`; discontinuing has its own reason.
-}
headerActions : Context -> Config msg -> Product -> List (Html msg)
headerActions ctx config product =
    let
        button : Action -> Maybe (Html msg)
        button action =
            case action.id of
                "edit" ->
                    Just (Button.view [ Button.primary, Button.icon Icon.edit, Button.id "product-edit", Button.href (Link.internal (Route.href (Route.Route ctx.user.actor.org (Route.Edit "products" product.id)))), Button.settings ctx.settings ] (T.editProduct ctx.locale))

                "discontinue" ->
                    Just (Button.view [ Button.secondary, Button.id "action-discontinue", Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ] action.label)

                _ ->
                    Nothing
    in
    List.filterMap button product.actions


body : Context -> Config msg -> Model -> Product -> List (Html msg)
body ctx config model product =
    let
        locale =
            ctx.locale

        toMsg =
            config.toMsg
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        (Badge.status
            (if product.status == "active" then
                Theme.Success

             else
                Theme.Neutral
            )
            (T.stateName locale product.status)
            :: Text.mono product.sku
            :: List.map (\tag -> Badge.view [ Badge.tone Theme.Info, Badge.settings ctx.settings ] tag) product.tags
        )
    , if product.status == "discontinued" then
        Alert.view [ Alert.tone Theme.Warning, Alert.id "product-discontinued", Alert.settings ctx.settings ] (T.discontinuedNotice locale)

      else
        Html.text ""
    , Tabs.view (TabsMsg >> toMsg)
        [ Tabs.ariaLabel (T.tabs locale)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ Tabs.tab "overview" (T.overview locale) |> Tabs.withPanel (\_ -> overview ctx product)
            , Tabs.tab "stock" (T.stock locale) |> Tabs.withPanel (\_ -> stockTable ctx toMsg product)
            , Tabs.tab "prices" (T.prices locale) |> Tabs.withPanel (\_ -> pricesTable ctx toMsg product.prices)
            , Tabs.tab "flow" (T.flow locale) |> Tabs.withPanel (\_ -> flowPanel ctx toMsg product)
            , Tabs.tab "history" (T.history locale) |> Tabs.withCount (List.length product.history) |> Tabs.withPanel (\_ -> Page.Customer.historyPanel ctx (T.history locale) product.history)
            ]
        ]
        model.tabs
    ]


money : Context -> String -> Int -> String
money ctx code minor =
    Money.currency code |> Maybe.andThen (\currency -> Money.fromMinor currency minor) |> Maybe.map (Money.toString ctx.locale) |> Maybe.withDefault ""


overview : Context -> Product -> Html msg
overview ctx product =
    let
        locale =
            ctx.locale

        link kind id label =
            Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org kind id))) label
    in
    Layout.grid [ Layout.minColumn 320, Layout.gap 6 ]
        [ Card.view [ Card.title (T.facts locale), Card.id "product-facts" ]
            [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                ([ DescriptionList.text (T.category locale) (Locale.pick locale { en = product.category.nameEn, nb = product.category.nameNb }) |> DescriptionList.fullWidth
                 , DescriptionList.text (T.price locale) (money ctx product.currency product.price)
                 , DescriptionList.text (T.vat locale) (T.vatRate product.vatBp)
                 ]
                    ++ (case product.cost of
                            Just cost ->
                                [ DescriptionList.text (T.cost locale) (money ctx product.currency cost) ]

                            Nothing ->
                                []
                       )
                    ++ [ DescriptionList.text (T.ean locale) product.ean
                       , DescriptionList.text (T.unit locale) (T.unitName locale product.unit)
                       , DescriptionList.text (T.packSize locale) (String.fromInt product.packSize)
                       , if product.supplier == "" then
                            DescriptionList.text (T.supplier locale) (T.none locale)

                         else if ctx.can "supply.read" then
                            DescriptionList.html (T.supplier locale) (link "suppliers" product.supplier product.supplierTitle)

                         else
                            DescriptionList.text (T.supplier locale) product.supplierTitle
                       ]
                    ++ (if product.discontinuedAt == "" then
                            []

                        else
                            [ DescriptionList.text (T.discontinuedOn locale) (date ctx product.discontinuedAt) ]
                       )
                )
            ]
        , Card.view [ Card.title (T.substitutes locale), Card.id "product-substitutes" ]
            [ if List.isEmpty product.substitutes then
                Text.paragraph (T.noSubstitutes locale)

              else
                Layout.stack [ Layout.gap 3 ]
                    (List.map
                        (\s ->
                            Layout.row [ Layout.gap 3, Layout.wrap ]
                                [ link "products" s.id s.title
                                , Text.mono s.number
                                , if s.status == "active" then
                                    Html.text ""

                                  else
                                    Badge.status Theme.Neutral (T.stateName locale s.status)
                                ]
                        )
                        product.substitutes
                    )
            ]
        ]


stockTable : Context -> (Msg -> msg) -> Product -> Html msg
stockTable ctx toMsg product =
    let
        locale =
            ctx.locale

        count key label read =
            Table.int (Table.columnId key) label read [ Table.alignRight, Table.width 125 ]

        total key label read =
            Table.int (Table.columnId key) label read [ Table.alignRight, Table.width 105, Table.footerSum ]
    in
    small ctx
        toMsg
        "product-stock"
        (T.stock locale)
        (T.noStock locale)
        (\row -> row.warehouse)
        [ Table.text (Table.columnId "warehouse") (T.warehouse locale) .title [ Table.minWidth 140, Table.footer (\_ -> T.total locale) ]
        , total "onHand" (T.onHand locale) .onHand
        , total "held" (T.held locale) .held
        , total "reserved" (T.reserved locale) .reserved
        , total "available" (T.available locale) .available
        , total "incoming" (T.incoming locale) .incoming
        , count "point" (T.point locale) .point
        , Table.custom (Table.columnId "below") "" (belowMark ctx) [ Table.unsortable, Table.width 180 ]
        ]
        product.stock


belowMark : Context -> StockRow -> Html msg
belowMark ctx row =
    if row.below then
        Badge.status Theme.Warning (T.below ctx.locale)

    else
        Html.text ""


pricesTable : Context -> (Msg -> msg) -> List Price -> Html msg
pricesTable ctx toMsg prices =
    let
        locale =
            ctx.locale

        state price =
            if price.current then
                ( Theme.Success, T.inForce locale )

            else if List.any (\p -> p.list == price.list && p.current && p.validFrom > price.validFrom) prices then
                ( Theme.Neutral, T.earlier locale )

            else
                ( Theme.Info, T.later locale )
    in
    small ctx
        toMsg
        "product-prices"
        (T.prices locale)
        (T.noPrices locale)
        (\price -> price.list ++ "/" ++ price.validFrom)
        [ Table.text (Table.columnId "list") (T.priceList locale) .title [ Table.minWidth 200 ]
        , Table.text (Table.columnId "price") (T.price locale) (.price >> Maybe.map (Money.toString locale) >> Maybe.withDefault "") [ Table.alignRight, Table.unsortable, Table.width 150 ]
        , Table.text (Table.columnId "from") (T.validFrom locale) (.validFrom >> date ctx) [ Table.unsortable, Table.width 140 ]
        , Table.status (Table.columnId "state") (T.state locale) state [ Table.width 130 ]
        ]
        prices


flowPanel : Context -> (Msg -> msg) -> Product -> Html msg
flowPanel ctx toMsg product =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 6 ]
        [ Card.view [ Card.id "product-movements" ]
            [ Chart.line
                [ Chart.id "product-movements-chart"
                , Chart.title (T.movements locale)
                , Chart.description (T.movementsNote locale)
                , Chart.dates (List.filterMap (.month >> Date.fromIso) product.months)
                , Chart.unit (T.units locale)
                , Chart.includeZero
                , Chart.emptyText (T.noMovements locale)
                , Chart.settings ctx.settings
                ]
                [ Chart.series (T.received locale) (List.map (.received >> toFloat) product.months)
                , Chart.series (T.shipped locale) (List.map (.shipped >> toFloat) product.months)
                ]
            ]
        , Card.view [ Card.title (T.demand locale), Card.id "product-demand" ] [ flowTable ctx toMsg "orders" "product-demand-table" (T.demand locale) (T.customer locale) (T.noDemand locale) product.demand ]
        , if ctx.can "supply.read" then
            Card.view [ Card.title (T.supply locale), Card.id "product-supply" ] [ flowTable ctx toMsg "purchases" "product-supply-table" (T.supply locale) (T.supplier locale) (T.noSupply locale) product.supply ]

          else
            Html.text ""
        ]


flowTable : Context -> (Msg -> msg) -> String -> String -> String -> String -> String -> List Flow -> Html msg
flowTable ctx toMsg kind id label party nothing rows =
    let
        locale =
            ctx.locale
    in
    small ctx
        toMsg
        id
        label
        nothing
        (\row -> row.id ++ "/" ++ row.due ++ "/" ++ String.fromInt row.quantity ++ "/" ++ String.fromInt row.covered)
        ([ Table.link (Table.columnId "number") (T.number locale) { text = .number, target = \r -> Link.internal (Route.href (Route.forRecord ctx.user.actor.org kind r.id)) } [ Table.width 130 ]
         , Table.text (Table.columnId "party") party .party [ Table.minWidth 180 ]
         , Table.text (Table.columnId "due") (T.due locale) (.due >> date ctx) [ Table.unsortable, Table.width 130 ]
         , Table.int (Table.columnId "quantity") (T.quantity locale) .quantity [ Table.alignRight, Table.width 110, Table.footerSum ]
         ]
            ++ (if kind == "orders" then
                    [ Table.int (Table.columnId "covered") (T.covered locale) .covered [ Table.alignRight, Table.width 110, Table.footerSum ] ]

                else
                    []
               )
        )
        rows


{-| A table that shows all its rows and keeps no state.
-}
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


date : Context -> String -> String
date ctx iso =
    Date.fromIso iso |> Maybe.map (Format.date ctx.locale) |> Maybe.withDefault iso
