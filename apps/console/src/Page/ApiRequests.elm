module Page.ApiRequests exposing (Model, Msg, enter, init, overlays, update, view)

{-| What the keys of one organisation did in the last seven days (screen 24): a `ServerList` whose
query lives in the address, a filter on the class of the answer, and a `Drawer` with the call as a
`JsonViewer` and, for a refusal, what it means and what to do.
-}

import Api
import Api.Json as Json
import Api.Requests as Requests exposing (Row)
import Context exposing (Context, Out(..))
import Copy.Requests as Texts
import Html exposing (Html)
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import Url.Builder


type alias Model =
    { tenantId : Int
    , list : ServerList.State String Row
    , shown : Maybe String
    , drawer : Drawer.State
    , openId : Maybe String
    , detail : Remote Requests.Detail
    , viewer : JsonViewer.State
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered Int ServerList.Request (Result Api.Failure (ServerList.Answer Row))
    | Open Row
    | DrawerMsg Drawer.Msg
    | ViewerMsg JsonViewer.Msg
    | CloseDrawer
    | GotDetail String (Result Api.Failure Requests.Detail)


init : Model
init =
    { tenantId = 0
    , list = (ServerList.init "api-requests" []).state
    , shown = Nothing
    , drawer = Drawer.init "api-request-drawer"
    , openId = Nothing
    , detail = Remote.NotAsked
    , viewer = JsonViewer.init "api-request-json"
    }


enter : Context -> Int -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId query model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId }

        step =
            Context.openList context query base.list
    in
    if not context.opened && base.tenantId == model.tenantId && model.shown == Just (ServerList.toQueryString step.state) then
        ( model, Cmd.none, [] )

    else
        follow context base step


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered id request result ->
            if id /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            follow context model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                    Ok answer ->
                        follow context model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        Open row ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, openId = Just row.id, detail = Remote.Loading, viewer = JsonViewer.expandAll model.viewer }
            , Cmd.batch
                [ Cmd.map DrawerMsg cmd
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "GET"
                    , path = Url.Builder.absolute [ "api", "tenants", String.fromInt model.tenantId, "api-requests", row.id ] []
                    , key = ""
                    , body = Nothing
                    , decoder = Requests.detailDecoder
                    , toMsg = GotDetail row.id
                    }
                ]
            , []
            )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        ViewerMsg inner ->
            let
                ( viewer, cmd ) =
                    JsonViewer.update inner model.viewer
            in
            ( { model | viewer = viewer }, Cmd.map ViewerMsg cmd, [] )

        CloseDrawer ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer, openId = Nothing }, Cmd.map DrawerMsg cmd, [] )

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


follow : Context -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings

        path =
            "tenants/" ++ String.fromInt model.tenantId ++ "/api-requests"
    in
    ( { model
        | list = step.state
        , shown =
            if List.isEmpty step.requests then
                model.shown

            else
                Just (ServerList.toQueryString step.state)
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { locale = locale
                        , method = "GET"
                        , path = Api.listUrl path (Requests.listParams (fields locale) request) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Requests.decoder
                        , toMsg = Answered model.tenantId request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery model.tenantId (ServerList.toQueryString step.state)) ]
    )


withQuery : Int -> String -> String
withQuery tenantId query =
    if String.isEmpty query then
        Route.href (Route.TenantApiRequests tenantId)

    else
        Route.href (Route.TenantApiRequests tenantId) ++ "?" ++ query


fields : Locale -> List (Rule.Field Row)
fields locale =
    [ Rule.choiceField "status"
        (Texts.filterStatus locale)
        (List.map (\value -> { value = value, label = Texts.statusClass locale value }) [ "2xx", "4xx", "5xx" ])
        statusClassOf
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    ]


statusClassOf : Row -> String
statusClassOf row =
    String.fromInt (row.status // 100) ++ "xx"


statusTone : Int -> Theme.Tone
statusTone status =
    if status < 300 then
        Theme.Success

    else if status < 500 then
        Theme.Warning

    else
        Theme.Danger


columns : Locale -> List (Table.Column Row Msg)
columns locale =
    [ Table.dateTime (Table.columnId "at") (Texts.colTime locale) .at [ Table.width 170 ]
    , Table.text (Table.columnId "path") (Texts.colPath locale) (\r -> r.method ++ " " ++ r.path) [ Table.minWidth 200 ]
    , Table.badge (Table.columnId "status") (Texts.colStatus locale) (\r -> ( statusTone r.status, String.fromInt r.status ++ refusalSuffix r )) [ Table.width 200 ]
    , Table.text (Table.columnId "key") (Texts.colKey locale) (\r -> r.keyName ++ " (" ++ r.keyPrefix ++ ")") [ Table.width 260, Table.unsortable ]
    , Table.text (Table.columnId "duration") (Texts.colDuration locale) (\r -> Format.int locale r.durationMs) [ Table.width 130 ]
    , Table.text (Table.columnId "ip") (Texts.colIp locale) .ip [ Table.width 140, Table.unsortable ]
    ]


refusalSuffix : Row -> String
refusalSuffix row =
    if String.isEmpty row.errorCode then
        ""

    else
        " " ++ row.errorCode


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer
        , Drawer.footer [ Button.view [ Button.secondary, Button.id "api-request-close", Button.onClick CloseDrawer, Button.settings context.settings ] (Texts.close locale) ]
        , Drawer.settings context.settings
        ]
        model.drawer
        (Texts.detailTitle locale)
        [ RemoteView.view [ RemoteView.settings context.settings ] model.detail (detailBody context model.viewer) |> Layout.stack [ Layout.gap 4 ] ]
    ]


detailBody : Context -> JsonViewer.State -> Requests.Detail -> List (Html Msg)
detailBody context viewer detail =
    let
        locale =
            Settings.locale context.settings

        row =
            detail.row
    in
    [ Text.paragraph (Texts.explain locale detail.explain)
    , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
        [ DescriptionList.text "ID" row.id
        , DescriptionList.text (Texts.colTime locale) (Settings.dateTime context.settings row.at)
        , DescriptionList.text (Texts.colKey locale) (row.keyName ++ " (" ++ row.keyPrefix ++ ")")
        , DescriptionList.text (Texts.colIp locale) row.ip
        , DescriptionList.text (Texts.colDuration locale) (Format.int locale row.durationMs)
        ]
    , Text.strong (Texts.jsonLabel locale)
    , JsonViewer.view ViewerMsg [ JsonViewer.ariaLabel (Texts.jsonLabel locale), JsonViewer.settings context.settings ] viewer detail.json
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
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.ariaLabel (Texts.filterLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Texts.tableLabel locale)
                , Table.settings context.settings
                , Table.columns (columns locale)
                , Table.rowId Ids.string .id
                , Table.searchable
                , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                , Table.onRowClick Open
                , Table.currentRow (\row -> Just row.id == model.openId)
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.emptyState [ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
                ]
                model.list
            ]
    }
