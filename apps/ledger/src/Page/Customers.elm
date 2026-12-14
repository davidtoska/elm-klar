module Page.Customers exposing (Model, Msg, enter, init, update, view)

{-| The customers: a `ServerList` whose query lives in the address (`/customers?page=2`).
-}

import Api
import Api.Customers
import Context exposing (Context)
import Copy
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int Api.Customers.Customer }


type Msg
    = ListMsg (ServerList.Msg Api.Customers.Customer)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Customers.Customer))


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "customers" []).state }


{-| The route was entered, or its address changed: put the list where the address says.
-}
enter : String -> Model -> ( Model, Cmd Msg, Effect )
enter query model =
    if ListKit.written [] query model.list then
        ( model, Cmd.none, NoEffect )

    else
        follow model (ServerList.fromQueryString query model.list)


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


follow : Model -> ServerList.Step Int Api.Customers.Customer -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { path = "customers"
                , route = Route.Customers
                , params = []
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
    , Table.int (Table.columnId "invoices") (Copy.invoices locale) .invoices [ Table.unsortable, Table.alignRight, Table.width 100 ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    ListKit.frame context
        { title = Copy.customers locale
        , intro = Lists.customersIntro locale
        , actions = ListKit.newButton context "customer.manage" Route.CustomerNew (Copy.newCustomer locale)
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (Lists.customersLabel locale)
            , Table.settings context.settings
            , Table.columns (columns context.settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (Lists.search locale)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.list
        )
