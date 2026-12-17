module Page.Audit exposing (Model, Msg, enter, init, overlays, update, view)

{-| Screen 29, the audit log: what was done, by whom and when, newest first. The filters (entity,
action, user and a date range) are read from the address, so a link from another screen can say
"everything done to this section"; a row opens a drawer with the entry and the fields it changed.
-}

import Api
import Api.Admin exposing (AuditRow)
import Context exposing (Context)
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Button as Button
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int AuditRow
    , asked : Bool
    , filters : List ( String, String )
    , drawer : Drawer.State
    , open : Maybe AuditRow
    }


type Msg
    = ListMsg (ServerList.Msg AuditRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer AuditRow))
    | OpenRow AuditRow
    | Close
    | DrawerMsg Drawer.Msg


init : Model
init =
    { list = (ServerList.init "audit" []).state
    , asked = False
    , filters = []
    , drawer = Drawer.init "audit-drawer"
    , open = Nothing
    }


{-| The filters the address carries besides the list's own query.
-}
filterNames : List String
filterNames =
    [ "entity", "action", "user", "from", "to" ]


filtersOf : String -> List ( String, String )
filtersOf query =
    query
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ name, value ] ->
                        if List.member name filterNames && value /= "" then
                            Just ( name, value )

                        else
                            Nothing

                    _ ->
                        Nothing
            )


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        withFilters =
            { model | filters = filtersOf query }

        step =
            ServerList.fromQueryString query withFilters.list
    in
    follow context
        withFilters
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh withFilters.list

         else
            step
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        OpenRow row ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("audit-" ++ String.fromInt row.id) model.drawer
            in
            ( { model | drawer = drawer, open = Just row }, Cmd.map DrawerMsg cmd, NoEffect )

        Close ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )


follow : Context -> Model -> ServerList.Step Int AuditRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "audit"
                , route = Route.AuditLog
                , params = model.filters
                , decoder = Api.Admin.auditRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


columns : Settings.Settings -> Locale -> List (Table.Column AuditRow Msg)
columns settings locale =
    [ Table.text (Table.columnId "at")
        (text locale "Tidspunkt" "When")
        (\r -> Settings.dateTime settings r.at)
        [ Table.width 150, Table.unsortable ]
    , Table.text (Table.columnId "user") (text locale "Bruker" "User") .user [ Table.width 170, Table.unsortable ]
    , Table.text (Table.columnId "action") (text locale "Handling" "Action") .action [ Table.width 170, Table.unsortable ]
    , Table.text (Table.columnId "summary")
        (text locale "Sammendrag" "Summary")
        .summary
        [ Table.minWidth 260
        , Table.unsortable
        , Table.cell (\r -> Button.view [ Button.ghost, Button.small, Button.onClick (OpenRow r), Button.settings settings ] r.summary)
        ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        active =
            model.filters
                |> List.map (\( name, value ) -> name ++ " " ++ value)
                |> String.join ", "
    in
    ListKit.frame
        { title = text locale "Revisjonslogg" "Audit log"
        , intro =
            if String.isEmpty active then
                text locale "Alt som er gjort, nyeste først." "Everything that was done, newest first."

            else
                text locale "Filtrert på: " "Filtered by: " ++ active
        , actions = []
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Revisjonslogg" "Audit log")
            , Table.settings settings
            , Table.columns (columns settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk i sammendrag eller bruker" "Search the summary or the user")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.emptyState [ EmptyState.title (text locale "Ingen hendelser funnet" "No events found") ]
            ]
            model.list
        )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        entry row =
            AuditLog.entry { id = row.id, actor = row.user, action = row.summary, at = row.at }
                |> (\base ->
                        if List.isEmpty row.changes then
                            base

                        else
                            AuditLog.withDiff
                                (Diff.fields
                                    (List.map
                                        (\c ->
                                            { label = c.field
                                            , before =
                                                if c.from == "" then
                                                    Nothing

                                                else
                                                    Just c.from
                                            , after =
                                                if c.to == "" then
                                                    Nothing

                                                else
                                                    Just c.to
                                            }
                                        )
                                        row.changes
                                    )
                                )
                                base
                   )
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose Close, Drawer.large, Drawer.settings settings ]
        model.drawer
        (text locale "Hendelse" "Event")
        (case model.open of
            Just row ->
                [ AuditLog.view
                    [ AuditLog.id "audit-entry", AuditLog.settings settings ]
                    { label = text locale "Hendelse" "Event"
                    , ids = Ids.int
                    , entries = Remote.Loaded [ entry row ]
                    }
                ]

            Nothing ->
                []
        )
    ]
