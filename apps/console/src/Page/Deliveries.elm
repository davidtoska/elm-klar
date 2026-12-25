module Page.Deliveries exposing (Model, Msg, Scope(..), enter, init, overlays, refresh, update, view, viewTable)

{-| The delivery log (screen 30) and, with a scope, the Deliveries tab of the Endpoint page and the
organisation's own log: a `ServerList` with filters (status, event type, HTTP class, date), an
expanded row that lists the attempts, saved views, a server CSV, and a bulk resend of the rows
picked or of every row the filters match but the unticked ones (at most 1 000; the dialog says how
many). The platform log keeps its query in the address; a scoped list does not.
-}

import Api
import Api.Deliveries as Deliveries exposing (Row)
import Api.Json as Json
import Api.Webhooks as Hooks
import Context exposing (Context, Out(..))
import Copy.Deliveries as Texts
import Html exposing (Html)
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui


type Scope
    = Platform
    | Tenant Int
    | OfEndpoint Int Int


type alias Model =
    { scope : Scope
    , list : ServerList.State Int Row
    , asked : Maybe ServerList.Request
    , types : List String
    , views : Remote ()
    , saves : Int
    , dialog : ConfirmDialog.State
    , target : Maybe Deliveries.Target
    , count : Int
    , busy : Bool
    , keys : Api.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Row))
    | GotTypes (Result Api.Failure (List Hooks.EventType))
    | ViewsLoaded (Result Api.Failure (List SavedViews.SavedView))
    | ViewsSaved (Result Api.Failure (List SavedViews.SavedView))
    | RetryViews
    | Open Row
    | Ask
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | Cancel
    | Done (Result Api.Failure Deliveries.BulkResult)


listId : Scope -> String
listId scope =
    case scope of
        Platform ->
            "deliveries"

        Tenant _ ->
            "tenant-deliveries"

        OfEndpoint _ _ ->
            "endpoint-deliveries"


init : Model
init =
    fresh Platform


fresh : Scope -> Model
fresh scope =
    { scope = scope
    , list = (ServerList.init (listId scope) []).state |> ServerList.setParamNames [ "tenant", "endpoint" ]
    , asked = Nothing
    , types = []
    , views = Remote.NotAsked
    , saves = 0
    , dialog = ConfirmDialog.init (listId scope ++ "-resend")
    , target = Nothing
    , count = 0
    , busy = False
    , keys = Api.initKeys
    }


{-| The route was entered or its address changed. A scope that differs from the last one starts
the list again. A scoped list ignores the address and is read again when its page is opened.
-}
enter : Context -> Scope -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context scope query model =
    if model.scope == scope && scope /= Platform && model.views /= Remote.NotAsked then
        if context.opened then
            refresh context model

        else
            ( model, Cmd.none, [] )

    else
        let
            base =
                if model.scope == scope then
                    model

                else
                    withKeys context scope (fresh scope)

            step =
                case scope of
                    OfEndpoint _ endpoint ->
                        ServerList.setParams [ ( "endpoint", String.fromInt endpoint ) ] base.list

                    _ ->
                        Context.openList context query base.list

            ( listed, cmd, out ) =
                follow context base step
        in
        case listed.views of
            Remote.NotAsked ->
                ( { listed | views = Remote.Loading }, Cmd.batch [ cmd, loadViews context, loadTypes context ], out )

            _ ->
                ( listed, cmd, out )


{-| A delivery was made or sent again: ask for the page on the screen once more.
-}
refresh : Context -> Model -> ( Model, Cmd Msg, List Out )
refresh context model =
    follow context model (ServerList.refresh model.list)


withKeys : Context -> Scope -> Model -> Model
withKeys context scope model =
    { model | keys = Api.initKeys }


loadViews : Context -> Cmd Msg
loadViews context =
    let
        locale =
            Settings.locale context.settings
    in
    Api.request
        { locale = locale
        , method = "GET"
        , path = "/api/saved-views/deliveries"
        , key = ""
        , body = Nothing
        , decoder = Deliveries.savedViewsDecoder (Texts.sharedViewName locale)
        , toMsg = ViewsLoaded
        }


loadTypes : Context -> Cmd Msg
loadTypes context =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/event-types"
        , key = ""
        , body = Nothing
        , decoder = Hooks.eventTypesDecoder
        , toMsg = GotTypes
        }


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        follow context model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                Ok answer ->
                    follow context model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        GotTypes (Ok types) ->
            ( { model | types = List.map .key types }, Cmd.none, [] )

        GotTypes (Err failure) ->
            ( model, Cmd.none, [] )

        ViewsLoaded (Ok views) ->
            follow context { model | views = Remote.Loaded () } (ServerList.setViews views model.list)

        ViewsLoaded (Err failure) ->
            if failure.status == 401 then
                ( { model | views = Remote.NotAsked }, Cmd.none, [ SessionEnded ] )

            else
                ( { model | views = Remote.Failed (Api.toProblem failure) }, Cmd.none, [] )

        RetryViews ->
            ( { model | views = Remote.Loading }, loadViews context, [] )

        ViewsSaved (Ok _) ->
            ( model, Cmd.none, [] )

        ViewsSaved (Err failure) ->
            ( model, Cmd.none, failed failure )

        Open row ->
            ( model
            , Cmd.none
            , [ Go
                    (Route.href
                        (case model.scope of
                            Platform ->
                                Route.Delivery row.id

                            Tenant tenant ->
                                Route.TenantDelivery tenant row.id

                            OfEndpoint tenant _ ->
                                Route.TenantDelivery tenant row.id
                        )
                    )
              ]
            )

        Ask ->
            case ( ServerList.target Ids.int model.list, model.asked ) of
                ( Just (ServerList.Picked ids), _ ) ->
                    openDialog model (Deliveries.Ids ids) (List.length ids)

                ( Just (ServerList.Matching m), Just request ) ->
                    let
                        total =
                            ServerList.total model.list |> Maybe.withDefault 0
                    in
                    openDialog model
                        (Deliveries.Matching (matching locale model.types { request | query = m.query, rule = m.rule }) m.except)
                        (min Deliveries.cap (total - List.length m.except))

                _ ->
                    ( model, Cmd.none, [] )

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        Cancel ->
            ConfirmDialog.close model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog, target = Nothing }, Cmd.map DialogMsg cmd, [] ))

        Confirm ->
            case ( model.target, model.busy ) of
                ( Just target, False ) ->
                    let
                        ( taken, keys ) =
                            Api.takeKey context.keySeed model.keys

                        ( dialog, closeCmd ) =
                            ConfirmDialog.close model.dialog
                    in
                    ( { model | busy = True, keys = keys, dialog = dialog }
                    , Cmd.batch
                        [ Cmd.map DialogMsg closeCmd
                        , Api.request
                            { locale = locale
                            , method = "POST"
                            , path = basePath model.scope ++ "/bulk-resend"
                            , key = taken
                            , body = Just (Deliveries.bulkBody target)
                            , decoder = Deliveries.bulkDecoder
                            , toMsg = Done
                            }
                        ]
                    , []
                    )

                _ ->
                    ( model, Cmd.none, [] )

        Done result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False, target = Nothing }
            in
            case result of
                Err failure ->
                    ( settled, Cmd.none, failed failure )

                Ok counts ->
                    let
                        cleared =
                            (ServerList.mapTable Table.clearSelection settled.list).state

                        ( next, cmd, out ) =
                            follow context settled (ServerList.refresh cleared)
                    in
                    ( next, cmd, Notify Theme.Success (Texts.bulkDone locale counts) :: out )


openDialog : Model -> Deliveries.Target -> Int -> ( Model, Cmd Msg, List Out )
openDialog model target count =
    ConfirmDialog.open "" model.dialog
        |> (\( dialog, cmd ) -> ( { model | dialog = dialog, target = Just target, count = count }, Cmd.map DialogMsg cmd, [] ))


basePath : Scope -> String
basePath scope =
    case scope of
        Platform ->
            "/api/deliveries"

        Tenant tenant ->
            "/api/tenants/" ++ String.fromInt tenant ++ "/deliveries"

        OfEndpoint tenant _ ->
            "/api/tenants/" ++ String.fromInt tenant ++ "/deliveries"


{-| The list's filters, search and own parameters as the server's query, without page and sort.
-}
matching : Locale -> List String -> ServerList.Request -> List ( String, String )
matching locale types request =
    Deliveries.listParams (fields locale types) request
        ++ request.params
        ++ (if String.isEmpty (String.trim request.query.search) then
                []

            else
                [ ( "q", String.trim request.query.search ) ]
           )
        |> List.filter (\( _, value ) -> value /= "")


follow : Context -> Model -> ServerList.Step Int Row -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings

        ( saves, store ) =
            case step.save of
                Just views ->
                    ( model.saves + 1
                    , [ Api.request
                            { locale = locale
                            , method = "PUT"
                            , path = "/api/saved-views/deliveries"
                            , key = "console-" ++ context.keySeed ++ "-delivery-views-" ++ String.fromInt model.saves
                            , body = Just (Deliveries.encodeViews views)
                            , decoder = Deliveries.savedViewsDecoder (Texts.sharedViewName locale)
                            , toMsg = ViewsSaved
                            }
                      ]
                    )

                Nothing ->
                    ( model.saves, [] )
    in
    ( { model
        | list = step.state
        , saves = saves
        , asked = List.head (List.reverse step.requests) |> Maybe.map Just |> Maybe.withDefault model.asked
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: store
            ++ List.map
                (\request ->
                    Api.request
                        { locale = locale
                        , method = "GET"
                        , path = Api.listUrl (String.dropLeft 5 (basePath model.scope)) (Deliveries.listParams (fields locale model.types) request ++ request.params) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Deliveries.rowDecoder
                        , toMsg = Answered request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests || model.scope /= Platform then
        []

      else
        [ Replace (withQuery (ServerList.toQueryString step.state)) ]
    )


withQuery : String -> String
withQuery query =
    if String.isEmpty query then
        Route.href Route.Deliveries

    else
        Route.href Route.Deliveries ++ "?" ++ query


fields : Locale -> List String -> List (Rule.Field Row)
fields locale types =
    let
        pick id label options read =
            Rule.choiceField id label options read |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ pick "status" (Texts.filterStatus locale) (List.map (\s -> { value = s, label = Texts.statusName locale s }) Deliveries.statuses) .status
    , pick "type" (Texts.filterType locale) (List.map (\t -> { value = t, label = t }) types) .eventType
    , pick "code" (Texts.filterCode locale) (List.map (\c -> { value = c, label = Texts.codeClass locale c }) [ "2xx", "4xx", "5xx", "none" ]) codeClassOf
    , Rule.dateField "created" (Texts.filterCreated locale) (\_ -> Nothing)
        |> Rule.withOperators [ Rule.OnOrAfter, Rule.OnOrBefore ]
    ]


codeClassOf : Row -> String
codeClassOf row =
    if row.statusCode == 0 then
        "none"

    else
        String.fromInt (row.statusCode // 100) ++ "xx"


quick : Locale -> List ( String, Rule.Rule )
quick locale =
    [ ( Texts.statusName locale "failed", Rule.allOf [ Rule.is "status" "failed" ] )
    , ( Texts.statusName locale "retrying", Rule.allOf [ Rule.is "status" "retrying" ] )
    ]


tone : String -> Theme.Tone
tone status =
    case status of
        "delivered" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        "retrying" ->
            Theme.Warning

        _ ->
            Theme.Neutral


columns : Context -> Model -> List (Table.Column Row Msg)
columns context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.dateTime (Table.columnId "at") (Texts.colTime locale) .createdAt [ Table.width 170 ]
    , Table.text (Table.columnId "type") (Texts.colType locale) .eventType [ Table.minWidth 190 ]
    ]
        ++ (if model.scope == Platform then
                [ Table.text (Table.columnId "tenant") (Texts.colTenant locale) .tenantName [ Table.unsortable, Table.width 200 ] ]

            else
                []
           )
        ++ (case model.scope of
                OfEndpoint _ _ ->
                    []

                _ ->
                    [ Table.text (Table.columnId "endpoint") (Texts.colEndpoint locale) .endpointHost [ Table.unsortable, Table.width 200 ] ]
           )
        ++ [ Table.badge (Table.columnId "status") (Texts.colStatus locale) (\r -> ( tone r.status, Texts.statusName locale r.status )) [ Table.width 140 ]
           , Table.text (Table.columnId "code")
                (Texts.colCode locale)
                (\r ->
                    if r.statusCode == 0 then
                        "-"

                    else
                        String.fromInt r.statusCode
                )
                [ Table.width 90 ]
           , Table.int (Table.columnId "attempts") (Texts.colAttempts locale) .attempts [ Table.alignRight, Table.width 100 ]
           , Table.int (Table.columnId "duration") (Texts.colDuration locale) .durationMs [ Table.alignRight, Table.width 140 ]
           , Table.text (Table.columnId "next")
                (Texts.colNext locale)
                (\r -> r.nextAttemptAt |> Maybe.map (Settings.dateTime context.settings) |> Maybe.withDefault "")
                [ Table.unsortable, Table.width 170 ]
           ]


expanded : Context -> Model -> Row -> Html Msg
expanded context model row =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 1 ]
        (List.map
            (\a ->
                Text.caption
                    (Settings.dateTime context.settings a.at
                        ++ "  "
                        ++ Texts.attemptLine locale { n = a.n, kind = a.kind, code = a.statusCode, ms = a.durationMs, error = a.error }
                    )
            )
            row.attemptList
            ++ [ Link.view [ Link.settings context.settings ]
                    (Link.internal
                        (Route.href
                            (case model.scope of
                                Platform ->
                                    Route.Delivery row.id

                                Tenant tenant ->
                                    Route.TenantDelivery tenant row.id

                                OfEndpoint tenant _ ->
                                    Route.TenantDelivery tenant row.id
                            )
                        )
                    )
                    (Texts.openDelivery locale)
               ]
        )


mayResend : Context -> Model -> Bool
mayResend context model =
    case model.scope of
        Platform ->
            Context.can context "delivery.resend"

        _ ->
            Context.canInTenant context "webhook.resend"


bulkActions : Context -> Model -> List (Html Msg)
bulkActions context model =
    if mayResend context model then
        [ Button.view
            [ Button.small
            , Button.id "deliveries-resend"
            , Button.icon Icon.send
            , Button.loading model.busy
            , Button.onClick Ask
            , Button.settings context.settings
            ]
            (Texts.resendSelected (Settings.locale context.settings))
        ]

    else
        []


{-| The table and its filter bar, for a page that has a header of its own.
-}
viewTable : Context -> Model -> Html Msg
viewTable context model =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 3 ]
        (scopeNote context model
            ++ [ ServerList.viewFilterBar ListMsg
                    [ FilterBar.fields (fields locale model.types)
                    , FilterBar.quick (quick locale)
                    , FilterBar.ariaLabel (Texts.filterBarLabel locale)
                    , FilterBar.settings context.settings
                    ]
                    model.list
               , ServerList.viewTable ListMsg
                    ([ Table.ariaLabel (Texts.tableLabel locale)
                     , Table.settings context.settings
                     , Table.columns (columns context model)
                     , Table.rowId Ids.int .rowId
                     , Table.searchable
                     , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                     , Table.pageSizes [ 25, 50, 100 ]
                     , Table.expandedRow (expanded context model)
                     , Table.onRowClick Open
                     , Table.emptyState [ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
                     ]
                        ++ Ui.bulkActions (bulkActions context model)
                    )
                    model.list
               ]
        )


{-| What the address narrowed the log to (an organisation, an endpoint), with the way out.
-}
scopeNote : Context -> Model -> List (Html Msg)
scopeNote context model =
    let
        locale =
            Settings.locale context.settings

        parts =
            ServerList.params model.list
                |> List.filterMap
                    (\( name, value ) ->
                        if value == "" then
                            Nothing

                        else
                            Just (name ++ " " ++ value)
                    )
    in
    if model.scope == Platform && not (List.isEmpty parts) then
        [ Layout.row [ Layout.gap 2 ]
            [ Text.caption (Texts.scopeNote locale parts)
            , Button.view
                [ Button.small
                , Button.secondary
                , Button.id "deliveries-show-all"
                , Button.href (Link.internal (Route.href Route.Deliveries))
                , Button.settings context.settings
                ]
                (Texts.showAll locale)
            ]
        ]

    else
        []


exportLink : Context -> Model -> List (Html Msg)
exportLink context model =
    case ( model.scope, model.asked ) of
        ( Platform, Just request ) ->
            let
                locale =
                    Settings.locale context.settings
            in
            [ Button.view
                [ Button.secondary
                , Button.id "deliveries-export"
                , Button.icon Icon.download
                , Button.href
                    (Link.serverFile
                        { url = Api.listUrl "deliveries/export.csv" (Deliveries.listParams (fields locale model.types) request ++ request.params) request
                        , fileName = "deliveries.csv"
                        }
                    )
                , Button.settings context.settings
                ]
                (Texts.exportCsv locale)
            ]

        _ ->
            []


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader
            { title = Texts.logTitle locale
            , subtitle = Texts.logIntro locale
            , actions =
                ServerList.viewSavedViews ListMsg
                    [ SavedViews.remote model.views
                    , SavedViews.onRetry RetryViews
                    , SavedViews.label (Texts.viewsLabel locale)
                    , SavedViews.alignEnd
                    , SavedViews.settings context.settings
                    ]
                    model.list
                    :: exportLink context model
            }
    , body = viewTable context model
    }


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (Texts.resendMessage locale Deliveries.cap)
        , ConfirmDialog.confirmLabel (Texts.resendConfirm locale)
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel Cancel
        , ConfirmDialog.settings context.settings
        ]
        model.dialog
        (Texts.resendTitle locale model.count)
    ]
