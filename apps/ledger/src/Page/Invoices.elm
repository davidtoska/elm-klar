module Page.Invoices exposing (Model, Msg, enter, init, update, view)

{-| The invoice list: a `ServerList` and five filters, all kept in the address
(`/invoices?status=issued&overdue=true&page=2`). `S12` replaces this page; until then it keeps
the filters of run B4.
-}

import Api
import Api.Invoices
import Context exposing (Context)
import Copy
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Model =
    { list : ServerList.State Int Api.Invoices.InvoiceRow
    , filters : Filters
    , range : DateRangePicker.State
    }


type alias Filters =
    { status : String
    , kind : String
    , customerId : String
    , from : String
    , to : String
    , overdue : Bool
    }


noFilters : Filters
noFilters =
    { status = "", kind = "", customerId = "", from = "", to = "", overdue = False }


type Msg
    = ListMsg (ServerList.Msg Api.Invoices.InvoiceRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Invoices.InvoiceRow))
    | StatusChosen String
    | KindChosen String
    | OverdueChosen Bool
    | RangeMsg DateRangePicker.Msg
    | ClearFilters


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "invoices" []).state
    , filters = noFilters
    , range = DateRangePicker.init "invoice-range"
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
            { model | filters = wanted, range = DateRangePicker.setValue (rangeOf wanted) model.range }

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

        StatusChosen status ->
            toAddress { model | filters = setStatus status model.filters }

        KindChosen kind ->
            toAddress { model | filters = setKind kind model.filters }

        OverdueChosen overdue ->
            toAddress { model | filters = setOverdue overdue model.filters }

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range

                moved =
                    setRange (DateRangePicker.from range |> Maybe.map Date.toIso |> Maybe.withDefault "") (DateRangePicker.to range |> Maybe.map Date.toIso |> Maybe.withDefault "") model.filters
            in
            if moved /= model.filters then
                let
                    ( next, _, effect ) =
                        toAddress { model | range = range, filters = moved }
                in
                ( next, Cmd.map RangeMsg cmd, effect )

            else
                ( { model | range = range }, Cmd.map RangeMsg cmd, NoEffect )

        ClearFilters ->
            toAddress { model | filters = noFilters }


setStatus : String -> Filters -> Filters
setStatus status filters =
    { filters | status = status }


setKind : String -> Filters -> Filters
setKind kind filters =
    { filters | kind = kind }


setOverdue : Bool -> Filters -> Filters
setOverdue overdue filters =
    { filters | overdue = overdue }


setRange : String -> String -> Filters -> Filters
setRange from to filters =
    { filters | from = from, to = to }


{-| A changed filter goes to the address; `enter` then asks the server (page 1) when the address
differs from what the list was asked with, so the address and the list cannot drift.
-}
toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( wanted, Cmd.none, GoTo (Route.href Route.Invoices ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (params wanted.filters))) )


rangeOf : Filters -> Maybe ( Date.Date, Date.Date )
rangeOf filters =
    Maybe.map2 Tuple.pair (Date.fromIso filters.from) (Date.fromIso filters.to)


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "")
        [ ( "status", f.status )
        , ( "kind", f.kind )
        , ( "customerId", f.customerId )
        , ( "from", f.from )
        , ( "to", f.to )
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

        known allowed value =
            if List.member value allowed then
                value

            else
                ""

        day name =
            if Date.fromIso (get name) == Nothing then
                ""

            else
                get name
    in
    { status = known [ "draft", "issued", "paid", "credited" ] (get "status")
    , kind = known [ "invoice", "credit_note" ] (get "kind")
    , customerId = get "customerId" |> String.toInt |> Maybe.map String.fromInt |> Maybe.withDefault ""
    , from = day "from"
    , to = day "to"
    , overdue = get "overdue" == "true"
    }


follow : Model -> ServerList.Step Int Api.Invoices.InvoiceRow -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { path = "invoices"
                , route = Route.Invoices
                , params = params model.filters
                , decoder = Api.Invoices.invoiceRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


columns : Settings.Settings -> Locale -> List (Table.Column Api.Invoices.InvoiceRow Msg)
columns settings locale =
    let
        numberOf i =
            if String.isEmpty i.number then
                Lists.draft locale

            else
                i.number
    in
    [ Table.text (Table.columnId "number")
        (Lists.number locale)
        numberOf
        [ Table.width 130, Table.cell (\i -> ListKit.link settings (Route.InvoiceDetail i.id) (numberOf i)) ]
    , Table.text (Table.columnId "customer") (Lists.customer locale) .customerName [ Table.minWidth 220 ]
    , Table.text (Table.columnId "issueDate") (Lists.issueDate locale) (\i -> Ui.date settings i.issueDate) [ Table.width 130 ]
    , Table.text (Table.columnId "dueDate") (Lists.due locale) (\i -> Ui.date settings i.dueDate) [ Table.width 130 ]
    , Table.money (Table.columnId "gross") (Lists.gross locale) .gross []
    , Table.badge (Table.columnId "status")
        (Lists.status locale)
        (\i ->
            if i.overdue then
                ( Theme.Danger, Lists.overdue locale )

            else
                ( statusTone i.status, statusName locale i.status )
        )
        []
    ]


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "paid" ->
            Theme.Success

        "issued" ->
            Theme.Info

        "credited" ->
            Theme.Warning

        _ ->
            Theme.Neutral


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "paid" ->
            Lists.paid locale

        "issued" ->
            Lists.issued locale

        "credited" ->
            Lists.credited locale

        _ ->
            Lists.draft locale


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
        { title = Copy.invoices locale, intro = Lists.invoicesIntro locale, actions = [] }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (Lists.filterStatus locale)
                    , SegmentedControl.id "invoice-status"
                    , SegmentedControl.options
                        [ SegmentedControl.option "" (Lists.filterAll locale)
                        , SegmentedControl.option "draft" (Lists.draft locale)
                        , SegmentedControl.option "issued" (Lists.issued locale)
                        , SegmentedControl.option "paid" (Lists.paid locale)
                        , SegmentedControl.option "credited" (Lists.credited locale)
                        ]
                    , SegmentedControl.selected f.status
                    , SegmentedControl.onChange StatusChosen
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (Lists.filterKind locale)
                    , SegmentedControl.id "invoice-kind"
                    , SegmentedControl.options
                        [ SegmentedControl.option "" (Lists.filterAll locale)
                        , SegmentedControl.option "invoice" (Lists.invoiceKind locale)
                        , SegmentedControl.option "credit_note" (Lists.creditNote locale)
                        ]
                    , SegmentedControl.selected f.kind
                    , SegmentedControl.onChange KindChosen
                    ]
                , DateRangePicker.view RangeMsg
                    [ DateRangePicker.label (Lists.dateFrom locale ++ " - " ++ Lists.dateTo locale)
                    , DateRangePicker.settings settings
                    ]
                    model.range
                , Switch.view
                    [ Switch.label (Lists.overdueOnly locale)
                    , Switch.id "invoice-overdue"
                    , Switch.checked f.overdue
                    , Switch.onCheck OverdueChosen
                    , Switch.settings settings
                    ]
                , if f /= noFilters then
                    Button.view [ Button.secondary, Button.small, Button.id "invoice-clear", Button.onClick ClearFilters, Button.settings settings ] (Lists.clearFilters locale)

                  else
                    Html.text ""
                ]
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Lists.invoicesLabel locale)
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
