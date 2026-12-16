module Page.Clashes exposing (Model, Msg, init, update, view)

{-| Screen 13, the clash report (S9): what the term's timetable already breaks, in three tabs.
Clashes (room, teacher, students, capacity, room type) are a table grouped by kind where each
row links to the place to fix it; Unscheduled lists the sections with no weekly meeting;
Teacher load shows every teacher's weekly lessons against their maximum, the over-loaded
first. Read-only; the change itself is the timetable's (S10).
-}

import Api
import Api.Timetable exposing (Clash, ClashReport, TeacherLoad)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Klar.Badge as Badge
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url.Builder


type Tab
    = ClashesTab
    | UnscheduledTab
    | LoadTab


type alias Model =
    { report : Remote ClashReport
    , tabs : Tabs.State Tab
    , clashTable : Table.State Int
    , unscheduledTable : Table.State Int
    , loadTable : Table.State Int
    }


type Msg
    = Got (Result Api.Failure ClashReport)
    | Retry
    | TabsMsg (Tabs.Msg Tab)
    | ClashTableMsg Table.Msg
    | UnscheduledTableMsg Table.Msg
    | LoadTableMsg Table.Msg


init : Context -> ( Model, Cmd Msg )
init context =
    ( { report = Remote.Loading
      , tabs = Tabs.init "clash-tabs" ClashesTab
      , clashTable = Table.init "clash-table"
      , unscheduledTable = Table.init "unscheduled-table"
      , loadTable = Table.init "load-table"
      }
    , load context
    )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/timetable/clashes" Api.Timetable.clashReportDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( report, effect ) =
                    Ui.settle model.report result
            in
            ( { model | report = report }, Cmd.none, effect )

        Retry ->
            ( { model | report = Remote.refresh model.report }, load context, NoEffect )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, NoEffect )

        ClashTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.clashTable
            in
            ( { model | clashTable = table }, Cmd.map ClashTableMsg cmd, NoEffect )

        UnscheduledTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.unscheduledTable
            in
            ( { model | unscheduledTable = table }, Cmd.map UnscheduledTableMsg cmd, NoEffect )

        LoadTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.loadTable
            in
            ( { model | loadTable = table }, Cmd.map LoadTableMsg cmd, NoEffect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "room" ->
            text locale "Rom dobbeltbooket" "Room double-booked"

        "teacher" ->
            text locale "Lærer dobbeltbooket" "Teacher double-booked"

        "students" ->
            text locale "Elever i to grupper samtidig" "Students in two sections at once"

        "capacity" ->
            text locale "Rommet er for lite" "Room too small"

        _ ->
            text locale "Feil romtype" "Wrong room type"


{-| A clash with its place in the list, for the table's row id.
-}
type alias Row =
    { id : Int, clash : Clash }


rowsOf : ClashReport -> List Row
rowsOf report =
    List.indexedMap Row report.clashes


{-| Where to look at a clash: the day view at the slot where it happens (the date, the building
and the page of rooms that holds the room), else the first section.
-}
target : Clash -> String
target clash =
    case ( clash.date, clash.building ) of
        ( Just date, Just building ) ->
            Route.href Route.Timetable
                ++ Url.Builder.toQuery
                    (List.filterMap identity
                        [ Just (Url.Builder.string "date" date)
                        , Just (Url.Builder.string "building" building)
                        , clash.roomPage
                            |> Maybe.andThen
                                (\p ->
                                    if p > 1 then
                                        Just (Url.Builder.int "rooms" p)

                                    else
                                        Nothing
                                )
                        ]
                    )

        _ ->
            case clash.sectionIds of
                first :: _ ->
                    Route.href (Route.SectionDetail first)

                [] ->
                    Route.href Route.Timetable


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        counts =
            model.report |> Remote.toMaybe

        count f =
            counts |> Maybe.map (f >> Tabs.withCount) |> Maybe.withDefault identity
    in
    ListKit.frame
        { title = text locale "Konfliktrapport" "Clash report"
        , intro = text locale "Hva timeplanen for terminen allerede bryter" "What this term's timetable already breaks"
        , actions =
            [ ListKit.link settings Route.Timetable (text locale "Til timeplanen" "Back to the timetable") ]
        }
        (Tabs.view TabsMsg
            [ Tabs.ariaLabel (text locale "Konfliktrapport" "Clash report")
            , Tabs.settings settings
            , Tabs.tabs
                [ Tabs.tab ClashesTab (text locale "Konflikter" "Clashes")
                    |> count (.clashes >> List.length)
                    |> Tabs.withPanel (\() -> clashesPanel context model)
                , Tabs.tab UnscheduledTab (text locale "Uten timeplan" "Unscheduled")
                    |> count (.unscheduled >> List.length)
                    |> Tabs.withPanel (\() -> unscheduledPanel context model)
                , Tabs.tab LoadTab (text locale "Lærerbelastning" "Teacher load")
                    |> count .overloaded
                    |> Tabs.withPanel (\() -> loadPanel context model)
                ]
            ]
            model.tabs
        )


clashesPanel : Context -> Model -> Html Msg
clashesPanel context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Table.view ClashTableMsg
        [ Table.ariaLabel (text locale "Konflikter i timeplanen" "Timetable clashes")
        , Table.settings settings
        , Table.columns
            [ Table.text (Table.columnId "kind") (text locale "Type" "Kind") (\r -> kindName locale r.clash.kind) [ Table.width 260 ]
            , Table.text (Table.columnId "message")
                (text locale "Konflikt" "Clash")
                (\r -> r.clash.message)
                [ Table.minWidth 320
                , Table.cell
                    (\r ->
                        Html.a [ Html.Attributes.href (target r.clash) ] [ Html.text r.clash.message ]
                    )
                ]
            ]
        , Table.rowId Ids.int .id
        , Table.remote (Remote.map rowsOf model.report)
        , Table.onRetry Retry
        , Table.groupBy (Table.columnId "kind")
        , Table.emptyState
            [ EmptyState.title (text locale "Ingen konflikter i timeplanen for denne terminen." "No clashes in this term's timetable.")
            ]
        ]
        model.clashTable


unscheduledPanel : Context -> Model -> Html Msg
unscheduledPanel context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Table.view UnscheduledTableMsg
        [ Table.ariaLabel (text locale "Grupper uten timeplan" "Sections with no timetable")
        , Table.settings settings
        , Table.columns
            [ Table.text (Table.columnId "name")
                (text locale "Gruppe" "Section")
                .name
                [ Table.minWidth 220
                , Table.cell (\u -> Html.a [ Html.Attributes.href (Route.href (Route.SectionDetail u.id)) ] [ Html.text u.name ])
                ]
            , Table.text (Table.columnId "block") (text locale "Blokk" "Block") .block [ Table.width 100 ]
            , Table.int (Table.columnId "enrolled") (text locale "Påmeldt" "Enrolled") .enrolled [ Table.alignRight, Table.width 120 ]
            ]
        , Table.rowId Ids.int .id
        , Table.remote (Remote.map .unscheduled model.report)
        , Table.onRetry Retry
        , Table.emptyState [ EmptyState.title (text locale "Alle grupper har timer." "Every section has lessons.") ]
        ]
        model.unscheduledTable


loadPanel : Context -> Model -> Html Msg
loadPanel context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Table.view LoadTableMsg
        [ Table.ariaLabel (text locale "Lærerbelastning" "Teacher load")
        , Table.settings settings
        , Table.columns
            [ Table.text (Table.columnId "name")
                (text locale "Lærer" "Teacher")
                .name
                [ Table.minWidth 200
                , Table.cell (\t -> Html.a [ Html.Attributes.href (Route.href (Route.StaffDetail t.staffId)) ] [ Html.text t.name ])
                ]
            , Table.int (Table.columnId "lessons") (text locale "Timer per uke" "Lessons per week") .lessons [ Table.alignRight, Table.width 150 ]
            , Table.int (Table.columnId "max") (text locale "Maks" "Maximum") .max [ Table.alignRight, Table.width 110 ]
            , Table.text (Table.columnId "load")
                (text locale "Belastning" "Load")
                (\t -> String.fromInt t.lessons ++ " / " ++ String.fromInt t.max)
                [ Table.minWidth 220
                , Table.unsortable
                , Table.cell (loadCell settings locale)
                ]
            ]
        , Table.rowId Ids.int .staffId
        , Table.remote (Remote.map .load model.report)
        , Table.onRetry Retry
        , Table.emptyState [ EmptyState.title (text locale "Ingen lærere" "No teachers") ]
        ]
        model.loadTable


loadCell : Settings.Settings -> Locale -> TeacherLoad -> Html Msg
loadCell settings locale t =
    let
        over =
            t.lessons > t.max
    in
    Layout.row [ Layout.gap 2, Layout.alignCenter ]
        [ Progress.view
            ([ Progress.outOf (min t.lessons t.max) (max 1 t.max)
             , Progress.valueText (String.fromInt t.lessons ++ " / " ++ String.fromInt t.max)
             , Progress.ariaLabel (t.name ++ ": " ++ String.fromInt t.lessons ++ " / " ++ String.fromInt t.max)
             , Progress.settings settings
             ]
                ++ (if over then
                        [ Progress.tone Theme.Danger ]

                    else
                        []
                   )
            )
        , if over then
            Badge.view [ Badge.tone Theme.Danger, Badge.settings settings ] (text locale "Over grensen" "Over the limit")

          else
            Html.text ""
        ]
