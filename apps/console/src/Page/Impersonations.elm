module Page.Impersonations exposing (Model, Msg, enter, init, overlays, update, view)

{-| Support sessions (screen 16): who viewed as whom, why, for how long and what came of it. A
`ServerList` whose query lives in the address; a row opens a `Drawer` with the session and its
audit rows, and for a running session an "End now" button.
-}

import Api
import Api.Impersonation as Impersonation exposing (Detail, Row)
import Api.Json as Json
import Context exposing (Context, Out(..))
import Copy
import Copy.AuditSentence as AuditSentence
import Copy.Support as Texts
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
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
import Klar.Timeline as Timeline
import Route
import Ui


type alias Model =
    { list : ServerList.State Int Row
    , shown : Maybe String
    , drawer : Drawer.State
    , openId : Maybe Int
    , detail : Remote Detail
    , keys : Api.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Row))
    | Open Row
    | DrawerMsg Drawer.Msg
    | CloseDrawer
    | GotDetail Int (Result Api.Failure Detail)
    | EndNow Int
    | Ended (Result Api.Failure Row)


fresh : ServerList.State Int Row
fresh =
    (ServerList.init "support-sessions" []).state


init : Model
init =
    { list = fresh
    , shown = Nothing
    , drawer = Drawer.init "support-session-drawer"
    , openId = Nothing
    , detail = Remote.NotAsked
    , keys = Api.initKeys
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
        follow context { model | keys = Api.initKeys } step


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


fetchDetail : Context -> Int -> Cmd Msg
fetchDetail context id =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/impersonations/" ++ String.fromInt id
        , key = ""
        , body = Nothing
        , decoder = Impersonation.detailDecoder
        , toMsg = GotDetail id
        }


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

        Open row ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, openId = Just row.id, detail = Remote.Loading }
            , Cmd.batch [ Cmd.map DrawerMsg cmd, fetchDetail context row.id ]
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
                    Ok detail ->
                        ( { model | detail = Remote.Loaded detail }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, [] )

        EndNow id ->
            let
                ( key, keys ) =
                    Api.takeKey context.keySeed model.keys
            in
            ( { model | keys = keys }
            , Api.request
                { locale = locale
                , method = "POST"
                , path = "/api/impersonations/" ++ String.fromInt id ++ "/end"
                , key = key
                , body = Just (Encode.object [])
                , decoder = Impersonation.rowDecoder
                , toMsg = Ended
                }
            , []
            )

        Ended result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok row ->
                    let
                        ( next, cmd, out ) =
                            follow context settled (ServerList.refresh settled.list)
                    in
                    ( { next | detail = Remote.refresh next.detail }
                    , Cmd.batch [ cmd, fetchDetail context row.id ]
                    , Notify Theme.Success (Texts.endNowDone locale) :: out
                    )

                Err failure ->
                    ( settled, Cmd.none, failed failure )


follow : Context -> Model -> ServerList.Step Int Row -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings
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
                        , path = Api.listUrl "impersonations" (Impersonation.listParams (fields locale) request) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Impersonation.rowDecoder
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
        Route.href Route.Impersonations

    else
        Route.href Route.Impersonations ++ "?" ++ query


fields : Locale -> List (Rule.Field Row)
fields locale =
    [ Rule.choiceField "status"
        (Texts.filterStatus locale)
        (List.map (\value -> { value = value, label = Texts.statusName locale value }) [ "active", "ended" ])
        .status
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "mode"
        (Texts.filterMode locale)
        (List.map (\value -> { value = value, label = Texts.modeName locale value }) [ "read", "write" ])
        .mode
        |> Rule.withOperators [ Rule.Is ]
    ]


modeTone : String -> Theme.Tone
modeTone mode =
    if mode == "write" then
        Theme.Warning

    else
        Theme.Neutral


statusTone : String -> Theme.Tone
statusTone status =
    if status == "active" then
        Theme.Success

    else
        Theme.Neutral


columns : Locale -> List (Table.Column Row Msg)
columns locale =
    [ Table.dateTime (Table.columnId "started") (Texts.colStarted locale) .startedAt [ Table.width 170 ]
    , Table.text (Table.columnId "staff") (Texts.colStaff locale) .staffName [ Table.width 160 ]
    , Table.text (Table.columnId "member") (Texts.colMember locale) .memberName [ Table.width 160 ]
    , Table.text (Table.columnId "tenant") (Texts.colTenant locale) .tenantName [ Table.width 200 ]
    , Table.text (Table.columnId "reason") (Texts.colReason locale) .reason [ Table.minWidth 240, Table.unsortable ]
    , Table.badge (Table.columnId "mode") (Texts.colMode locale) (\r -> ( modeTone r.mode, Texts.modeName locale r.mode )) [ Table.width 150 ]
    , Table.badge (Table.columnId "writes") (Texts.colStatus locale) (\r -> ( statusTone r.status, Texts.statusName locale r.status )) [ Table.width 130, Table.unsortable ]
    ]


{-| The drawer of one session: the facts and the session's audit rows.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings

        canEnd row =
            row.status == "active" && Context.can context "impersonate.start"
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer
        , Drawer.footer
            (case Remote.toMaybe model.detail of
                Just detail ->
                    (if canEnd detail.session then
                        [ Button.view [ Button.danger, Button.id "support-session-end", Button.onClick (EndNow detail.session.id), Button.settings context.settings ] (Texts.endNow locale) ]

                     else
                        []
                    )
                        ++ [ Button.view [ Button.secondary, Button.id "support-session-close", Button.onClick CloseDrawer, Button.settings context.settings ] (Texts.close locale) ]

                Nothing ->
                    [ Button.view [ Button.secondary, Button.id "support-session-close", Button.onClick CloseDrawer, Button.settings context.settings ] (Texts.close locale) ]
            )
        , Drawer.settings context.settings
        ]
        model.drawer
        (Texts.sessionsLabel locale)
        [ RemoteView.view [ RemoteView.settings context.settings ] model.detail (detailBody context) |> Layout.stack [ Layout.gap 4 ] ]
    ]


detailBody : Context -> Detail -> List (Html Msg)
detailBody context detail =
    let
        locale =
            Settings.locale context.settings

        s =
            detail.session
    in
    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
        [ DescriptionList.text (Texts.colStaff locale) s.staffName
        , DescriptionList.text (Texts.colMember locale) s.memberName
        , DescriptionList.html (Texts.colTenant locale)
            (Link.view [ Link.settings context.settings ] (Link.internal (Route.href (Route.Tenant s.tenantId))) s.tenantName)
        , DescriptionList.text (Texts.colReason locale) s.reason
        , DescriptionList.html (Texts.colMode locale) (Badge.status (modeTone s.mode) (Texts.modeName locale s.mode))
        , DescriptionList.text (Texts.colStarted locale) (Settings.dateTime context.settings s.startedAt)
        , DescriptionList.text (Texts.colEnded locale)
            (case s.endedAt of
                Just at ->
                    Settings.dateTime context.settings at ++ " - " ++ Texts.endReasonName locale s.endReason

                Nothing ->
                    if s.status == "active" then
                        Texts.statusName locale "active"

                    else
                        Settings.dateTime context.settings s.endsAt ++ " - " ++ Texts.endReasonName locale s.endReason
            )
        , DescriptionList.text (Texts.colWrites locale) (Format.int locale s.writes)
        ]
    , Card.view [ Card.title (Texts.auditTitle locale) ]
        [ if List.isEmpty detail.audit then
            Text.paragraph (Texts.noAudit locale)

          else
            Timeline.view [ Timeline.ariaLabel (Texts.auditTitle locale), Timeline.compact, Timeline.id "support-session-audit", Timeline.settings context.settings ]
                (List.map
                    (\row ->
                        Timeline.event ("audit-" ++ String.fromInt row.id) row.at (AuditSentence.sentence locale row.summary)
                            |> Timeline.withAuthor
                                (if String.isEmpty row.onBehalfOfName then
                                    row.userName

                                 else
                                    row.userName ++ " / " ++ row.onBehalfOfName
                                )
                    )
                    detail.audit
                )
        ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Copy.supportSessions locale, subtitle = Texts.listIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.ariaLabel (Texts.filterLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Texts.sessionsLabel locale)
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
