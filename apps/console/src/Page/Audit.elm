module Page.Audit exposing (Model, Msg, enter, init, overlays, refresh, update, view)

{-| The audit log (screen 17): every change in Console, newest first. A `ServerList` whose query
lives in the address, a filter bar on entity, kind of actor and "On behalf of" (the rows a
support session wrote), and a `Drawer` with the event: who, where from, and the changed fields as
a `Diff`. The two "All from..." links open the list searched for that person or address.
-}

import Api
import Api.Audit as Audit exposing (Row)
import Api.Json as Json
import Context exposing (Context, Out(..))
import Copy
import Copy.Audit as Texts
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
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
import Klar.Theme as Theme
import Route
import Ui
import Url


type alias Model =
    { list : ServerList.State Int Row
    , shown : Maybe String
    , asked : Maybe ServerList.Request
    , drawer : Drawer.State
    , openId : Maybe Int
    , detail : Remote Row
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Row))
    | Open Row
    | DrawerMsg Drawer.Msg
    | CloseDrawer
    | GotDetail Int (Result Api.Failure Row)


init : Model
init =
    { list = (ServerList.init "audit" []).state
    , shown = Nothing
    , asked = Nothing
    , drawer = Drawer.init "audit-drawer"
    , openId = Nothing
    , detail = Remote.NotAsked
    }


enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        step =
            Context.openList context query model.list
    in
    if not context.opened && model.shown == Just (ServerList.toQueryString step.state) then
        ( model, Cmd.none, [] )

    else
        follow context model step


{-| New rows were written (the changes poll): ask for the page again; the old rows stay on screen
until the new ones arrive.
-}
refresh : Context -> Model -> ( Model, Cmd Msg, List Out )
refresh context model =
    follow context model (ServerList.refresh model.list)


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

        Open row ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, openId = Just row.id, detail = Remote.Loading }
            , Cmd.batch
                [ Cmd.map DrawerMsg cmd
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "GET"
                    , path = "/api/audit/" ++ String.fromInt row.id
                    , key = ""
                    , body = Nothing
                    , decoder = Audit.decoder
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
                    Ok row ->
                        ( { model | detail = Remote.Loaded row }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, [] )


follow : Context -> Model -> ServerList.Step Int Row -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings
    in
    ( { model
        | list = step.state
        , asked = List.head (List.reverse step.requests) |> orElse model.asked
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
                        , path = Api.listUrl "audit" (Audit.listParams (fields locale) request) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Audit.decoder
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


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback value =
    case value of
        Just _ ->
            value

        Nothing ->
            fallback


withQuery : String -> String
withQuery query =
    if String.isEmpty query then
        Route.href Route.Audit

    else
        Route.href Route.Audit ++ "?" ++ query


entities : List String
entities =
    [ "tenant", "user", "invitation", "role", "impersonation", "savedViews" ]


fields : Locale -> List (Rule.Field Row)
fields locale =
    [ Rule.choiceField "entity"
        (Texts.filterEntity locale)
        (List.map (\value -> { value = value, label = Texts.entityName locale value }) entities)
        .entity
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "actor"
        (Texts.colActor locale)
        (List.map (\value -> { value = value, label = Texts.actorName locale value }) [ "user", "staff", "system" ])
        .actorKind
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "behalf"
        (Texts.filterBehalf locale)
        [ { value = "yes", label = Texts.yes locale } ]
        (\row ->
            if row.onBehalfOfId > 0 then
                "yes"

            else
                ""
        )
        |> Rule.withOperators [ Rule.Is ]
    , Rule.dateField "date" (Texts.filterDate locale) (\_ -> Nothing)
        |> Rule.withOperators [ Rule.OnOrAfter, Rule.OnOrBefore ]
    ]


actorTone : String -> Theme.Tone
actorTone kind =
    case kind of
        "staff" ->
            Theme.Info

        "system" ->
            Theme.Neutral

        _ ->
            Theme.Success


who : Locale -> Row -> String
who locale row =
    if row.onBehalfOfId > 0 then
        row.userName ++ " " ++ Texts.behalfName locale row.onBehalfOfName

    else
        row.userName


columns : Locale -> List (Table.Column Row Msg)
columns locale =
    [ Table.dateTime (Table.columnId "at") (Texts.colTime locale) .at [ Table.width 170 ]
    , Table.text (Table.columnId "user") (Texts.colUser locale) (who locale) [ Table.width 240 ]
    , Table.badge (Table.columnId "kind") (Texts.colActor locale) (\r -> ( actorTone r.actorKind, Texts.actorName locale r.actorKind )) [ Table.width 110, Table.unsortable ]
    , Table.text (Table.columnId "action") (Texts.colAction locale) (\r -> Texts.actionName locale r.action r.summary) [ Table.minWidth 240 ]
    , Table.text (Table.columnId "entity") (Texts.colEntity locale) (\r -> Texts.entityName locale r.entity) [ Table.width 150 ]
    , Table.text (Table.columnId "tenant") (Texts.colTenant locale) .tenantName [ Table.width 200, Table.unsortable ]
    ]


{-| The drawer of one event.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer
        , Drawer.footer [ Button.view [ Button.secondary, Button.id "audit-close", Button.onClick CloseDrawer, Button.settings context.settings ] (Texts.close locale) ]
        , Drawer.settings context.settings
        ]
        model.drawer
        (Texts.detailTitle locale)
        [ RemoteView.view [ RemoteView.settings context.settings ] model.detail (detailBody context) |> Layout.stack [ Layout.gap 4 ] ]
    ]


searchLink : String -> String
searchLink text =
    Route.href Route.Audit ++ "?search=" ++ Url.percentEncode text


detailBody : Context -> Row -> List (Html Msg)
detailBody context row =
    let
        locale =
            Settings.locale context.settings

        link label href =
            Link.view [ Link.settings context.settings ] (Link.internal href) label
    in
    [ Text.paragraph (Texts.actionName locale row.action row.summary)
    , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
        ([ DescriptionList.text (Texts.colTime locale) (Settings.dateTime context.settings row.at)
         , DescriptionList.html (Texts.colUser locale)
            (Html.span [] [ Html.text (row.userName ++ " "), Badge.status (actorTone row.actorKind) (Texts.actorName locale row.actorKind) ])
         ]
            ++ (if row.onBehalfOfId > 0 then
                    [ DescriptionList.text (Texts.onBehalfOf locale) row.onBehalfOfName ]

                else
                    []
               )
            ++ [ DescriptionList.text (Texts.colEntity locale) (Texts.entityName locale row.entity ++ " " ++ String.fromInt row.entityId)
               , DescriptionList.html (Texts.colTenant locale)
                    (if row.tenantId > 0 then
                        link row.tenantName (Route.href (Route.Tenant row.tenantId))

                     else
                        Html.text "-"
                    )
               , DescriptionList.text (Texts.ipLabel locale) row.ip
               , DescriptionList.text (Texts.device locale) row.userAgent
               ]
        )
    , Layout.row [ Layout.gap 3, Layout.wrap ]
        (List.filterMap identity
            [ if String.isEmpty row.userName then
                Nothing

              else
                Just (link (Texts.allFromUser locale row.userName) (searchLink row.userName))
            , if String.isEmpty row.ip then
                Nothing

              else
                Just (link (Texts.allFromIp locale row.ip) (searchLink row.ip))
            ]
        )
    , Ui.changes context.settings (Texts.changesTitle locale) (Texts.noChanges locale) row.changes
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        exportAction =
            case ( model.asked, Context.can context "audit.export" ) of
                ( Just request, True ) ->
                    [ Button.view
                        [ Button.secondary
                        , Button.id "audit-export"
                        , Button.icon Icon.download
                        , Button.href (Link.serverFile { url = Api.listUrl "audit/export.csv" (Audit.listParams (fields locale) request) request, fileName = "audit.csv" })
                        , Button.settings context.settings
                        ]
                        (Texts.exportCsv locale)
                    ]

                _ ->
                    []
    in
    { header = Ui.pageHeader { title = Copy.auditLog locale, subtitle = Texts.listIntro locale, actions = exportAction }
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
                , Table.rowId Ids.int .id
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
