module Page.Ledger exposing (Model, Msg, Out, enter, init, update, view)

{-| Screen 12, Stock ledger (H16): every movement, by scrolling (`ServerList.initScrolling` over
`P/movements`, blocks as `offset` and `limit`). The kind of movement and the batch are parameters
of the list; the server's `sum` of the quantities the filter matches is shown above the table
and follows the filter. A warehouse member sees their own warehouses' movements only.
-}

import Api exposing (Failure)
import Api.Stock exposing (Movement)
import Context exposing (Context)
import Copy.Stock as S
import Date.Text
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Stat as Stat
import Klar.Table as Table
import Period
import Route
import Url.Builder


type alias Model =
    { list : ServerList.State Int Movement
    , asked : Bool
    , period : DateRangePicker.State
    , kind : Select.State String
    }


type Msg
    = ListMsg (ServerList.Msg Movement)
    | Answered ServerList.Request (Result Failure ( ServerList.Answer Movement, Dict String String ))
    | KindMsg (Select.Msg String)
    | PeriodMsg DateRangePicker.Msg
    | ClearFilters


kinds : List String
kinds =
    [ "receipt", "shipment", "transfer-in", "transfer-out", "adjustment", "count", "return" ]


init : Model
init =
    { list =
        (ServerList.initScrolling "movements" []).state
            |> ServerList.setParamNames [ "kind", "batch", "product", "warehouse", "from", "to" ]
    , asked = False
    , period = DateRangePicker.init "ledger-period"
    , kind = Select.init "ledger-kind"
    }


type alias Out =
    Result () (Maybe String)


enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
enter scope query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow scope
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh step.state

         else
            step
        )


update : (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update scope msg model =
    case msg of
        ListMsg inner ->
            follow scope model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Err () )

                    else
                        follow scope model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list)

                Ok ( answer, totals ) ->
                    follow scope model (ServerList.update (ServerList.got request (Ok answer)) (ServerList.setTotals request totals model.list))

        KindMsg inner ->
            let
                ( kind, cmd ) =
                    Select.update inner model.kind

                next =
                    { model | kind = kind }
            in
            if Select.value kind == Select.value model.kind then
                ( next, Cmd.map KindMsg cmd, Ok Nothing )

            else
                follow scope next (set [ ( "kind", Maybe.withDefault "" (Select.value kind) ) ] next.list)
                    |> (\( m, c, out ) -> ( m, Cmd.batch [ c, Cmd.map KindMsg cmd ], out ))

        PeriodMsg inner ->
            let
                ( period, cmd ) =
                    DateRangePicker.update inner model.period

                next =
                    { model | period = period }
            in
            case Period.changed model.period period of
                Nothing ->
                    ( next, Cmd.map PeriodMsg cmd, Ok Nothing )

                Just value ->
                    let
                        iso read =
                            value |> Maybe.map (read >> Date.toIso) |> Maybe.withDefault ""
                    in
                    follow scope next (set [ ( "from", iso Tuple.first ), ( "to", iso Tuple.second ) ] next.list)
                        |> (\( m, c, out ) -> ( m, Cmd.batch [ c, Cmd.map PeriodMsg cmd ], out ))

        ClearFilters ->
            follow scope model (ServerList.fromQueryString "" model.list)


{-| Changes these parameters and keeps the others.
-}
set : List ( String, String ) -> ServerList.State Int Movement -> ServerList.Step Int Movement
set values list =
    ServerList.setParams (values ++ List.filter (\( name, _ ) -> not (List.any (\( n, _ ) -> n == name) values)) (ServerList.params list)) list


follow : (String -> String) -> Model -> ServerList.Step Int Movement -> ( Model, Cmd Msg, Out )
follow scope model step =
    let
        param name =
            paramOf name (ServerList.params step.state)

        day name =
            param name |> Date.fromIso
    in
    ( { model
        | list = step.state
        , asked = model.asked || not (List.isEmpty step.requests)
        , period =
            Period.settle (Maybe.map2 Tuple.pair (day "from") (day "to")) model.period
        , kind =
            Select.setValue
                (if param "kind" == "" then
                    Nothing

                 else
                    Just (param "kind")
                )
                model.kind
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map (\request -> Api.get (scope (requestPath request)) answerDecoder (Answered request)) step.requests
        )
    , Ok
        (if List.isEmpty step.requests then
            Nothing

         else
            Just (ServerList.toQueryString step.state)
        )
    )


paramOf : String -> List ( String, String ) -> String
paramOf name params =
    params |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


serverParams : List ( String, String ) -> List Url.Builder.QueryParameter
serverParams params =
    List.filter (\( _, v ) -> v /= "") params |> List.map (\( n, v ) -> Url.Builder.string n v)


requestPath : ServerList.Request -> String
requestPath request =
    Api.scrollUrl "movements" { offset = request.offset, limit = request.limit, search = request.query.search }
        ++ (case serverParams request.params of
                [] ->
                    ""

                own ->
                    "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)
           )


exportPath : Model -> String
exportPath model =
    Url.Builder.relative [ "movements", "export.csv" ] (Url.Builder.string "q" (ServerList.query model.list).search :: serverParams (ServerList.params model.list))


answerDecoder : Decoder ( ServerList.Answer Movement, Dict String String )
answerDecoder =
    D.map3 (\rows total sum -> ( { rows = rows, total = Just total }, Dict.singleton "sum" (String.fromInt sum) ))
        (D.field "items" (D.list Api.Stock.movementDecoder))
        (D.field "total" D.int)
        (D.field "sum" D.int)


view : Context -> { toMsg : Msg -> msg, scope : String -> String } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        exportButton =
            if ctx.can "export.csv" then
                [ Button.view [ Button.secondary, Button.icon Icon.download, Button.id "ledger-export", Button.newTab, Button.href (Link.internal ("/api/v1/" ++ config.scope (exportPath model))), Button.settings settings ] (S.exportCsv locale) ]

            else
                []

        sum =
            ServerList.totals model.list |> Dict.get "sum" |> Maybe.andThen String.toInt
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (S.movementList locale)
            , PageHeader.subtitle (S.ledgerIntro locale)
            , PageHeader.actions exportButton
            ]
        , Layout.grid [ Layout.minColumn 280, Layout.gap 4 ]
            [ Select.view (KindMsg >> config.toMsg)
                [ Select.label (S.kind locale)
                , Select.placeholder (S.allKinds locale)
                , Select.options (List.map (\k -> Select.option k (S.kindLabel locale k)) kinds)
                , Select.clearable
                , Select.settings settings
                ]
                model.kind
            , DateRangePicker.view (PeriodMsg >> config.toMsg) [ DateRangePicker.label (S.period locale), DateRangePicker.settings settings ] model.period
            ]
        , Stat.view
            ([ Stat.id "ledger-sum", Stat.label (S.ledgerSum locale), Stat.settings settings ]
                ++ (case sum of
                        Just n ->
                            [ Stat.int n ]

                        Nothing ->
                            [ Stat.value "-" ]
                   )
            )
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (S.movementList locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "at") (S.date locale) (.at >> Date.Text.moment settings) [ Table.width 150, Table.unsortable ]
                , Table.text (Table.columnId "kind") (S.kind locale) (.kind >> S.kindLabel locale) [ Table.width 130, Table.unsortable ]
                , Table.text (Table.columnId "title") (S.product locale) .title [ Table.minWidth 200, Table.unsortable ]
                , Table.text (Table.columnId "warehouse") (S.warehouse locale) .warehouseTitle [ Table.width 120, Table.unsortable ]
                , Table.text (Table.columnId "quantity") (S.quantity locale) (.quantity >> String.fromInt) [ Table.alignRight, Table.width 90, Table.unsortable ]
                , Table.link (Table.columnId "batch") (S.batch locale) { text = .batchNumber, target = \r -> Link.internal (Route.href (Route.forRecord org "stock" r.batch)) } [ Table.width 130, Table.unsortable ]
                , Table.text (Table.columnId "reason") (S.reason locale) .reason [ Table.minWidth 200, Table.unsortable ]
                , Table.text (Table.columnId "actor") (S.actor locale) .actor [ Table.width 90, Table.unsortable ]
                ]
            , Table.rowId Ids.int .id
            , Table.rowLabel (\r -> r.title ++ " " ++ String.fromInt r.quantity)
            , Table.searchable
            , Table.searchPlaceholder (S.searchMovements locale)
            , Table.maxHeight 640
            , Table.emptyState
                [ EmptyState.title (S.noMovements locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "ledger-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (S.clearFilters locale) ]
                ]
            ]
            model.list
        ]
