module Page.AccountLedger exposing (Model, Msg, enter, init, isFor, update, view)

{-| The account ledger (screen 4): the postings of one account for a date range, in the fixed
order date then entry (one toggle turns it around), with the opening balance, the closing balance
and the totals of the whole range in a `Stat` row, because the server's footer covers one page.
No column sorts and there is no search. The date range, the counterparty and the order live in
the address (`/accounts/12?from=2026-01-01&customer=7&dir=desc`). With a counterparty chosen the
running balance means nothing and is left out.
-}

import Api.Accounts exposing (Account, Line, LinesAnswer)
import Api.Customers
import Api.Json
import Context exposing (Context)
import Copy
import Copy.Accounts as Words
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Model =
    { id : Int
    , account : Remote Account
    , list : ServerList.State Int Line
    , stats : Remote LinesAnswer
    , filters : Filters
    , asked : Maybe Filters
    , range : DateRangePicker.State
    , customers : Remote (List (Select.Option Int))
    , customer : Select.State Int
    }


type alias Filters =
    { from : String
    , to : String
    , customer : String
    , dir : String
    }


noFilters : Filters
noFilters =
    { from = "", to = "", customer = "", dir = "" }


type Msg
    = GotAccount (Result Remote.Problem Account)
    | GotCustomers (Result Remote.Problem (List Api.Customers.Customer))
    | GotStats Filters (Result Remote.Problem LinesAnswer)
    | ListMsg (ServerList.Msg Line)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Line))
    | OrderChosen String
    | CustomerMsg (Select.Msg Int)
    | RangeMsg DateRangePicker.Msg
    | ClearFilters
    | Reload


init : Int -> Model
init id =
    { id = id
    , account = Remote.NotAsked
    , list = (ServerList.init "ledger" []).state
    , stats = Remote.NotAsked
    , filters = noFilters
    , asked = Nothing
    , range = DateRangePicker.init "ledger-range"
    , customers = Remote.NotAsked
    , customer = Select.init "ledger-customer"
    }


isFor : Int -> Model -> Bool
isFor id model =
    model.id == id


{-| The page is opened: load the account and the customers of the filter, then follow the address.
-}
open : Settings -> String -> Model -> ( Model, Cmd Msg, Effect )
open settings query model =
    let
        start =
            { model | account = Remote.NotAsked |> Remote.refresh, customers = Remote.NotAsked |> Remote.refresh }

        ( next, cmd, effect ) =
            enter settings query start
    in
    ( next
    , Cmd.batch
        [ cmd
        , Ui.get ("/api/accounts/" ++ String.fromInt model.id) Api.Accounts.accountDecoder GotAccount
        , Ui.get "/api/customers?pageSize=200&sort=name" (Api.Json.listDecoder Api.Customers.customerDecoder) GotCustomers
        ]
    , effect
    )


{-| The address says what the list shows. Filters other than those last asked with ask again, also when
the list's own query is the same; `model.filters` cannot tell, since a control puts its value there
before the address follows.
-}
enter : Settings -> String -> Model -> ( Model, Cmd Msg, Effect )
enter settings query model =
    case model.account of
        Remote.NotAsked ->
            open settings query model

        _ ->
            enterAgain settings query model


enterAgain : Settings -> String -> Model -> ( Model, Cmd Msg, Effect )
enterAgain settings query model =
    let
        wanted =
            filtersFromQuery query

        synced =
            { model
                | filters = wanted
                , range = ListKit.showDays settings ( wanted.from, wanted.to ) model.range
                , customer = Select.setValue (String.toInt wanted.customer) model.customer
            }

        step =
            ServerList.fromQueryString query model.list

        changed =
            Just wanted /= model.asked

        ( next, cmd, effect ) =
            if List.isEmpty step.requests && changed then
                follow synced (ServerList.refresh model.list)

            else
                follow synced step
    in
    if changed || Remote.isFailed model.stats then
        ( { next | stats = Remote.refresh next.stats }, Cmd.batch [ cmd, statsCmd next ], effect )

    else
        ( next, cmd, effect )


statsCmd : Model -> Cmd Msg
statsCmd model =
    Ui.get
        ("/api/accounts/" ++ String.fromInt model.id ++ "/lines" ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (( "pageSize", "1" ) :: params model.filters)))
        Api.Accounts.linesAnswerDecoder
        (GotStats model.filters)


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        GotAccount result ->
            let
                ( account, effect ) =
                    Ui.settle model.account result
            in
            ( { model | account = account }, Cmd.none, effect )

        GotCustomers result ->
            let
                ( customers, effect ) =
                    Ui.settle model.customers
                        (Result.map (List.map (\c -> Select.option c.id (c.number ++ " " ++ c.name))) result)
            in
            ( { model | customers = customers }, Cmd.none, effect )

        GotStats filters result ->
            if filters /= model.filters then
                -- the totals of a filter that is left behind
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( stats, effect ) =
                        Ui.settle model.stats result
                in
                ( { model | stats = stats }, Cmd.none, effect )

        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        OrderChosen dir ->
            toAddress { model | filters = setDir dir model.filters }

        CustomerMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.customer

                chosen =
                    Select.value select |> Maybe.map String.fromInt |> Maybe.withDefault ""
            in
            if chosen /= model.filters.customer then
                let
                    ( next, _, effect ) =
                        toAddress { model | customer = select, filters = setCustomer chosen model.filters }
                in
                ( next, Cmd.map CustomerMsg cmd, effect )

            else
                ( { model | customer = select }, Cmd.map CustomerMsg cmd, NoEffect )

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range
            in
            case ListKit.newDays ( model.filters.from, model.filters.to ) range of
                Just days ->
                    let
                        ( next, _, effect ) =
                            toAddress { model | range = range, filters = setRange days model.filters }
                    in
                    ( next, Cmd.map RangeMsg cmd, effect )

                Nothing ->
                    ( { model | range = range }, Cmd.map RangeMsg cmd, NoEffect )

        ClearFilters ->
            toAddress { model | filters = noFilters, range = DateRangePicker.clear model.range }

        Reload ->
            ( { model | account = Remote.refresh model.account }
            , Ui.get ("/api/accounts/" ++ String.fromInt model.id) Api.Accounts.accountDecoder GotAccount
            , NoEffect
            )


setDir : String -> Filters -> Filters
setDir dir filters =
    { filters | dir = dir }


setCustomer : String -> Filters -> Filters
setCustomer customer filters =
    { filters | customer = customer }


setRange : ( String, String ) -> Filters -> Filters
setRange ( from, to ) filters =
    { filters | from = from, to = to }


{-| A changed filter goes to the address; `enter` then asks the server (page 1).
-}
toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( wanted
    , Cmd.none
    , GoTo (Route.href (Route.AccountDetail wanted.id) ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (params wanted.filters)))
    )


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "")
        [ ( "from", f.from )
        , ( "to", f.to )
        , ( "customer", f.customer )
        , ( "dir", f.dir )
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

        day name =
            if Date.fromIso (get name) == Nothing then
                ""

            else
                get name
    in
    { from = day "from"
    , to = day "to"
    , customer = get "customer" |> String.toInt |> Maybe.map String.fromInt |> Maybe.withDefault ""
    , dir =
        if get "dir" == "desc" then
            "desc"

        else
            ""
    }


follow : Model -> ServerList.Step Int Line -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { path = "accounts/" ++ String.fromInt model.id ++ "/lines"
                , route = Route.AccountDetail model.id
                , params = params model.filters
                , decoder = Api.Accounts.lineDecoder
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
                Just model.filters
      }
    , cmd
    , effect
    )



-- VIEW


columns : Settings -> Locale -> Bool -> List (Table.Column Line Msg)
columns settings locale withBalance =
    [ Table.text (Table.columnId "date") (Lists.date locale) (\l -> Ui.date settings l.date) [ Table.width 130, Table.unsortable ]
    , Table.text (Table.columnId "entry")
        (Words.entryCol locale)
        .number
        [ Table.width 120, Table.unsortable, Table.cell (\l -> ListKit.link settings (Route.JournalDetail l.entryId) l.number) ]
    , Table.text (Table.columnId "memo") (Words.memoCol locale) (Ui.memo locale) [ Table.minWidth 200, Table.unsortable ]
    , Table.money (Table.columnId "debit") (Words.debit locale) .debit [ Table.unsortable ]
    , Table.money (Table.columnId "credit") (Words.credit locale) .credit [ Table.unsortable ]
    ]
        ++ (if withBalance then
                [ Table.money (Table.columnId "balance")
                    (Words.runningBalance locale)
                    (\l -> l.balance |> Maybe.withDefault (Api.Accounts.nokOf 0))
                    [ Table.unsortable ]
                ]

            else
                []
           )


exportUrl : Model -> String
exportUrl model =
    "/api/accounts/" ++ String.fromInt model.id ++ "/lines/export.csv" ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (params model.filters))


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        f =
            model.filters

        title =
            case Remote.toMaybe model.account of
                Just a ->
                    a.code ++ " " ++ Api.Accounts.nameIn locale a

                Nothing ->
                    Words.ledgerLabel locale

        rangeText =
            if String.isEmpty f.from && String.isEmpty f.to then
                ""

            else
                Ui.date settings f.from ++ " - " ++ Ui.date settings f.to
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = title
            , subtitle = Words.ledgerIntro locale
            , back = Just ( Route.href Route.Accounts, Words.back locale )
            , actions =
                (if Context.can context "account.manage" then
                    [ Button.view
                        [ Button.secondary
                        , Button.id "ledger-edit"
                        , Button.icon Icon.edit
                        , Button.href (Link.internal (Route.href (Route.AccountEdit model.id)))
                        , Button.settings settings
                        ]
                        (Words.edit locale)
                    ]

                 else
                    []
                )
                    ++ [ Button.view
                            [ Button.secondary
                            , Button.id "ledger-export"
                            , Button.icon Icon.download
                            , Button.href (Link.serverFile { url = exportUrl model, fileName = "account-" ++ String.fromInt model.id ++ ".csv" })
                            , Button.settings settings
                            ]
                            (Words.exportCsv locale)
                       ]
            , badges = []
            }
        , viewStats settings model
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ DateRangePicker.view RangeMsg
                [ DateRangePicker.label (Lists.dateFrom locale ++ " - " ++ Lists.dateTo locale)
                , DateRangePicker.settings settings
                ]
                model.range
            , Select.view CustomerMsg
                [ Select.label (Words.counterparty locale)
                , Select.placeholder (Words.counterpartyPlaceholder locale)
                , Select.searchPlaceholder (Words.counterpartyHint locale)
                , Select.remote model.customers
                , Select.clearable
                , Select.settings settings
                ]
                model.customer
            , SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (Words.order locale)
                , SegmentedControl.id "ledger-order"
                , SegmentedControl.options
                    [ SegmentedControl.option "" (Words.orderOldest locale)
                    , SegmentedControl.option "desc" (Words.orderNewest locale)
                    ]
                , SegmentedControl.selected f.dir
                , SegmentedControl.onChange OrderChosen
                ]
            , if f /= noFilters then
                Button.view [ Button.secondary, Button.small, Button.id "ledger-clear", Button.onClick ClearFilters, Button.settings settings ] (Lists.clearFilters locale)

              else
                Html.text ""
            ]
        , if String.isEmpty f.customer then
            Html.text ""

          else
            Html.p [] [ Html.text (Words.runningHidden locale) ]
        , ServerList.viewTable ListMsg
            [ Table.ariaLabel (Words.ledgerLabel locale)
            , Table.settings settings
            , Table.columns (columns settings locale (String.isEmpty f.customer))
            , Table.rowId Ids.int .id
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.emptyState
                [ EmptyState.title (Words.emptyRange locale)
                , EmptyState.description (Words.emptyRangeText locale rangeText)
                ]
            ]
            model.list
        ]


viewStats : Settings -> Model -> Html Msg
viewStats settings model =
    let
        locale =
            Settings.locale settings

        tile id label money =
            Stat.view [ Stat.label label, Stat.money money, Stat.id id, Stat.settings settings ]
    in
    case Remote.toMaybe model.stats of
        Just s ->
            Layout.stack [ Layout.gap 2 ]
                [ Stat.row
                    [ tile "ledger-opening" (Words.opening locale) s.opening
                    , tile "ledger-debit" (Words.debits locale) s.debit
                    , tile "ledger-credit" (Words.credits locale) s.credit
                    , tile "ledger-closing" (Words.closing locale) s.closing
                    ]
                , if String.isEmpty model.filters.customer then
                    Html.text ""

                  else
                    Html.p [] [ Html.text (Words.filteredTotals locale) ]
                ]

        Nothing ->
            Html.text (Copy.loading locale)
