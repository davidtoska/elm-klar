module Page.Customers exposing (Model, Msg, enter, init, update, view)

{-| The customers: a `ServerList` whose query and filters live in the address
(`/customers?active=true&overdue=true&page=2`). The CSV link is the server's file of everything
that matches the filters and the search.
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
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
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
    , asked : Filters
    , views : SavedViews.State
    , viewsLoad : Remote (List SavedViews.SavedView)
    , keys : Api.Keys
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
    | ViewsMsg SavedViews.Msg
    | GotViews (Result Api.Failure (List SavedViews.SavedView))
    | ReloadViews
    | ViewsStored (Result Api.Failure ())


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "customers" []).state
    , filters = noFilters
    , asked = noFilters
    , views = SavedViews.init "customer-views"
    , viewsLoad = Remote.NotAsked
    , keys = Api.initKeys ""
    }


{-| The route was entered, or its address changed: put the filters and the list where the
address says. A changed filter asks again even when the list's own query is the same.
-}
enter : String -> String -> Model -> ( Model, Cmd Msg, Effect )
enter seed query start =
    let
        model =
            if start.keys.seed == "" then
                { start | keys = Api.initKeys seed }

            else
                start

        wanted =
            filtersFromQuery query

        synced =
            { model | filters = wanted }

        step =
            ServerList.fromQueryString query model.list

        ( withViews, viewsCmd ) =
            case model.viewsLoad of
                Remote.NotAsked ->
                    ( { synced | viewsLoad = Remote.refresh Remote.NotAsked }, loadViews )

                _ ->
                    ( synced, Cmd.none )
    in
    if List.isEmpty step.requests && wanted /= model.asked then
        follow withViews (ServerList.refresh model.list) |> withCmd viewsCmd

    else
        follow withViews step |> withCmd viewsCmd


withCmd : Cmd Msg -> ( Model, Cmd Msg, Effect ) -> ( Model, Cmd Msg, Effect )
withCmd extra ( model, cmd, effect ) =
    ( model, Cmd.batch [ cmd, extra ], effect )


loadViews : Cmd Msg
loadViews =
    Ui.get "/api/views/customers" (Decode.field "views" (Decode.oneOf [ Decode.list SavedViews.decoder, Decode.null [] ])) GotViews


{-| The saved views are kept on the server, per person: the whole list in one write.
-}
storeViews : Settings.Settings -> Model -> ( Model, Cmd Msg )
storeViews settings model =
    let
        ( key, keys ) =
            Api.takeKey model.keys
    in
    ( { model | keys = keys }
    , Api.requestIn (Settings.locale settings)
        { method = "PUT"
        , path = "/api/views/customers"
        , key = key
        , body = Just (Encode.object [ ( "views", Encode.list SavedViews.encode (SavedViews.views model.views) ) ])
        , decoder = Decode.succeed ()
        , toMsg = ViewsStored
        }
    )


{-| The filters a rule says (and none for the rest), and the rule the filters say.
-}
fields : Locale -> List (Rule.Field Api.Customers.Customer)
fields locale =
    [ Rule.choiceField "active"
        (Words.activeFilter locale)
        [ { value = "true", label = Words.active locale }, { value = "false", label = Words.inactive locale } ]
        (\c ->
            if c.active then
                "true"

            else
                "false"
        )
    , Rule.choiceField "overdue" (Words.overdueAmount locale) [ { value = "true", label = Lists.overdueOnly locale } ] (\_ -> "")
    ]


ruleOf : Filters -> Rule.Rule
ruleOf f =
    Rule.allOf
        (List.filterMap identity
            [ if f.active == "" then
                Nothing

              else
                Just (Rule.is "active" f.active)
            , if f.overdue then
                Just (Rule.is "overdue" "true")

              else
                Nothing
            ]
        )


filtersOf : Locale -> Rule.Rule -> Filters
filtersOf locale rule =
    { active =
        case Rule.valuesOf (fields locale) "active" rule of
            Just [ one ] ->
                one

            _ ->
                ""
    , overdue = Rule.valuesOf (fields locale) "overdue" rule == Just [ "true" ]
    }


update : Settings.Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        ViewsMsg inner ->
            let
                ( views, cmd ) =
                    SavedViews.update inner model.views

                next =
                    { model | views = views }

                ( stored, storeCmd ) =
                    if SavedViews.views views /= SavedViews.views model.views then
                        storeViews settings next

                    else
                        ( next, Cmd.none )
            in
            if SavedViews.revision views /= SavedViews.revision model.views then
                -- a view was applied (or "Reset"): its rule becomes the filters, in the address
                let
                    rule =
                        SavedViews.active views |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup

                    ( applied, applyCmd, effect ) =
                        toAddressWith (ListKit.queryOfView (SavedViews.active views) stored.list) { stored | filters = filtersOf (Settings.locale settings) rule }
                in
                ( applied, Cmd.batch [ Cmd.map ViewsMsg cmd, storeCmd, applyCmd ], effect )

            else
                ( stored, Cmd.batch [ Cmd.map ViewsMsg cmd, storeCmd ], NoEffect )

        GotViews result ->
            case result of
                Ok views ->
                    let
                        first =
                            Remote.toMaybe model.viewsLoad == Nothing

                        loaded =
                            { model | viewsLoad = Remote.settle model.viewsLoad (Ok views), views = SavedViews.setViews views model.views }
                    in
                    case SavedViews.defaultView loaded.views of
                        Just preferred ->
                            -- arriving at a bare list opens the person's default view; an address with filters wins
                            if first && loaded.filters == noFilters then
                                toAddress
                                    { loaded
                                        | views = SavedViews.apply preferred.name loaded.views
                                        , filters = filtersOf (Settings.locale settings) preferred.rule
                                    }

                            else
                                ( loaded, Cmd.none, NoEffect )

                        Nothing ->
                            ( loaded, Cmd.none, NoEffect )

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
toAddress =
    toAddressWith []


{-| The same, with list parameters (search, sort, page size) written ahead of the filters.
-}
toAddressWith : List ( String, String ) -> Model -> ( Model, Cmd Msg, Effect )
toAddressWith listParams wanted =
    ( wanted, Cmd.none, GoTo (Route.href Route.Customers ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (listParams ++ params wanted.filters))) )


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
    ( { model
        | list = state
        , asked =
            if List.isEmpty step.requests then
                model.asked

            else
                model.filters
      }
    , cmd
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
        (sort ++ search ++ List.map (\( name, value ) -> Url.Builder.string name value) (params model.filters))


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
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (Words.activeFilter locale)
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
                , SavedViews.view ViewsMsg
                    [ SavedViews.currentRule (ruleOf f)
                    , SavedViews.currentQuery (ServerList.query model.list)
                    , SavedViews.label (Words.views locale)
                    , SavedViews.remote model.viewsLoad
                    , SavedViews.onRetry ReloadViews
                    , SavedViews.settings settings
                    ]
                    model.views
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
