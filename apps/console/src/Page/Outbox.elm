module Page.Outbox exposing (Model, Msg, enter, init, overlays, update, view)

{-| The outbox (screen 42): every message the product would send, with the banner "Simulated:
nothing is sent". One page for the platform (`/outbox`, staff with `delivery.read`) and for one
organisation (`/tenants/{id}/outbox`, `org.audit`). A row opens a `Drawer` with the message
rendered from its Markdown.
-}

import Api
import Api.Admin as Admin exposing (OutboxRow)
import Api.Json as Json
import Context exposing (Context, Out(..))
import Copy.Admin as Texts
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Overlay exposing (Overlay)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { tenant : Maybe Int
    , list : ServerList.State Int OutboxRow
    , shown : Maybe String
    , drawer : Drawer.State
    , open : Maybe OutboxRow
    }


type Msg
    = ListMsg (ServerList.Msg OutboxRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer OutboxRow))
    | Open OutboxRow
    | DrawerMsg Drawer.Msg
    | CloseDrawer


fresh : ServerList.State Int OutboxRow
fresh =
    (ServerList.init "outbox" []).state


init : Model
init =
    { tenant = Nothing, list = fresh, shown = Nothing, drawer = Drawer.init "outbox-drawer", open = Nothing }


{-| `tenant` is the organisation of `/tenants/{id}/outbox`; Nothing is the platform's own page.
-}
enter : Context -> Maybe Int -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context tenant query model =
    let
        base =
            if model.tenant /= tenant then
                { init | tenant = tenant }

            else
                model

        step =
            Context.openList context query base.list
    in
    if not context.opened && base.shown == Just (ServerList.toQueryString step.state) then
        ( base, Cmd.none, [] )

    else
        follow context base step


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
            ( { model | drawer = drawer, open = Just row }, Cmd.map DrawerMsg cmd, [] )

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
            ( { model | drawer = drawer, open = Nothing }, Cmd.map DrawerMsg cmd, [] )


basePath : Maybe Int -> String
basePath tenant =
    case tenant of
        Just id ->
            "tenants/" ++ String.fromInt id ++ "/outbox"

        Nothing ->
            "outbox"


follow : Context -> Model -> ServerList.Step Int OutboxRow -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings

        route =
            case model.tenant of
                Just id ->
                    Route.TenantOutbox id

                Nothing ->
                    Route.Outbox

        withQuery query =
            if String.isEmpty query then
                Route.href route

            else
                Route.href route ++ "?" ++ query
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
                        , path = Api.listUrl (basePath model.tenant) (listParams locale request) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Admin.outboxDecoder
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


listParams : Locale -> ServerList.Request -> List ( String, String )
listParams locale request =
    List.filterMap identity
        [ Rule.valuesOf (fields locale) "kind" request.rule |> Maybe.andThen List.head |> Maybe.map (\kind -> ( "kind", kind )) ]


kinds : List String
kinds =
    [ "invitation", "invoice", "dunning1", "dunning2", "dunning3", "impersonationStarted", "quotaReached", "trialMovedToFree", "staffInvited" ]


fields : Locale -> List (Rule.Field OutboxRow)
fields locale =
    [ Rule.choiceField "kind"
        (Texts.filterKind locale)
        (List.map (\kind -> { value = kind, label = Texts.kindName locale kind }) kinds)
        .kind
        |> Rule.withOperators [ Rule.Is ]
    ]


columns : Context -> Bool -> List (Table.Column OutboxRow Msg)
columns context platform =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.dateTime (Table.columnId "at") (Texts.colTime locale) .at [ Table.width 170 ]
    , Table.text (Table.columnId "to") (Texts.colTo locale) .to [ Table.width 240 ]
    , Table.badge (Table.columnId "kind") (Texts.colKind locale) (\r -> ( Theme.Neutral, Texts.kindName locale r.kind )) [ Table.width 170, Table.unsortable ]
    , Table.text (Table.columnId "subject") (Texts.colSubject locale) .subject [ Table.minWidth 260 ]
    ]
        ++ (if platform then
                [ Table.text (Table.columnId "tenant") (Texts.colTenant locale) .tenantName [ Table.width 200 ] ]

            else
                []
           )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer
        , Drawer.footer [ Button.view [ Button.secondary, Button.id "outbox-close", Button.onClick CloseDrawer, Button.settings context.settings ] (Texts.cancel locale) ]
        , Drawer.settings context.settings
        ]
        model.drawer
        (Texts.outboxDrawerLabel locale)
        (case model.open of
            Just row ->
                [ Layout.stack [ Layout.gap 4 ]
                    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
                        [ DescriptionList.text (Texts.colTo locale) row.to
                        , DescriptionList.text (Texts.subjectLabel locale) row.subject
                        , DescriptionList.html (Texts.colKind locale) (Badge.status Theme.Neutral (Texts.kindName locale row.kind))
                        , DescriptionList.text (Texts.colTime locale) (Settings.dateTime context.settings row.at)
                        ]
                    , Html.div [ Attributes.id "outbox-message" ] [ Markdown.view [ Markdown.settings context.settings, Markdown.headingOffset 2 ] row.body ]
                    ]
                ]

            Nothing ->
                []
        )
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        platform =
            model.tenant == Nothing
    in
    { header = Ui.pageHeader { title = Texts.outboxTitle locale, subtitle = Texts.outboxIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ Alert.view [ Alert.banner, Alert.tone Theme.Info, Alert.id "outbox-simulated", Alert.settings context.settings ] (Texts.simulated locale)
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.ariaLabel (Texts.filterKind locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Texts.outboxTableLabel locale)
                , Table.settings context.settings
                , Table.columns (columns context platform)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                , Table.onRowClick Open
                , Table.currentRow (\row -> Maybe.map .id model.open == Just row.id)
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.emptyState [ EmptyState.title (Texts.emptyOutboxTitle locale), EmptyState.description (Texts.emptyOutboxText locale) ]
                ]
                model.list
            ]
    }
