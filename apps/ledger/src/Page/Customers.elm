module Page.Customers exposing (Model, Msg, enter, init, update, view)

{-| The customers: a `ServerList` with a filter bar and saved views. The filters are the bar's
rule, kept in the address (`/customers?rule=...&page=2`; an address of the old kind,
`/customers?overdue=true`, still opens the list with that filter on). The CSV link is the
server's file of everything that matches the filters and the search.
-}

import Api.Customers
import Context exposing (Context)
import Copy
import Copy.Customers as Words
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListFilters as ListFilters
import Page.ListKit as ListKit
import Page.ListViews as ListViews
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int Api.Customers.Customer
    , asked : Bool
    , views : ListViews.Model
    }


type Msg
    = ListMsg (ServerList.Msg Api.Customers.Customer)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Api.Customers.Customer))
    | ViewsMsg ListViews.Msg


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "customers" []).state
    , asked = False
    , views = ListViews.init
    }


{-| The parameters of the server and what each accepts.
-}
paramSpecs : List ListFilters.Param
paramSpecs =
    [ { name = "active", accepts = \v -> List.member v [ "true", "false" ] }
    , { name = "overdue", accepts = \v -> v == "true" }
    ]


{-| The route was entered, or its address changed: put the list where the address says.
-}
enter : Settings.Settings -> String -> String -> Model -> ( Model, Cmd Msg, Effect )
enter settings seed query model =
    let
        first =
            ServerList.fromQueryString query model.list

        step =
            case ListFilters.legacyRule paramSpecs query of
                Just rule ->
                    if ListFilters.hasRule query then
                        first

                    else
                        let
                            second =
                                ServerList.setRule rule first.state
                        in
                        if List.isEmpty second.requests then
                            first

                        else
                            { second | cmd = Cmd.batch [ first.cmd, second.cmd ] }

                Nothing ->
                    first

        ( views, viewsCmd ) =
            ListViews.open viewsSource settings seed model.views

        ( next, cmd, effect ) =
            follow { model | views = views }
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    ( next, Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd ], effect )


viewsSource : ListViews.Source
viewsSource =
    { list = "customers", builtIn = \_ -> [] }


{-| The fields of the filter bar: what the server can filter on, one `is` condition each.
-}
fields : Locale -> List (Rule.Field Api.Customers.Customer)
fields locale =
    [ Rule.choiceField "active"
        (Words.activeFilter locale)
        [ { value = "true", label = Words.active locale }, { value = "false", label = Words.inactive locale } ]
        (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "overdue" (Lists.overdueOnly locale) [ { value = "true", label = Lists.overdue locale } ] (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    ]


update : Settings.Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update _ msg model =
    case msg of
        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        ViewsMsg inner ->
            let
                answer =
                    ListViews.update viewsSource inner model.list model.views

                ( next, cmd, effect ) =
                    follow { model | views = answer.views } answer.step
            in
            ( next
            , Cmd.batch [ cmd, Cmd.map ViewsMsg answer.cmd ]
            , if answer.ended then
                Unauthorized

              else
                effect
            )


follow : Model -> ServerList.Step Int Api.Customers.Customer -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( views, viewsCmd ) =
            ListViews.keep viewsSource step.save model.views

        ( state, cmd, effect ) =
            ListKit.followRule
                { path = "customers"
                , route = Route.Customers
                , params = ListFilters.paramsOf paramSpecs (ServerList.rule step.state)
                , decoder = Api.Customers.customerDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, views = views, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd ]
    , effect
    )


{-| The server's CSV for what the list shows: the same filters, search and sort, every page.
-}
exportUrl : Model -> String
exportUrl model =
    ListKit.exportUrl "customers" (ListFilters.paramsOf paramSpecs (ServerList.rule model.list)) model.list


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
    in
    ListKit.frame context
        { title = Copy.customers locale
        , intro = Lists.customersIntro locale
        , actions = ListKit.newButton context "customer.manage" Route.CustomerNew (Copy.newCustomer locale)
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ ListViews.view { label = Words.views, list = ListMsg, views = ViewsMsg } settings model.views model.list
                , Layout.spacer
                , Button.view
                    [ Button.secondary
                    , Button.small
                    , Button.icon Icon.download
                    , Button.id "customer-export"
                    , Button.href (Link.serverFile { url = exportUrl model, fileName = "customers.csv" })
                    , Button.settings settings
                    ]
                    (Words.exportCsv locale)
                ]
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.settings settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Lists.customersLabel locale)
                , Table.settings settings
                , Table.columns (columns settings locale)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (Lists.search locale)
                , Table.pageSizes [ 25, 50, 100 ]
                ]
                model.list
            ]
        )
