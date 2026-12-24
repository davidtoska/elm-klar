module Page.Invoices exposing (Model, Msg, enter, init, overlays, refresh, update, view)

{-| The invoice list: four tiles from `/api/invoices/summary`, a `ServerList` and five filters, all
kept in the address (`/invoices?status=issued&overdue=true&page=2`), and the bulk action "issue
drafts" over the chosen rows or over every row the list matches.
-}

import Api
import Api.Invoices
import Context exposing (Context)
import Copy
import Copy.Credits as Credits
import Copy.Invoices as T
import Copy.Lists as Lists
import Copy.Reminders as R
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Stat as Stat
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
    , asked : Filters
    , range : DateRangePicker.State
    , summary : Remote Api.Invoices.Summary
    , confirm : ConfirmDialog.State
    , pending : Maybe Pending
    , outcome : Maybe Api.Invoices.BulkSummary
    , keys : Api.Keys
    }


{-| What "issue drafts" acts on: the request body, and how many rows that is when the page knows (the
rows chosen one by one; for "all matching" it does not).
-}
type alias Pending =
    { body : Encode.Value
    , count : Maybe Int
    }


type alias Filters =
    { status : String
    , kind : String
    , customerId : String
    , from : String
    , to : String
    , overdue : Bool
    , dueFrom : String
    , dueTo : String
    }


noFilters : Filters
noFilters =
    { status = "", kind = "", customerId = "", from = "", to = "", overdue = False, dueFrom = "", dueTo = "" }


type Msg
    = ListMsg (ServerList.Msg Api.Invoices.InvoiceRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Api.Invoices.InvoiceRow))
    | StatusChosen String
    | KindChosen String
    | OverdueChosen Bool
    | RangeMsg DateRangePicker.Msg
    | ClearFilters
    | GotSummary (Result Api.Failure Api.Invoices.Summary)
    | ReloadSummary
    | AskBulk
    | Remind
    | ConfirmBulk
    | CancelBulk
    | ConfirmMsg ConfirmDialog.Msg
    | Bulked (Result Api.Failure Api.Invoices.BulkSummary)
    | DismissOutcome


{-| Nothing is asked until `enter`: the page is made before sign-in.
-}
init : Model
init =
    { list = (ServerList.init "invoices" []).state
    , filters = noFilters
    , asked = noFilters
    , range = DateRangePicker.init "invoice-range"
    , summary = Remote.NotAsked |> Remote.refresh
    , confirm = ConfirmDialog.init "invoice-bulk-dialog"
    , pending = Nothing
    , outcome = Nothing
    , keys = Api.initKeys ""
    }


loadSummary : Cmd Msg
loadSummary =
    Ui.get "/api/invoices/summary" Api.Invoices.summaryDecoder GotSummary


{-| The route was entered, or its address changed: put the filters and the list where the
address says. A changed filter asks again even when the list's own query is the same. The tiles
are asked every time.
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
            { model | filters = wanted, range = DateRangePicker.setValue (rangeOf wanted) model.range }

        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, effect ) =
            if List.isEmpty step.requests && wanted /= model.asked then
                follow synced (ServerList.refresh model.list)

            else
                follow synced step
    in
    ( { next | summary = Remote.refresh next.summary }, Cmd.batch [ cmd, loadSummary ], effect )


update : Settings.Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotSummary result ->
            let
                ( summary, effect ) =
                    Ui.settle model.summary result
            in
            ( { model | summary = summary }, Cmd.none, effect )

        ReloadSummary ->
            ( { model | summary = Remote.refresh model.summary }, loadSummary, NoEffect )

        AskBulk ->
            case bulkTarget model of
                Just pending ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open "invoice-bulk-issue" (ConfirmDialog.clearFailure model.confirm)
                    in
                    ( { model | confirm = dialog, pending = Just pending }, Cmd.map ConfirmMsg cmd, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Remind ->
            ( model
            , Cmd.none
            , GoTo
                (Route.href Route.Reminders
                    ++ Url.Builder.toQuery
                        (case ServerList.target Ids.int model.list of
                            Just (ServerList.Picked ids) ->
                                [ Url.Builder.string "ids" (String.join "," (List.map String.fromInt ids)) ]

                            _ ->
                                []
                        )
                )
            )

        CancelBulk ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                closeDialog model

        ConfirmMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )

        ConfirmBulk ->
            case model.pending of
                Just pending ->
                    if ConfirmDialog.isBusy model.confirm then
                        ( model, Cmd.none, NoEffect )

                    else
                        let
                            ( key, keys ) =
                                Api.takeKey model.keys
                        in
                        ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }
                        , Api.requestIn (Settings.locale settings)
                            { method = "POST"
                            , path = "/api/invoices/bulk/issue"
                            , key = key
                            , body = Just pending.body
                            , decoder = Api.Invoices.bulkDecoder
                            , toMsg = Bulked
                            }
                        , NoEffect
                        )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Bulked result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok outcome ->
                    let
                        ( closed, closeCmd, _ ) =
                            closeDialog { model | keys = keys, outcome = Just outcome }

                        cleared =
                            ServerList.mapTable Table.clearSelection closed.list

                        ( refreshed, listCmd, effect ) =
                            follow closed (ServerList.refresh cleared.state)
                    in
                    ( { refreshed | summary = Remote.refresh refreshed.summary }
                    , Cmd.batch [ closeCmd, Cmd.map ListMsg cleared.cmd, listCmd, loadSummary ]
                    , effect
                    )

                Err failure ->
                    ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm, keys = keys }
                    , Cmd.none
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )

        DismissOutcome ->
            ( { model | outcome = Nothing }, Cmd.none, NoEffect )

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


closeDialog : Model -> ( Model, Cmd Msg, Effect )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.confirm
    in
    ( { model | confirm = dialog, pending = Nothing }, Cmd.map ConfirmMsg cmd, NoEffect )


{-| What the bulk action acts on: the rows ticked, or the list's own query (its filters and search,
no page) and the rows taken out again after "Select all N matching".
-}
bulkTarget : Model -> Maybe Pending
bulkTarget model =
    case ServerList.target Ids.int model.list of
        Just (ServerList.Picked ids) ->
            Just { body = Encode.object [ ( "ids", Encode.list Encode.int ids ) ], count = Just (List.length ids) }

        Just (ServerList.Matching { query, except }) ->
            let
                search =
                    if String.isEmpty (String.trim query.search) then
                        []

                    else
                        [ ( "q", String.trim query.search ) ]

                text =
                    (params model.filters ++ search)
                        |> List.map (\( n, v ) -> Url.Builder.string n v)
                        |> Url.Builder.toQuery
                        |> String.dropLeft 1
            in
            Just
                { body = Encode.object [ ( "query", Encode.string text ), ( "except", Encode.list Encode.int except ) ]
                , count = Nothing
                }

        Nothing ->
            Nothing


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
        , ( "dueFrom", f.dueFrom )
        , ( "dueTo", f.dueTo )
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
    { status = known [ "draft", "issued", "paid", "credited", "written_off" ] (get "status")
    , kind = known [ "invoice", "credit_note" ] (get "kind")
    , customerId = get "customerId" |> String.toInt |> Maybe.map String.fromInt |> Maybe.withDefault ""
    , from = day "from"
    , to = day "to"
    , overdue = get "overdue" == "true"
    , dueFrom = day "dueFrom"
    , dueTo = day "dueTo"
    }


{-| Ask again for the rows and the tab counts, keeping what is on screen, an open dialog and the
typing in the search field (S23: the polling of Main).
-}
refresh : Model -> ( Model, Cmd Msg, Effect )
refresh model =
    let
        ( next, cmd, effect ) =
            follow model (ServerList.refresh model.list)
    in
    ( { next | summary = Remote.refresh next.summary }, Cmd.batch [ cmd, loadSummary ], effect )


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

        "written_off" ->
            Theme.Danger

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

        "written_off" ->
            Credits.writtenOff locale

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
        { title = Copy.invoices locale, intro = Lists.invoicesIntro locale, actions = ListKit.newButton context "invoice.draft" Route.InvoiceNew (Copy.newInvoice locale) }
        (Layout.stack [ Layout.gap 3 ]
            [ tiles settings locale model.summary
            , viewOutcome settings locale model.outcome
            , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ Radio.view
                    [ Radio.horizontal
                    , Radio.label (Lists.filterStatus locale)
                    , Radio.id "invoice-status"
                    , Radio.options
                        [ Radio.option "" (Lists.filterAll locale)
                        , Radio.option "draft" (Lists.draft locale)
                        , Radio.option "issued" (Lists.issued locale)
                        , Radio.option "paid" (Lists.paid locale)
                        , Radio.option "credited" (Lists.credited locale)
                        , Radio.option "written_off" (Credits.writtenOff locale)
                        ]
                    , Radio.selected (Just f.status)
                    , Radio.onChange StatusChosen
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
                , Table.selectable
                , Table.bulkActions
                    [ Button.view
                        [ Button.small
                        , Button.icon Icon.send
                        , Button.id "invoice-bulk-issue"
                        , Button.onClick AskBulk
                        , Button.settings settings
                        ]
                        (T.bulkIssue locale)
                    , if Context.can context "reminder.send" then
                        Button.view [ Button.small, Button.icon Icon.clock, Button.id "invoice-bulk-remind", Button.onClick Remind, Button.settings settings ] (R.send locale)

                      else
                        Html.text ""
                    ]
                ]
                model.list
            ]
        )


tiles : Settings.Settings -> Locale -> Remote Api.Invoices.Summary -> Html Msg
tiles settings locale summary =
    let
        tile id label attrs =
            Stat.view ([ Stat.label label, Stat.id id, Stat.onRetry ReloadSummary, Stat.settings settings ] ++ attrs)
    in
    Stat.row
        [ tile "invoice-tile-outstanding"
            (T.tileOutstanding locale)
            [ Stat.remote summary (\s -> [ Stat.money s.outstanding, Stat.caption (T.tileInvoices locale s.outstandingCount) ]) ]
        , tile "invoice-tile-overdue"
            (T.tileOverdue locale)
            [ Stat.remote summary (\s -> [ Stat.money s.overdue, Stat.caption (T.tileInvoices locale s.overdueCount) ]) ]
        , tile "invoice-tile-drafts"
            (T.tileDrafts locale)
            [ Stat.remote summary (\s -> [ Stat.int s.drafts ]) ]
        , tile "invoice-tile-issued"
            (T.tileIssued locale)
            [ Stat.remote summary (\s -> [ Stat.money s.issuedThisMonthAmount, Stat.caption (T.tileInvoices locale s.issuedThisMonth) ]) ]
        ]


{-| What the last bulk issue did, per refused invoice.
-}
viewOutcome : Settings.Settings -> Locale -> Maybe Api.Invoices.BulkSummary -> Html Msg
viewOutcome settings locale outcome =
    case outcome of
        Nothing ->
            Html.text ""

        Just o ->
            Alert.view
                [ Alert.tone
                    (if o.refused == 0 then
                        Theme.Success

                     else
                        Theme.Warning
                    )
                , Alert.title (T.bulkResultTitle locale o.issued o.refused)
                , Alert.id "invoice-bulk-result"
                , Alert.onDismiss DismissOutcome
                , Alert.settings settings
                ]
                (o.results
                    |> List.filter (not << .ok)
                    |> List.take 5
                    |> List.map (\r -> T.bulkRow locale r.id r.message)
                    |> String.join " "
                )


overlays : Settings.Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        ( title, text ) =
            case Maybe.andThen .count model.pending of
                Just n ->
                    ( T.bulkTitle locale n, T.bulkCount locale (Just n) )

                Nothing ->
                    ( T.bulkAll locale, T.bulkCount locale Nothing )
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message text
        , ConfirmDialog.confirmLabel (T.bulkConfirm locale)
        , ConfirmDialog.cancelLabel (Copy.cancel locale)
        , ConfirmDialog.onConfirm ConfirmBulk
        , ConfirmDialog.onCancel CancelBulk
        , ConfirmDialog.settings settings
        ]
        model.confirm
        title
    ]
