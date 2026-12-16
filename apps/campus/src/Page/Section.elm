module Page.Section exposing (Model, Msg, init, overlays, update, view)

{-| Screen 10, one section: overview with the fill bar and the status `StateMachine`, the tabs
Roster, Waiting list (both read-only until S7) and History, and the capacity drawer. Raising a
full section's capacity enrols the first students who wait (the server promotes).
-}

import Api
import Api.Sections exposing (Event, Roster, RosterRow, Section)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Sortable as Sortable
import Klar.StateMachine as Machine
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.ListKit as ListKit
import Page.SectionMeetings
import Route
import Ui exposing (Effect(..))


type Tab
    = RosterTab
    | WaitingTab
    | MeetingsTab
    | HistoryTab


type alias CapacityFields =
    { capacity : Form.Field (Maybe Float) }


type alias Model =
    { id : Int
    , section : Remote Section
    , roster : Remote Roster
    , tabs : Tabs.State Tab
    , enrolledTable : Table.State Int
    , waitingTable : Table.State Int
    , drawer : Drawer.State
    , form : Form.State ()
    , statusFailure : Maybe String
    , dropDialog : ConfirmDialog.State
    , dropping : Maybe RosterRow
    , sortable : Sortable.State Int
    , orderFailure : Maybe String
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure Section)
    | GotRoster (Result Api.Failure Roster)
    | Reload
    | TabsMsg (Tabs.Msg Tab)
    | EnrolledMsg Table.Msg
    | WaitingMsg Table.Msg
    | OpenCapacity
    | CloseCapacity
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Section)
    | StatusEvent String
    | StatusSaved (Result Api.Failure Section)
    | AskDrop String RosterRow
    | DropMsg ConfirmDialog.Msg
    | ConfirmDrop
    | CancelDrop
    | Dropped (Result Api.Failure (List Api.Sections.Promotion))
    | SortMsg Sortable.Msg
    | OrderSaved (Result Api.Failure Roster)


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


capacityForm : Form.Form () CapacityFields Int
capacityForm =
    Spec.define "section" CapacityFields round
        |> Spec.with (Spec.number "capacity" |> Spec.label (say "Plasser" "Capacity") |> Spec.required |> Spec.whole |> Spec.range 1 1000 |> Spec.serverKey "capacity")
        |> Spec.build


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , section = Remote.Loading
      , roster = Remote.Loading
      , tabs = Tabs.init "section-tabs" RosterTab
      , enrolledTable = Table.init "section-roster"
      , waitingTable = Table.init "section-waiting"
      , drawer = Drawer.init "section-drawer"
      , form = Form.init capacityForm
      , statusFailure = Nothing
      , dropDialog = ConfirmDialog.init "section-drop-dialog"
      , dropping = Nothing
      , sortable = Sortable.init "section-waiting-order"
      , orderFailure = Nothing
      , keys = Api.initKeys nonce
      }
    , Cmd.batch [ load context id, loadRoster context id ]
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/sections/" ++ String.fromInt id) Api.Sections.sectionDecoder Got


loadRoster : Context -> Int -> Cmd Msg
loadRoster context id =
    Ui.get context.settings ("/api/sections/" ++ String.fromInt id ++ "/roster") Api.Sections.rosterDecoder GotRoster


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


put : Context -> String -> Section -> Int -> String -> (Result Api.Failure Section -> Msg) -> Cmd Msg
put context key s capacity status toMsg =
    Api.request
        { language = Context.language context.settings
        , method = "PUT"
        , path = "/api/sections/" ++ String.fromInt s.id
        , key = key
        , body = Just (Encode.object [ ( "version", Encode.int s.version ), ( "capacity", Encode.int capacity ), ( "status", Encode.string status ) ])
        , decoder = Api.Sections.sectionDecoder
        , toMsg = toMsg
        }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( section, effect ) =
                    Ui.settle model.section result
            in
            ( { model | section = section }, Cmd.none, effect )

        GotRoster result ->
            let
                ( roster, effect ) =
                    Ui.settle model.roster result
            in
            ( { model | roster = roster }, Cmd.none, effect )

        Reload ->
            ( { model | section = Remote.refresh model.section, roster = Remote.refresh model.roster }
            , Cmd.batch [ load context model.id, loadRoster context model.id ]
            , NoEffect
            )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, NoEffect )

        EnrolledMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.enrolledTable
            in
            ( { model | enrolledTable = table }, Cmd.map EnrolledMsg cmd, NoEffect )

        WaitingMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.waitingTable
            in
            ( { model | waitingTable = table }, Cmd.map WaitingMsg cmd, NoEffect )

        OpenCapacity ->
            case Remote.toMaybe model.section of
                Just s ->
                    let
                        ( drawer, cmd ) =
                            Drawer.open "section-capacity-edit" (Drawer.setInitialFocus [ "section-capacity" ] model.drawer)
                    in
                    ( { model
                        | drawer = drawer
                        , form = Form.init capacityForm |> Form.set (Form.fields capacityForm).capacity (Just (toFloat s.capacity)) |> Form.markClean
                      }
                    , Cmd.map DrawerMsg cmd
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        CloseCapacity ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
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

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update capacityForm inner model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            case Remote.toMaybe model.section of
                Just s ->
                    let
                        attempt =
                            Form.submit (Settings.locale context.settings) capacityForm model.form

                        ( key, keys ) =
                            Api.takeKey model.keys
                    in
                    if saving model then
                        ( model, Cmd.none, NoEffect )

                    else
                        ( { model | form = attempt.state, keys = keys }
                        , Cmd.batch
                            [ Cmd.map FormMsg attempt.cmd
                            , attempt.request |> Maybe.map (\r -> put context key s r.values s.status (Saved r.ticket)) |> Maybe.withDefault Cmd.none
                            ]
                        , NoEffect
                        )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) capacityForm model.form

                settled =
                    { model | form = state, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok s ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer
                    in
                    ( { settled | form = Form.markClean state, drawer = drawer, section = Remote.Loaded s, roster = Remote.refresh model.roster }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd, loadRoster context model.id ]
                    , Notice (say "Plasser lagret" "Capacity saved" (Settings.locale context.settings)) s.name
                    )

                Err failure ->
                    ( settled
                    , Cmd.batch
                        [ Cmd.map FormMsg cmd
                        , if failure.status == 409 then
                            load context model.id

                          else
                            Cmd.none
                        ]
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )

        AskDrop opener row ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open opener model.dropDialog
            in
            ( { model | dropDialog = dialog, dropping = Just row }, Cmd.map DropMsg cmd, NoEffect )

        DropMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dropDialog
            in
            ( { model | dropDialog = dialog }, Cmd.map DropMsg cmd, NoEffect )

        CancelDrop ->
            if ConfirmDialog.isBusy model.dropDialog then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.dropDialog
                in
                ( { model | dropDialog = dialog, dropping = Nothing }, Cmd.map DropMsg cmd, NoEffect )

        ConfirmDrop ->
            case model.dropping of
                Just row ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys
                    in
                    ( { model | dropDialog = ConfirmDialog.setBusy model.dropDialog, keys = keys }
                    , Api.request
                        { language = Context.language context.settings
                        , method = "POST"
                        , path = "/api/enrolments/" ++ String.fromInt row.id ++ "/drop"
                        , key = key
                        , body = Just (Encode.object [ ( "version", Encode.int row.version ) ])
                        , decoder = Api.Sections.promotionsDecoder
                        , toMsg = Dropped
                        }
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Dropped result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }

                locale =
                    Settings.locale context.settings

                who =
                    model.dropping |> Maybe.map .name |> Maybe.withDefault ""
            in
            case result of
                Ok promotions ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dropDialog

                        moved =
                            promotions |> List.filter (not << .skipped) |> List.map .name
                    in
                    ( { settled | dropDialog = dialog, dropping = Nothing, section = Remote.refresh model.section, roster = Remote.refresh model.roster }
                    , Cmd.batch [ Cmd.map DropMsg cmd, load context model.id, loadRoster context model.id ]
                    , Notice (say "Meldt av: " "Dropped: " locale ++ who)
                        (if List.isEmpty moved then
                            ""

                         else
                            String.join ", " moved ++ say " flyttet opp fra ventelisten" " moved up from the waiting list" locale
                        )
                    )

                Err failure ->
                    ( { settled | dropDialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dropDialog }
                    , if failure.status == 409 then
                        Cmd.batch [ load context model.id, loadRoster context model.id ]

                      else
                        Cmd.none
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )

        SortMsg inner ->
            let
                ( sortable, cmd ) =
                    Sortable.update inner model.sortable
            in
            case model.roster of
                Remote.Loaded roster ->
                    let
                        reordered =
                            Sortable.reorder Ids.int .id model.sortable sortable roster.waiting
                    in
                    if List.map .id reordered == List.map .id roster.waiting then
                        ( { model | sortable = sortable }, Cmd.map SortMsg cmd, NoEffect )

                    else
                        let
                            ( key, keys ) =
                                Api.takeKey model.keys

                            numbered =
                                List.indexedMap (\i r -> { r | position = Just (i + 1) }) reordered
                        in
                        ( { model | sortable = sortable, keys = keys, orderFailure = Nothing, roster = Remote.Loaded { roster | waiting = numbered } }
                        , Cmd.batch
                            [ Cmd.map SortMsg cmd
                            , Api.request
                                { language = Context.language context.settings
                                , method = "PUT"
                                , path = "/api/sections/" ++ String.fromInt model.id ++ "/waitlist"
                                , key = key
                                , body = Just (Encode.object [ ( "version", Encode.int roster.version ), ( "order", Encode.list (.id >> Encode.int) reordered ) ])
                                , decoder = Api.Sections.rosterDecoder
                                , toMsg = OrderSaved
                                }
                            ]
                        , NoEffect
                        )

                _ ->
                    ( { model | sortable = sortable }, Cmd.map SortMsg cmd, NoEffect )

        OrderSaved result ->
            case result of
                Ok roster ->
                    ( { model | roster = Remote.Loaded roster, keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )

                Err failure ->
                    ( { model | orderFailure = Just failure.message, keys = Api.settleKey result model.keys }
                    , loadRoster context model.id
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )

        StatusEvent event ->
            case Remote.toMaybe model.section |> Maybe.andThen (\s -> targetOf (Settings.locale context.settings) s.status event |> Maybe.map (Tuple.pair s)) of
                Just ( s, status ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys
                    in
                    ( { model | keys = keys, statusFailure = Nothing }, put context key s s.capacity status StatusSaved, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        StatusSaved result ->
            case result of
                Ok s ->
                    ( { model | section = Remote.Loaded s, keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )

                Err failure ->
                    ( { model | statusFailure = Just failure.message, keys = Api.settleKey result model.keys }
                    , load context model.id
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )


{-| The section statuses as a machine; the event names are the buttons.
-}
statusEvents : Locale -> List ( String, String, String )
statusEvents locale =
    let
        cancel =
            say "Avlys gruppen" "Cancel section" locale
    in
    [ ( "planned", "open", say "Åpne gruppen" "Open section" locale )
    , ( "open", "closed", say "Avslutt gruppen" "Close section" locale )
    , ( "planned", "cancelled", cancel )
    , ( "open", "cancelled", cancel )
    ]


targetOf : Locale -> String -> String -> Maybe String
targetOf locale current event =
    statusEvents locale |> List.filter (\( from, _, e ) -> e == event && from == current) |> List.head |> Maybe.map (\( _, to, _ ) -> to)


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "planned" ->
            say "Planlagt" "Planned" locale

        "open" ->
            say "Åpen" "Open" locale

        "closed" ->
            say "Avsluttet" "Closed" locale

        _ ->
            say "Avlyst" "Cancelled" locale


machine : Locale -> Section -> Machine.Machine String String
machine locale s =
    { states = List.map (\st -> { id = st, label = statusName locale st, terminal = st == "closed" || st == "cancelled" }) [ "planned", "open", "closed", "cancelled" ]
    , transitions = List.map (\( from, to, event ) -> { from = from, to = to, event = event, label = event }) (statusEvents locale)
    , current = s.status
    }


fillBar : Settings.Settings -> Locale -> Section -> Html msg
fillBar settings locale s =
    Progress.view
        [ Progress.outOf s.enrolled s.capacity
        , Progress.valueText (String.fromInt s.enrolled ++ " / " ++ String.fromInt s.capacity)
        , Progress.showValue
        , Progress.label (say "Fylt" "Filled" locale)
        , Progress.tone
            (if s.enrolled >= s.capacity then
                Theme.Warning

             else
                Theme.Primary
            )
        , Progress.settings settings
        ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.section
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader
            { title = loaded |> Maybe.map .name |> Maybe.withDefault (say "Undervisningsgruppe" "Section" locale)
            , subtitle = loaded |> Maybe.map (\s -> s.courseCode ++ " " ++ s.courseTitle ++ " · " ++ s.term) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Sections, say "Undervisningsgrupper" "Sections" locale )
            , actions =
                (if Context.can context "enrolment.write" && loaded /= Nothing then
                    [ Button.view
                        [ Button.secondary
                        , Button.icon Icon.edit
                        , Button.id "section-roster-edit"
                        , Button.href (Link.internal (Route.href (Route.SectionRoster model.id)))
                        , Button.settings settings
                        ]
                        (say "Rediger elevliste" "Edit roster" locale)
                    ]

                 else
                    []
                )
                    ++ (if Context.can context "section.write" && loaded /= Nothing then
                            [ Button.view
                                [ Button.secondary
                                , Button.icon Icon.edit
                                , Button.id "section-capacity-edit"
                                , Button.onClick OpenCapacity
                                , Button.settings settings
                                ]
                                (say "Endre plasser" "Change capacity" locale)
                            ]

                        else
                            []
                       )
            , badges = loaded |> Maybe.map (\s -> [ Badge.view [ Badge.tone (Ui.statusTone s.status), Badge.settings settings ] (statusName locale s.status) ]) |> Maybe.withDefault []
            }
            :: RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "section-overview", RemoteView.settings settings ]
                model.section
                (overview context model)
        )


overview : Context -> Model -> Section -> List (Html Msg)
overview context model s =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        count list =
            model.roster |> Remote.toMaybe |> Maybe.map (list >> List.length) |> Maybe.withDefault 0
    in
    [ Card.view [ Card.title (say "Oversikt" "Overview" locale), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ fillBar settings locale s
            , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                [ DescriptionList.html (say "Fag" "Course" locale) (ListKit.link settings (Route.CourseDetail s.courseId) (s.courseCode ++ " " ++ s.courseTitle))
                , DescriptionList.text (say "Termin" "Term" locale) s.term
                , DescriptionList.text (say "Blokk" "Block" locale) s.block
                , DescriptionList.text (say "Klasse" "Group" locale) (orDash s.group)
                , DescriptionList.text (say "Rom" "Room" locale) (orDash s.room)
                , DescriptionList.text (say "Lærere" "Teachers" locale) (orDash (String.join ", " (List.map .name s.teachers)))
                , DescriptionList.text (say "Venteliste" "Waiting" locale) (String.fromInt s.waiting)
                ]
            ]
        ]
    , Card.view [ Card.title (say "Status" "Status" locale), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Machine.view
                (Machine.settings settings
                    :: Machine.id "section-status"
                    :: (if Context.can context "section.write" then
                            [ Machine.onTransition StatusEvent ]

                        else
                            []
                       )
                )
                (machine locale s)
            , case model.statusFailure of
                Just message ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            ]
        ]
    , Tabs.view TabsMsg
        [ Tabs.ariaLabel (say "Undervisningsgruppe" "Section" locale)
        , Tabs.settings settings
        , Tabs.tabs
            [ Tabs.tab RosterTab (say "Elever" "Roster" locale) |> Tabs.withCount (count .enrolled) |> Tabs.withPanel (\() -> rosterPanel context model)
            , Tabs.tab WaitingTab (say "Venteliste" "Waiting list" locale) |> Tabs.withCount (count .waiting) |> Tabs.withPanel (\() -> waitingPanel context model)
            , Tabs.tab MeetingsTab (say "Timer" "Meetings" locale) |> Tabs.withCount (List.length s.meetings) |> Tabs.withPanel (\() -> Page.SectionMeetings.view settings s.meetings)
            , Tabs.tab HistoryTab (say "Historikk" "History" locale) |> Tabs.withPanel (\() -> historyPanel context model)
            ]
        ]
        model.tabs
    ]


orDash : String -> String
orDash value =
    if String.isEmpty value then
        "–"

    else
        value


studentColumns : Settings.Settings -> Locale -> Bool -> List (Table.Column RosterRow Msg)
studentColumns settings locale canDrop =
    [ Table.text (Table.columnId "name")
        (say "Navn" "Name" locale)
        .name
        [ Table.minWidth 200
        , Table.cell
            (\r ->
                Layout.row [ Layout.gap 2 ]
                    [ ListKit.link settings (Route.StudentDetail r.studentId) r.name
                    , if r.medical then
                        Badge.view [ Badge.tone Theme.Danger, Badge.settings settings ] (say "Medisinsk" "Medical" locale)

                      else
                        Html.text ""
                    ]
            )
        ]
    , Table.text (Table.columnId "number") (say "Nummer" "Number" locale) .number [ Table.width 120 ]
    , Table.text (Table.columnId "group") (say "Klasse" "Group" locale) .group [ Table.width 100 ]
    , Table.text (Table.columnId "override") (say "Overstyrt" "Override" locale) (.overrideReason >> orDash) [ Table.minWidth 160, Table.unsortable ]
    ]
        ++ (if canDrop then
                [ Table.text (Table.columnId "drop")
                    (say "Handling" "Action" locale)
                    (\_ -> "")
                    [ Table.width 130
                    , Table.unsortable
                    , Table.cell
                        (\r ->
                            let
                                opener =
                                    "section-drop-" ++ String.fromInt r.id
                            in
                            Button.view
                                [ Button.small
                                , Button.secondary
                                , Button.id opener
                                , Button.onClick (AskDrop opener r)
                                , Button.title (say "Meld av " "Drop " locale ++ r.name)
                                , Button.settings settings
                                ]
                                (say "Meld av" "Drop" locale)
                        )
                    ]
                ]

            else
                []
           )


rosterPanel : Context -> Model -> Html Msg
rosterPanel context model =
    let
        locale =
            Settings.locale context.settings
    in
    Table.view EnrolledMsg
        [ Table.ariaLabel (say "Påmeldte elever" "Enrolled students" locale)
        , Table.settings context.settings
        , Table.columns (studentColumns context.settings locale (Context.can context "enrolment.write"))
        , Table.rowId Ids.int .id
        , Table.remote (Remote.map .enrolled model.roster)
        , Table.emptyState [ EmptyState.title (say "Ingen påmeldte" "Nobody is enrolled" locale) ]
        ]
        model.enrolledTable


waitingPanel : Context -> Model -> Html Msg
waitingPanel context model =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ orderEditor context model
        , Table.view WaitingMsg
            [ Table.ariaLabel (say "Venteliste" "Waiting list" locale)
            , Table.settings context.settings
            , Table.columns
                (Table.int (Table.columnId "position") (say "Plass" "Position" locale) (.position >> Maybe.withDefault 0) [ Table.alignRight, Table.width 100 ]
                    :: studentColumns context.settings locale (Context.can context "enrolment.write")
                )
            , Table.rowId Ids.int .id
            , Table.remote (Remote.map .waiting model.roster)
            , Table.emptyState [ EmptyState.title (say "Ingen venter" "Nobody is waiting" locale) ]
            ]
            model.waitingTable
        ]


{-| The registrar changes the order of the waiting list by dragging or with the move buttons.
-}
orderEditor : Context -> Model -> Html Msg
orderEditor context model =
    let
        locale =
            Settings.locale context.settings
    in
    case model.roster of
        Remote.Loaded roster ->
            if Context.can context "enrolment.write" && List.length roster.waiting > 1 then
                Card.view [ Card.title (say "Endre rekkefølgen" "Change the order" locale), Card.headingLevel 3 ]
                    [ Layout.stack [ Layout.gap 2 ]
                        [ case model.orderFailure of
                            Just message ->
                                Alert.view [ Alert.tone Theme.Danger, Alert.settings context.settings ] message

                            Nothing ->
                                Html.text ""
                        , Sortable.view SortMsg
                            [ Sortable.ariaLabel (say "Rekkefølge på ventelisten" "Waiting list order" locale)
                            , Sortable.moveButtons
                            , Sortable.settings context.settings
                            ]
                            model.sortable
                            (List.map
                                (\r ->
                                    let
                                        label =
                                            String.fromInt (Maybe.withDefault 0 r.position) ++ ". " ++ r.name
                                    in
                                    Sortable.item Ids.int r.id label (Html.text label)
                                )
                                roster.waiting
                            )
                        ]
                    ]

            else
                Html.text ""

        _ ->
            Html.text ""


eventText : Locale -> Event -> String
eventText locale e =
    let
        what =
            case e.kind of
                "enrolled" ->
                    say "meldt på" "enrolled" locale

                "waitlisted" ->
                    say "satt på venteliste" "put on the waiting list" locale

                "promoted" ->
                    say "flyttet opp fra ventelisten" "promoted from the waiting list" locale

                "skipped" ->
                    say "hoppet over på ventelisten" "skipped on the waiting list" locale

                "dropped" ->
                    say "meldt av" "dropped" locale

                "override" ->
                    say "regel overstyrt" "rule overridden" locale

                other ->
                    other
    in
    e.student ++ ": " ++ what


historyPanel : Context -> Model -> Html Msg
historyPanel context model =
    let
        locale =
            Settings.locale context.settings

        toEvent e =
            Timeline.event (String.fromInt e.id) e.at (eventText locale e)
                |> (if String.isEmpty e.note then
                        identity

                    else
                        Timeline.withDescription e.note
                   )
                |> (if String.isEmpty e.actor then
                        identity

                    else
                        Timeline.withAuthor e.actor
                   )
    in
    Timeline.viewRemote
        [ Timeline.settings context.settings
        , Timeline.onRetry Reload
        , Timeline.id "section-history"
        , Timeline.ariaLabel (say "Historikk" "History" locale)
        , Timeline.emptyTitle (say "Ingen hendelser" "No events" locale)
        ]
        (Remote.map (.events >> List.map toEvent) model.roster)


{-| "Dropping Ada frees a place. Next on the waiting list: Jonas Lie."
-}
dropDialog : Context -> Model -> Overlay Msg
dropDialog context model =
    let
        locale =
            Settings.locale context.settings

        waiting =
            model.roster |> Remote.toMaybe |> Maybe.map .waiting |> Maybe.withDefault []

        next =
            waiting |> List.head |> Maybe.map .name

        message =
            case model.dropping of
                Just row ->
                    if row.position /= Nothing then
                        say (row.name ++ " tas av ventelisten.") (row.name ++ " is taken off the waiting list.") locale

                    else
                        case next of
                            Just name ->
                                say ("Å melde av " ++ row.name ++ " frigjør en plass. Neste på ventelisten: " ++ name)
                                    ("Dropping " ++ row.name ++ " frees a place. Next on the waiting list: " ++ name)
                                    locale

                            Nothing ->
                                say ("Å melde av " ++ row.name ++ " frigjør en plass.") ("Dropping " ++ row.name ++ " frees a place.") locale

                Nothing ->
                    ""
    in
    ConfirmDialog.view DropMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message message
        , ConfirmDialog.confirmLabel (say "Meld av" "Drop" locale)
        , ConfirmDialog.onConfirm ConfirmDrop
        , ConfirmDialog.onCancel CancelDrop
        , ConfirmDialog.settings context.settings
        ]
        model.dropDialog
        (say "Melde av eleven?" "Drop the student?" locale)


{-| The capacity drawer, for the shell's overlays.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg capacityForm model.form

        busy =
            saving model
    in
    [ dropDialog context model
    , Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseCapacity
        , Drawer.busy busy
        , Drawer.settings settings
        ]
        model.drawer
        (say "Endre plasser" "Change capacity" locale)
        [ FormLayout.view
            [ FormLayout.id "section-capacity-form", FormLayout.onSubmit Save, FormLayout.saving busy, FormLayout.settings settings ]
            [ FormLayout.requiredNote [ FormLayout.settings settings ]
            , Form.summary bound
            , Alert.view [ Alert.tone Theme.Info, Alert.settings settings ]
                (say "Flere plasser melder på de første på ventelisten." "More places enrol the first students on the waiting list." locale)
            , Form.numberInput bound (Form.fields capacityForm).capacity [ NumberInput.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "section-cancel", Button.onClick CloseCapacity, Button.settings settings ] (Copy.cancel locale)
                , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.id "section-save", Button.settings settings ] (say "Lagre" "Save" locale)
                ]
            ]
        ]
    ]
