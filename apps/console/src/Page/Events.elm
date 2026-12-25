module Page.Events exposing (Model, Msg, enter, init, overlays, update, view)

{-| The event log (screen 46): every event the platform emitted, as a `ServerList` with filters
(event type, date of creation; an organisation through `?tenant=`). A row opens a `Drawer` with
the payload in a `JsonViewer` and the deliveries as a small `Table`, each a link to the delivery
inspector. `?event=evt_...` opens the drawer on that event (the inspector's "Event" link).
-}

import Api
import Api.Events as Events exposing (Row)
import Api.Json as Json
import Api.Webhooks as Hooks
import Context exposing (Context, Out(..))
import Copy.Deliveries as DeliveryTexts
import Copy.Events as Texts
import Html exposing (Html)
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Route
import Ui


type alias Model =
    { list : ServerList.State Int Row
    , types : List String
    , drawer : Drawer.State
    , openId : Maybe String
    , detail : Remote Events.Detail
    , viewer : JsonViewer.State
    , deliveries : Table.State String
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Row))
    | GotTypes (Result Api.Failure (List Hooks.EventType))
    | Open String
    | GotDetail String (Result Api.Failure Events.Detail)
    | RetryDetail
    | DrawerMsg Drawer.Msg
    | CloseDrawer
    | ViewerMsg JsonViewer.Msg
    | TableMsg Table.Msg


init : Model
init =
    { list = (ServerList.init "events" []).state |> ServerList.setParamNames [ "tenant" ]
    , types = []
    , drawer = Drawer.init "event-drawer"
    , openId = Nothing
    , detail = Remote.NotAsked
    , viewer = JsonViewer.expandAll (JsonViewer.init "event-payload")
    , deliveries = Table.init "event-deliveries"
    }


{-| The route was entered or its address changed.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        ( listed, cmd, out ) =
            follow context model (ServerList.fromQueryString query model.list)

        load =
            if List.isEmpty model.types then
                [ loadTypes context ]

            else
                []

        wanted =
            eventParam query
    in
    case wanted of
        Just id ->
            if Just id == model.openId then
                ( listed, Cmd.batch (cmd :: load), out )

            else
                let
                    ( opened, openCmd, _ ) =
                        open context id listed
                in
                ( opened, Cmd.batch (cmd :: openCmd :: load), out )

        Nothing ->
            ( listed, Cmd.batch (cmd :: load), out )


eventParam : String -> Maybe String
eventParam query =
    String.split "&" (String.dropLeft (ifLeading "?" query) query)
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ "event", value ] ->
                        if String.isEmpty value then
                            Nothing

                        else
                            Just value

                    _ ->
                        Nothing
            )
        |> List.head


ifLeading : String -> String -> Int
ifLeading prefix text =
    if String.startsWith prefix text then
        String.length prefix

    else
        0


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


open : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
open context id model =
    let
        ( drawer, cmd ) =
            Drawer.open "" model.drawer
    in
    ( { model
        | drawer = drawer
        , openId = Just id
        , detail = Remote.Loading
        , viewer = JsonViewer.expandAll (JsonViewer.init "event-payload")
      }
    , Cmd.batch [ Cmd.map DrawerMsg cmd, loadDetail context id ]
    , []
    )


loadDetail : Context -> String -> Cmd Msg
loadDetail context id =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/events/" ++ id
        , key = ""
        , body = Nothing
        , decoder = Events.detailDecoder
        , toMsg = GotDetail id
        }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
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

        GotTypes (Err _) ->
            ( model, Cmd.none, [] )

        Open id ->
            open context id model

        GotDetail id result ->
            if Just id /= model.openId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model | detail = Remote.Loaded detail }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, [] )

        RetryDetail ->
            case model.openId of
                Just id ->
                    ( { model | detail = Remote.Loading }, loadDetail context id, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        CloseDrawer ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer, openId = Nothing, detail = Remote.NotAsked }, Cmd.map DrawerMsg cmd, [] )

        ViewerMsg inner ->
            let
                ( viewer, cmd ) =
                    JsonViewer.update inner model.viewer
            in
            ( { model | viewer = viewer }, Cmd.map ViewerMsg cmd, [] )

        TableMsg inner ->
            let
                ( next, cmd ) =
                    Table.update inner model.deliveries
            in
            ( { model | deliveries = next }, Cmd.map TableMsg cmd, [] )


follow : Context -> Model -> ServerList.Step Int Row -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings
    in
    ( { model | list = step.state }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { locale = locale
                        , method = "GET"
                        , path = Api.listUrl "events" (Events.listParams (fields locale model.types) request ++ request.params) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Events.rowDecoder
                        , toMsg = Answered request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery (ServerList.toQueryString step.state)) ]
    )


withQuery : String -> String
withQuery query =
    if String.isEmpty query then
        Route.href Route.Events

    else
        Route.href Route.Events ++ "?" ++ query


fields : Locale -> List String -> List (Rule.Field Row)
fields locale types =
    [ Rule.choiceField "type" (DeliveryTexts.filterType locale) (List.map (\t -> { value = t, label = t }) types) .eventType
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.dateField "created" (DeliveryTexts.filterCreated locale) (\_ -> Nothing)
        |> Rule.withOperators [ Rule.OnOrAfter, Rule.OnOrBefore ]
    ]


columns : Context -> List (Table.Column Row Msg)
columns context =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.dateTime (Table.columnId "at") (DeliveryTexts.colTime locale) .createdAt [ Table.width 170 ]
    , Table.text (Table.columnId "type") (DeliveryTexts.colType locale) .eventType [ Table.minWidth 200 ]
    , Table.text (Table.columnId "id") "ID" .id [ Table.unsortable, Table.width 190 ]
    , Table.text (Table.columnId "tenant") (DeliveryTexts.colTenant locale) .tenantName [ Table.unsortable, Table.width 220 ]
    , Table.int (Table.columnId "deliveries") (Texts.colDeliveries locale) .deliveries [ Table.unsortable, Table.alignRight, Table.width 120 ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Texts.title locale, subtitle = Texts.intro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 3 ]
            (scopeNote context model
                ++ [ ServerList.viewFilterBar ListMsg
                        [ FilterBar.fields (fields locale model.types)
                        , FilterBar.ariaLabel (Texts.filterBarLabel locale)
                        , FilterBar.settings context.settings
                        ]
                        model.list
                   , ServerList.viewTable ListMsg
                        [ Table.ariaLabel (Texts.tableLabel locale)
                        , Table.settings context.settings
                        , Table.columns (columns context)
                        , Table.rowId Ids.int .rowId
                        , Table.searchable
                        , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                        , Table.pageSizes [ 25, 50, 100 ]
                        , Table.onRowClick (\row -> Open row.id)
                        , Table.currentRow (\row -> Just row.id == model.openId)
                        , Table.emptyState [ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
                        ]
                        model.list
                   ]
            )
    }


{-| What the address narrowed the log to (an organisation), with the way out.
-}
scopeNote : Context -> Model -> List (Html Msg)
scopeNote context model =
    let
        locale =
            Settings.locale context.settings
    in
    case List.filter (\( name, value ) -> name == "tenant" && value /= "") (ServerList.params model.list) of
        ( _, tenant ) :: _ ->
            [ Layout.row [ Layout.gap 2 ]
                [ Text.caption (Texts.scopeNote locale tenant)
                , Button.view
                    [ Button.small
                    , Button.secondary
                    , Button.id "events-show-all"
                    , Button.href (Link.internal (Route.href Route.Events))
                    , Button.settings context.settings
                    ]
                    (Texts.showAll locale)
                ]
            ]

        [] ->
            []


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer
        , Drawer.footer [ Button.view [ Button.secondary, Button.id "event-drawer-close", Button.onClick CloseDrawer, Button.settings context.settings ] (Texts.close locale) ]
        , Drawer.settings context.settings
        ]
        model.drawer
        (Texts.drawerTitle locale)
        [ Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry RetryDetail, RemoteView.settings context.settings ] model.detail (detailBody context model))
        ]
    ]


detailBody : Context -> Model -> Events.Detail -> List (Html Msg)
detailBody context model detail =
    let
        locale =
            Settings.locale context.settings

        event =
            detail.event
    in
    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
        [ DescriptionList.text "ID" event.id
        , DescriptionList.text (DeliveryTexts.colType locale) event.eventType
        , DescriptionList.text (DeliveryTexts.colTenant locale) event.tenantName
        , DescriptionList.text (DeliveryTexts.colTime locale) (Settings.dateTime context.settings event.createdAt)
        ]
    , Text.strong (Texts.payloadLabel locale)
    , JsonViewer.view ViewerMsg [ JsonViewer.findBox, JsonViewer.ariaLabel (Texts.payloadLabel locale), JsonViewer.settings context.settings ] model.viewer detail.payload
    , Text.strong (Texts.deliveriesLabel locale)
    , Table.view TableMsg
        [ Table.ariaLabel (Texts.deliveriesLabel locale)
        , Table.settings context.settings
        , Table.columns (deliveryColumns context)
        , Table.remote (Remote.Loaded detail.deliveries)
        , Table.rowId Ids.string .id
        , Table.emptyState [ EmptyState.title (Texts.noDeliveries locale) ]
        ]
        model.deliveries
    ]


deliveryColumns : Context -> List (Table.Column Events.Link Msg)
deliveryColumns context =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.custom (Table.columnId "id")
        (Texts.colDeliveries locale)
        (\d ->
            Link.view [ Link.id ("event-delivery-" ++ d.id), Link.settings context.settings ] (Link.internal (Route.href (Route.Delivery d.id))) d.id
        )
        [ Table.minWidth 190 ]
    , Table.text (Table.columnId "endpoint") (DeliveryTexts.colEndpoint locale) .endpointHost [ Table.width 180 ]
    , Table.text (Table.columnId "status") (DeliveryTexts.colStatus locale) (\d -> DeliveryTexts.statusName locale d.status) [ Table.width 120 ]
    , Table.int (Table.columnId "attempts") (DeliveryTexts.colAttempts locale) .attempts [ Table.alignRight, Table.width 90 ]
    ]
