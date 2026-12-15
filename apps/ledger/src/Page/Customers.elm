module Page.Customers exposing (Model, Msg, enter, init, update, view)

{-| The customers: a `ServerList` whose query and filters live in the address
(`/customers?active=true&overdue=true&page=2`).

-- KLAR GAP: the server's CSV of everything that matches (`/api/customers/export.csv` with the
-- list's parameters) cannot be offered as a link: `Link.external` takes absolute http(s)
-- addresses only and `Link.internal` is taken for a route. The page offers the on-screen
-- export of `Table.exportCsv` instead.

-}

import Api
import Api.Customers
import Context exposing (Context)
import Copy
import Copy.Customers as Words
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Button as Button
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Model =
    { list : ServerList.State Int Api.Customers.Customer
    , filters : Filters
    }


type alias Filters =
    { active : String
    , overdue : Bool
    }


noFilters : Filters
noFilters =
    { active = "", overdue = False }


type Msg
    = ListMsg (ServerList.Msg Api.Customers.Customer)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Customers.Customer))
    | ActiveChosen String
    | OverdueChosen Bool
    | ClearFilters


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "customers" []).state
    , filters = noFilters
    }


{-| The route was entered, or its address changed: put the filters and the list where the
address says. A changed filter asks again even when the list's own query is the same.
-}
enter : String -> Model -> ( Model, Cmd Msg, Effect )
enter query model =
    let
        wanted =
            filtersFromQuery query

        synced =
            { model | filters = wanted }

        step =
            ServerList.fromQueryString query model.list
    in
    if wanted == model.filters && ListKit.written (params wanted) query model.list then
        ( model, Cmd.none, NoEffect )

    else if List.isEmpty step.requests && wanted /= model.filters then
        follow synced (ServerList.refresh model.list)

    else
        follow synced step


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        ActiveChosen active ->
            toAddress { model | filters = { active = active, overdue = model.filters.overdue } }

        OverdueChosen overdue ->
            toAddress { model | filters = { active = model.filters.active, overdue = overdue } }

        ClearFilters ->
            toAddress { model | filters = noFilters }


{-| A changed filter goes to the address; `enter` then asks the server (page 1).
-}
toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( wanted, Cmd.none, GoTo (Route.href Route.Customers ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (params wanted.filters))) )


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "")
        [ ( "active", f.active )
        , ( "overdue"
          , if f.overdue then
                "true"

            else
                ""
          )
        ]


filtersFromQuery : String -> Filters
filtersFromQuery query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Url.percentDecode value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )

        get name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""
    in
    { active =
        if List.member (get "active") [ "true", "false" ] then
            get "active"

        else
            ""
    , overdue = get "overdue" == "true"
    }


follow : Model -> ServerList.Step Int Api.Customers.Customer -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { path = "customers"
                , route = Route.Customers
                , params = params model.filters
                , decoder = Api.Customers.customerDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


columns : Settings.Settings -> Locale -> List (Table.Column Api.Customers.Customer Msg)
columns settings locale =
    [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 110, Table.cell (\c -> ListKit.link settings (Route.CustomerDetail c.id) c.number) ]
    , Table.text (Table.columnId "name") (Lists.name locale) .name [ Table.minWidth 240 ]
    , Table.text (Table.columnId "country") (Lists.country locale) .country [ Table.width 100 ]
    , Table.text (Table.columnId "currency") (Lists.currency locale) .currency [ Table.width 100 ]
    , Table.money (Table.columnId "outstanding") (Lists.outstanding locale) .outstanding []
    , Table.money (Table.columnId "overdue") (Words.overdueAmount locale) .overdue []
    , Table.text (Table.columnId "lastInvoice") (Words.lastInvoice locale) (\c -> Ui.date settings c.lastInvoice) [ Table.width 130 ]
    , Table.int (Table.columnId "invoices") (Copy.invoices locale) .invoices [ Table.unsortable, Table.alignRight, Table.width 100 ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        f =
            model.filters
    in
    ListKit.frame context
        { title = Copy.customers locale
        , intro = Lists.customersIntro locale
        , actions = ListKit.newButton context "customer.manage" Route.CustomerNew (Copy.newCustomer locale)
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ SegmentedControl.view
                    [ SegmentedControl.label (Words.activeFilter locale)
                    , SegmentedControl.id "customer-active"
                    , SegmentedControl.options
                        [ SegmentedControl.option "" (Lists.filterAll locale)
                        , SegmentedControl.option "true" (Words.active locale)
                        , SegmentedControl.option "false" (Words.inactive locale)
                        ]
                    , SegmentedControl.selected f.active
                    , SegmentedControl.onChange ActiveChosen
                    ]
                , Switch.view
                    [ Switch.label (Lists.overdueOnly locale)
                    , Switch.id "customer-overdue"
                    , Switch.checked f.overdue
                    , Switch.onCheck OverdueChosen
                    , Switch.settings settings
                    ]
                , if f /= noFilters then
                    Button.view [ Button.secondary, Button.small, Button.id "customer-clear", Button.onClick ClearFilters, Button.settings settings ] (Lists.clearFilters locale)

                  else
                    Html.text ""
                ]
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Lists.customersLabel locale)
                , Table.settings settings
                , Table.columns (columns settings locale)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (Lists.search locale)
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.exportCsv "customers.csv"
                ]
                model.list
            ]
        )
