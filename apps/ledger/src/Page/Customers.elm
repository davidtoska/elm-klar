module Page.Customers exposing (Model, Msg, enter, init, update, view)

{-| The customers: a `ServerList` with a filter bar and saved views. The filters are the bar's
rule, kept in the address (`/customers?rule=...&page=2`; an address of the old kind,
`/customers?overdue=true`, still opens the list with that filter on). The CSV link is the
server's file of everything that matches the filters and the search.
-}

import Api
import Api.Customers
import Context exposing (Context)
import Copy
import Copy.Customers as Words
import Copy.Lists as Lists
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListFilters as ListFilters
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Api.Customers.Customer
    , asked : Bool
    , viewsLoad : Remote ()
    , keys : Api.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Api.Customers.Customer)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Customers.Customer))
    | GotViews (Result Api.Failure (List SavedViews.SavedView))
    | ReloadViews
    | ViewsStored (Result Api.Failure ())


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "customers" []).state
    , asked = False
    , viewsLoad = Remote.NotAsked
    , keys = Api.initKeys ""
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
enter : String -> String -> Model -> ( Model, Cmd Msg, Effect )
enter seed query start =
    let
        model =
            if start.keys.seed == "" then
                { start | keys = Api.initKeys seed }

            else
                start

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

        ( withViews, viewsCmd ) =
            case model.viewsLoad of
                Remote.NotAsked ->
                    ( { model | viewsLoad = Remote.refresh Remote.NotAsked }, loadViews )

                _ ->
                    ( model, Cmd.none )

        ( next, cmd, effect ) =
            follow withViews
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    ( next, Cmd.batch [ cmd, viewsCmd ], effect )


loadViews : Cmd Msg
loadViews =
    Ui.get "/api/views/customers" (Decode.field "views" (Decode.oneOf [ Decode.list SavedViews.decoder, Decode.null [] ])) GotViews


{-| The saved views are kept on the server, per person: the whole list in one write.
-}
storeViews : List SavedViews.SavedView -> Model -> ( Model, Cmd Msg )
storeViews views model =
    let
        ( key, keys ) =
            Api.takeKey model.keys
    in
    ( { model | keys = keys }
    , Api.request
        { method = "PUT"
        , path = "/api/views/customers"
        , key = key
        , body = Just (Encode.object [ ( "views", Encode.list SavedViews.encode views ) ])
        , decoder = Decode.succeed ()
        , toMsg = ViewsStored
        }
    )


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

        GotViews result ->
            case result of
                Ok views ->
                    follow { model | viewsLoad = Remote.Loaded () } (ServerList.setViews views model.list)

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Unauthorized )

                    else
                        ( { model | viewsLoad = Remote.settle model.viewsLoad (Err (Api.toProblem failure)) }, Cmd.none, NoEffect )

        ReloadViews ->
            ( { model | viewsLoad = Remote.refresh model.viewsLoad }, loadViews, NoEffect )

        ViewsStored result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Unauthorized )

                    else
                        ( { model | keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )

                Ok _ ->
                    ( { model | keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )


follow : Model -> ServerList.Step Int Api.Customers.Customer -> ( Model, Cmd Msg, Effect )
follow start step =
    let
        ( model, storeCmd ) =
            case step.save of
                Just views ->
                    storeViews views start

                Nothing ->
                    ( start, Cmd.none )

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
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch [ cmd, storeCmd ]
    , effect
    )


{-| The server's CSV for what the list shows: the same filters, search and sort, every page.
-}
exportUrl : Model -> String
exportUrl model =
    let
        query =
            ServerList.query model.list

        sort =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Url.Builder.string "q" (String.trim query.search) ]
    in
    Url.Builder.absolute [ "api", "customers", "export.csv" ]
        (sort ++ search ++ List.map (\( name, value ) -> Url.Builder.string name value) (ListFilters.paramsOf paramSpecs (ServerList.rule model.list)))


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
                [ ServerList.viewSavedViews ListMsg
                    [ SavedViews.label (Words.views locale)
                    , SavedViews.remote model.viewsLoad
                    , SavedViews.onRetry ReloadViews
                    , SavedViews.settings settings
                    ]
                    model.list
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
