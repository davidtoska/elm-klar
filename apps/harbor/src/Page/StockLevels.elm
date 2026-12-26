module Page.StockLevels exposing (Model, Msg, Out, enter, init, isDirty, leave, overlays, update, view)

{-| Screen 10, Stock levels (H16): a `ServerList` over `P/stock-levels` (on hand, held, reserved,
available, incoming per product and warehouse) with search, sort, pages, the "below reorder
point" switch as a parameter of the list, the whole query in the address and the CSV link with
the same filter. A warehouse member sees the rows of their own warehouses only (the server), and
may send free goods from there to another one (H39).
-}

import Api exposing (Failure)
import Api.Stock exposing (Level)
import Context exposing (Context)
import Copy.Allocation as A
import Copy.Sales as T
import Copy.Stock as S
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Tooltip as Tooltip
import Narrowed
import Page.TransferForm as TransferForm
import Route
import Url.Builder
import Views


type alias Model =
    { list : ServerList.State String Level
    , views : Views.Model
    , asked : Bool
    , transfer : TransferForm.Model
    }


type Msg
    = ViewsMsg Views.Msg
    | ListMsg (ServerList.Msg Level)
    | Answered ServerList.Request (Result Failure (ServerList.Answer Level))
    | SetBelow String
    | ClearFilters
    | OpenTransfer String Level
    | TransferMsg TransferForm.Msg


init : Model
init =
    { list =
        (ServerList.init "stock-levels" []).state
            |> ServerList.setParamNames (Narrowed.names "stock")
            |> ServerList.setViewParamNames (Narrowed.names "stock")
            |> ServerList.setDefaultSort [ ( Table.columnId "title", Table.Ascending ) ]
            |> .state
    , views = Views.init
    , asked = False
    , transfer = TransferForm.init "levels-transfer"
    }


leave : Model -> Model
leave model =
    { model | transfer = TransferForm.reset model.transfer }


isDirty : Model -> Bool
isDirty model =
    TransferForm.isDirty model.transfer


overlays : Context -> (Msg -> msg) -> Model -> List (Overlay.Overlay msg)
overlays ctx toMsg model =
    [ TransferForm.overlay ctx model.transfer |> Overlay.map (TransferMsg >> toMsg) ]


type alias Out =
    Result () (Maybe String)


enter : Views.Env -> String -> Model -> ( Model, Cmd Msg, Out )
enter env query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow env
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh step.state

         else
            step
        )


update : Views.Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        ViewsMsg inner ->
            case Views.received inner model.views of
                ( views, Views.Show all ) ->
                    follow env { model | views = views } (ServerList.setViews all model.list)

                ( views, Views.Again ) ->
                    follow env { model | views = views } (ServerList.setViews (ServerList.savedViews model.list) model.list)

                ( views, Views.Stay ) ->
                    ( { model | views = views }, Cmd.none, Ok Nothing )

                ( _, Views.SignedOut ) ->
                    ( model, Cmd.none, Err () )

        ListMsg inner ->
            follow env model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Err () )

                    else
                        follow env model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list)

                Ok answer ->
                    follow env model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetBelow value ->
            follow env model (ServerList.setParams [ ( "below", value ) ] model.list)

        ClearFilters ->
            follow env model (ServerList.fromQueryString "" model.list)

        OpenTransfer opener level ->
            TransferForm.open env opener { product = level.product, title = level.title, from = Just level.warehouse } model.transfer
                |> (\( transfer, cmd ) -> ( { model | transfer = transfer }, Cmd.map TransferMsg cmd, Ok Nothing ))

        TransferMsg inner ->
            let
                ( transfer, cmd, out ) =
                    TransferForm.update env inner model.transfer

                next =
                    { model | transfer = transfer }
            in
            case out of
                TransferForm.Stay ->
                    ( next, Cmd.map TransferMsg cmd, Ok Nothing )

                TransferForm.Sent ->
                    follow env next (ServerList.refresh next.list) |> (\( m, more, o ) -> ( m, Cmd.batch [ Cmd.map TransferMsg cmd, more ], o ))

                TransferForm.SignedOut _ ->
                    ( next, Cmd.map TransferMsg cmd, Err () )


follow : Views.Env -> Model -> ServerList.Step String Level -> ( Model, Cmd Msg, Out )
follow env model step =
    let
        ( views, viewsCmd ) =
            Views.sync env "stock-levels" step.save (ServerList.savedViews step.state) model.views
    in
    ( { model | list = step.state, asked = model.asked || not (List.isEmpty step.requests), views = views }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: Cmd.map ViewsMsg viewsCmd
            :: List.map (\request -> Api.get (env.scope (requestPath request)) answerDecoder (Answered request)) step.requests
        )
    , Ok
        (if List.isEmpty step.requests then
            Nothing

         else
            Just (ServerList.toQueryString step.state)
        )
    )


belowOf : List ( String, String ) -> String
belowOf params =
    params |> List.filter (\( n, _ ) -> n == "below") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


serverParams : List ( String, String ) -> List Url.Builder.QueryParameter
serverParams =
    Narrowed.parameters


requestPath : ServerList.Request -> String
requestPath request =
    case Narrowed.parameters request.params of
        [] ->
            Api.listUrl "stock-levels" request.query

        own ->
            Api.listUrl "stock-levels" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


exportPath : Model -> String
exportPath model =
    Url.Builder.relative [ "stock-levels", "export.csv" ] (Url.Builder.string "q" (ServerList.query model.list).search :: serverParams (ServerList.params model.list))


answerDecoder : Decoder (ServerList.Answer Level)
answerDecoder =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "items" (D.list Api.Stock.levelDecoder))
        (D.field "total" D.int)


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
                [ Button.view [ Button.secondary, Button.icon Icon.download, Button.id "levels-export", Button.newTab, Button.href (Link.internal ("/api/v1/" ++ config.scope (exportPath model))), Button.settings settings ] (S.exportCsv locale) ]

            else
                []

        count key label read =
            Table.text (Table.columnId key) label (read >> String.fromInt) [ Table.alignRight, Table.width 100 ]

        availableCell level =
            Layout.stack [ Layout.gap 1 ]
                [ Html.text (String.fromInt level.available)
                , Progress.view [ Progress.outOf (max 0 level.available) (max 1 level.onHand), Progress.ariaLabel (S.available locale), Progress.tone (progressTone level), Progress.settings settings ]
                ]

        transfer level =
            let
                opener =
                    "transfer-" ++ level.product ++ "-" ++ level.warehouse
            in
            if level.available > 0 then
                [ Button.view
                    [ Button.secondary
                    , Button.size Theme.Small
                    , Button.id opener
                    , Button.ariaLabel (A.transferOf locale level.title level.warehouseTitle)
                    , Button.onClick (config.toMsg (OpenTransfer opener level))
                    , Button.settings settings
                    ]
                    (A.transfer locale)
                ]

            else
                []

        reorderNote level =
            if level.below then
                Tooltip.wrap [ Tooltip.id ("reorder-point-" ++ level.product ++ "-" ++ level.warehouse), Tooltip.settings settings ] (S.belowReorder locale ++ ": " ++ String.fromInt level.point) (\attrs -> Html.span attrs [ Badge.status Theme.Warning (S.belowReorder locale) ])

            else
                Html.text ""
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (S.stockLevels locale)
            , PageHeader.subtitle (S.levelsIntro locale)
            , PageHeader.actions
                (Button.view [ Button.secondary, Button.id "levels-ledger", Button.href (Link.internal (Route.href (Route.forKind org "movements"))), Button.settings settings ] (S.ledgerLink locale)
                    :: exportButton
                )
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ ServerList.viewSavedViews (ListMsg >> config.toMsg) (Views.attributes settings (ViewsMsg >> config.toMsg) model.views) model.list
            , SegmentedControl.view
                [ SegmentedControl.id "levels-below"
                , SegmentedControl.label (S.quickFilter locale)
                , SegmentedControl.options [ SegmentedControl.option "" (S.allLevels locale), SegmentedControl.option "true" (S.belowReorder locale) ]
                , SegmentedControl.selected (belowOf (ServerList.params model.list))
                , SegmentedControl.onChange (SetBelow >> config.toMsg)
                , SegmentedControl.settings settings
                ]
            ]
        , TransferForm.notice ctx model.transfer |> Html.map (TransferMsg >> config.toMsg)
        , Narrowed.note ctx "stock" (Route.listHref org "stock-levels" "") (List.filter (\( name, _ ) -> name /= "below") (ServerList.params model.list))
        , ServerList.viewTable (ListMsg >> config.toMsg)
            [ Table.ariaLabel (S.levelsList locale)
            , Table.settings settings
            , Table.columns
                ([ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 110 ]
                 , Table.link (Table.columnId "title") (S.product locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "products" r.product)) } [ Table.minWidth 220 ]
                 , Table.text (Table.columnId "warehouse") (S.warehouse locale) .warehouseTitle [ Table.width 130 ]
                 , Table.custom (Table.columnId "available") (S.available locale) availableCell [ Table.alignRight, Table.width 150 ]
                 , count "onHand" (S.onHand locale) .onHand
                 , count "held" (S.held locale) .held
                 , count "reserved" (S.reserved locale) .reserved
                 , count "incoming" (S.incoming locale) .incoming
                 ]
                    ++ (if ctx.can "margin.read" then
                            [ Table.money (Table.columnId "value") (S.value locale) .value [ Table.width 130 ] ]

                        else
                            []
                       )
                    ++ [ Table.custom (Table.columnId "below") "" reorderNote [ Table.unsortable, Table.width 170 ] ]
                    ++ (if ctx.can "products.transfer" then
                            [ Table.actions (Table.columnId "transfer") (A.transfer locale) transfer [ Table.width 120, Table.pinnedEnd ] ]

                        else
                            []
                       )
                )
            , Table.rowId Ids.string (\r -> r.product ++ "/" ++ r.warehouse)
            , Table.rowLabel (\r -> r.title ++ ", " ++ r.warehouseTitle)
            , Table.searchable
            , Table.searchPlaceholder (S.searchLevels locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "warehouse", "onHand", "available", "incoming", "value" ])
            , Table.emptyState
                [ EmptyState.title (S.noLevels locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "levels-clear", Button.onClick (config.toMsg ClearFilters), Button.settings settings ] (S.clearFilters locale) ]
                ]
            ]
            model.list
        ]


progressTone : Level -> Theme.Tone
progressTone level =
    if level.below || level.available <= 0 then
        Theme.Warning

    else
        Theme.Success
