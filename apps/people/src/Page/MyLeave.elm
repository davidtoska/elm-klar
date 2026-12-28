module Page.MyLeave exposing (Model, Msg, init, update, view)

{-| My time off (screen 11): one card per leave type from `availableFor`, a year switch
(a later year says "projected"), the ledger of the year as a client table grouped by
type with a sum footer that equals the card, a calendar with my leave and the public
holidays marked, and my requests.
-}

import Api
import Api.Leave as Leave exposing (Card, Holiday, LeaveType, LedgerRow, Request)
import Api.YearEnd as YearEnd
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Icon.Science
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import Ui.Leave
import Ui.YearEnd


type alias Model =
    { types : Remote (List LeaveType)
    , balances : Remote ( Int, List Card )
    , ledger : Remote (List LedgerRow)
    , holidays : Remote (List Holiday)
    , yearEnd : Remote YearEnd.Preview
    , requests : Remote (List Request)
    , calendar : Calendar.State
    , ledgerTable : Table.State Int
    , requestsTable : Table.State Int
    }


type Msg
    = GotTypes (Result Remote.Problem (List LeaveType))
    | GotBalances (Result Remote.Problem ( Int, List Card ))
    | GotLedger (Result Remote.Problem (List LedgerRow))
    | GotHolidays (Result Remote.Problem (List Holiday))
    | GotYearEnd (Result Remote.Problem YearEnd.Preview)
    | GotRequests (Result Remote.Problem (List Request))
    | CalendarMsg Calendar.Msg
    | LedgerTableMsg Table.Msg
    | RequestsTableMsg Table.Msg
    | SetYear Int
    | Reload


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { types = Remote.Loading
      , balances = Remote.Loading
      , ledger = Remote.Loading
      , holidays = Remote.Loading
      , yearEnd = Remote.Loading
      , requests = Remote.Loading
      , calendar = Calendar.init "my-leave-calendar"
      , ledgerTable = Table.init "my-leave-ledger"
      , requestsTable = Table.init "my-leave-requests"
      }
    , loadAll ctx Nothing
    )


loadAll : Context -> Maybe Int -> Cmd Msg
loadAll ctx year =
    Cmd.batch
        [ Api.get (Ui.lang ctx) "/api/leave/types" Leave.typesDecoder GotTypes
        , Api.get (Ui.lang ctx) (Leave.balancesPath Nothing year) Leave.balancesDecoder GotBalances
        , Api.get (Ui.lang ctx) "/api/leave/requests?scope=mine&sort=start&dir=desc&pageSize=100" Leave.requestsDecoder GotRequests
        ]


{-| The ledger and the holidays are asked for the year the balances answered for, so a
default year is the server's own.
-}
loadYear : Context -> Int -> Cmd Msg
loadYear ctx year =
    Cmd.batch
        [ Api.get (Ui.lang ctx) ("/api/leave/ledger?year=" ++ String.fromInt year) Leave.ledgerDecoder GotLedger
        , Api.get (Ui.lang ctx) ("/api/holidays?year=" ++ String.fromInt year) Leave.holidaysDecoder GotHolidays
        , Api.get (Ui.lang ctx) (YearEnd.path (Just year)) YearEnd.decoder GotYearEnd
        ]


{-| The month the calendar opens in: this one, or January of another year.
-}
openingMonth : Context -> Int -> Int
openingMonth ctx year =
    case Settings.today ctx.settings of
        Just today ->
            if Date.year today == year then
                Date.month today

            else
                1

        Nothing ->
            1


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        GotTypes result ->
            ( { model | types = Remote.settle model.types result }, Cmd.none, Ui.expired result )

        GotBalances result ->
            case result of
                Ok ( year, _ ) ->
                    ( { model | balances = Remote.settle model.balances result, calendar = Calendar.showMonth year (openingMonth ctx year) model.calendar }, loadYear ctx year, False )

                Err _ ->
                    ( { model | balances = Remote.settle model.balances result }, Cmd.none, Ui.expired result )

        GotLedger result ->
            ( { model | ledger = Remote.settle model.ledger result }, Cmd.none, Ui.expired result )

        GotHolidays result ->
            ( { model | holidays = Remote.settle model.holidays result }, Cmd.none, Ui.expired result )

        GotYearEnd result ->
            ( { model | yearEnd = Remote.settle model.yearEnd result }, Cmd.none, Ui.expired result )

        GotRequests result ->
            ( { model | requests = Remote.settle model.requests result }, Cmd.none, Ui.expired result )

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar
            in
            ( { model | calendar = calendar }, Cmd.map CalendarMsg cmd, False )

        LedgerTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.ledgerTable
            in
            ( { model | ledgerTable = table }, Cmd.map LedgerTableMsg cmd, False )

        RequestsTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.requestsTable
            in
            ( { model | requestsTable = table }, Cmd.map RequestsTableMsg cmd, False )

        SetYear year ->
            ( { model | balances = Remote.Loading, ledger = Remote.Loading, holidays = Remote.Loading, yearEnd = Remote.Loading }
            , Api.get (Ui.lang ctx) (Leave.balancesPath Nothing (Just year)) Leave.balancesDecoder GotBalances
            , False
            )

        Reload ->
            ( { model | types = Remote.Loading, balances = Remote.Loading, ledger = Remote.Loading, holidays = Remote.Loading, yearEnd = Remote.Loading, requests = Remote.Loading }
            , loadAll ctx (Remote.toMaybe model.balances |> Maybe.map Tuple.first)
            , False
            )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        year =
            Remote.toMaybe model.balances |> Maybe.map Tuple.first

        types =
            Remote.toMaybe model.types |> Maybe.withDefault []
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Mitt fravær" "My time off")
            , PageHeader.subtitle (Ui.pick ctx "Saldo, posteringer og søknader." "Balance, ledger and requests.")
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.id "register-sick", Button.icon Klar.Icon.Science.heartPulse, Button.href (Link.internal (Route.href (Route.AbsenceNew Nothing))), Button.settings ctx.settings ]
                    (Ui.pick ctx "Meld sykdom" "Report sick")
                , Button.view [ Button.primary, Button.id "request-leave", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.LeaveNew)), Button.settings ctx.settings ]
                    (Ui.pick ctx "Søk om fravær" "Request time off")
                ]
            ]
        , yearBar ctx year
        , yearEndLine ctx types model
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "leave-balances", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                (Remote.map2 Tuple.pair model.types model.balances)
                (\( ts, ( _, cards ) ) ->
                    [ Layout.grid [ Layout.minColumn 300, Layout.gap 4 ] (List.map (Ui.Leave.card ctx ts) cards) ]
                )
            )
        , Layout.grid [ Layout.minColumn 420, Layout.gap 6 ]
            [ ledgerCard ctx types model
            , calendarCard ctx model
            ]
        , requestsCard ctx types model
        ]


yearBar : Context -> Maybe Int -> Html Msg
yearBar ctx year =
    case year of
        Nothing ->
            Html.text ""

        Just y ->
            Layout.row [ Layout.gap 3, Layout.alignCenter ]
                [ Button.view [ Button.secondary, Button.small, Button.id "year-previous", Button.icon Icon.chevronLeft, Button.onClick (SetYear (y - 1)), Button.settings ctx.settings ] (String.fromInt (y - 1))
                , Text.strong (Ui.pick ctx "Permisjonsår " "Leave year " ++ String.fromInt y)
                , Button.view [ Button.secondary, Button.small, Button.id "year-next", Button.icon Icon.chevronRight, Button.onClick (SetYear (y + 1)), Button.settings ctx.settings ] (String.fromInt (y + 1))
                ]


{-| From 1 November to 31 December the year-end line: what carries over and what is lost.
A failed or empty preview shows nothing; the balances above carry their own retry.
-}
yearEndLine : Context -> List LeaveType -> Model -> Html Msg
yearEndLine ctx types model =
    case model.yearEnd of
        Remote.Loaded preview ->
            Ui.YearEnd.alert ctx types preview

        _ ->
            Html.text ""


type alias LedgerLine =
    { id : Int, group : String, effective : String, kind : String, days : Float, note : String }


ledgerCard : Context -> List LeaveType -> Model -> Html Msg
ledgerCard ctx types model =
    let
        lang =
            Ui.lang ctx

        line r =
            { id = r.id, group = C.typeLabel lang types r.code, effective = r.effective, kind = C.ledgerKind lang r.kind, days = toFloat r.amountC / 100, note = r.note }

        projected =
            Remote.toMaybe model.balances |> Maybe.map (\( _, cards ) -> List.any .projected cards) |> Maybe.withDefault False
    in
    Card.view [ Card.title (Ui.pick ctx "Posteringer" "Ledger") ]
        [ Layout.stack [ Layout.gap 3 ]
            [ if projected then
                Text.muted (Ui.pick ctx "Anslått år: her står bare det som allerede er ført." "A projected year: the ledger holds only what is already posted.")

              else
                Html.text ""
            , Table.view LedgerTableMsg
                [ Table.rowId Ids.int .id
                , Table.rowLabel .kind
                , Table.remote (Remote.map (List.map line) model.ledger)
                , Table.columns
                    [ Table.text (Table.columnId "group") (Ui.pick ctx "Type" "Type") .group []
                    , Table.text (Table.columnId "effective") (Ui.pick ctx "Dato" "Date") .effective [ Table.cell (\r -> Html.text (Ui.day ctx r.effective)), Table.width 120 ]
                    , Table.text (Table.columnId "kind") (Ui.pick ctx "Postering" "Entry") .kind []
                    , Table.float (Table.columnId "days") (Ui.pick ctx "Dager" "Days") 2 .days [ Table.footerSum, Table.alignRight ]
                    , Table.text (Table.columnId "note") (Ui.pick ctx "Merknad" "Note") .note []
                    ]
                , Table.groupBy (Table.columnId "group")
                , Table.groupSubtotals
                , Table.maxHeight 420
                , Table.settings ctx.settings
                , Table.onRetry Reload
                , Table.ariaLabel (Ui.pick ctx "Posteringer i året" "Ledger of the year")
                , Table.emptyState [ EmptyState.title (Ui.pick ctx "Ingen posteringer dette året" "No entries this year") ]
                ]
                model.ledgerTable
            ]
        ]


calendarCard : Context -> Model -> Html Msg
calendarCard ctx model =
    let
        lang =
            Ui.lang ctx

        types =
            Remote.toMaybe model.types |> Maybe.withDefault []

        leaveMarks =
            Remote.toMaybe model.requests
                |> Maybe.withDefault []
                |> List.filter (\r -> r.status == "approved" || r.status == "pending")
                |> List.concatMap
                    (\r ->
                        List.map
                            (\day ->
                                Calendar.dot day
                                    (if r.status == "approved" then
                                        Theme.Success

                                     else
                                        Theme.Warning
                                    )
                                    (C.typeLabel lang types r.code ++ ", " ++ C.statusLabel lang r.status)
                            )
                            (daysOf r.startDate r.endDate)
                    )

        holidayMarks =
            Remote.toMaybe model.holidays
                |> Maybe.withDefault []
                |> List.filterMap (\h -> Date.fromIso h.day |> Maybe.map (\d -> Calendar.dot d Theme.Info (Ui.pick ctx h.nameNb h.nameEn)))
    in
    Card.view [ Card.title (Ui.pick ctx "Kalender" "Calendar") ]
        [ Calendar.view CalendarMsg
            [ Calendar.markers (leaveMarks ++ holidayMarks)
            , Calendar.ariaLabel (Ui.pick ctx "Mitt fravær og helligdager" "My leave and public holidays")
            , Calendar.settings ctx.settings
            ]
            model.calendar
        ]


{-| The days of a period, at most a year of them.
-}
daysOf : String -> String -> List Date
daysOf from to =
    case ( Date.fromIso from, Date.fromIso to ) of
        ( Just a, Just b ) ->
            List.range 0 (min 366 (Date.diffDays a b))
                |> List.map (\n -> Date.addDays n a)

        _ ->
            []


requestsCard : Context -> List LeaveType -> Model -> Html Msg
requestsCard ctx types model =
    let
        lang =
            Ui.lang ctx
    in
    Card.view [ Card.title (Ui.pick ctx "Mine søknader" "My requests") ]
        [ Table.view RequestsTableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel (C.period lang)
            , Table.remote model.requests
            , Table.columns
                [ Table.link (Table.columnId "dates")
                    (Ui.pick ctx "Periode" "Period")
                    { text = \r -> C.period lang r
                    , target = \r -> Link.internal (Route.href (Route.LeaveRequest r.id))
                    }
                    []
                , Table.text (Table.columnId "type") (Ui.pick ctx "Type" "Type") (\r -> C.typeLabel lang types r.code) []
                , Table.float (Table.columnId "days") (Ui.pick ctx "Dager" "Days") 2 (\r -> toFloat r.amountC / 100) [ Table.alignRight ]
                , Table.text (Table.columnId "status") (Ui.pick ctx "Status" "Status") (\r -> C.statusLabel lang r.status) []
                ]
            , Table.settings ctx.settings
            , Table.onRetry Reload
            , Table.ariaLabel (Ui.pick ctx "Mine fraværssøknader" "My leave requests")
            , Table.emptyState [ EmptyState.title (Ui.pick ctx "Ingen søknader ennå" "No requests yet") ]
            ]
            model.requestsTable
        ]
