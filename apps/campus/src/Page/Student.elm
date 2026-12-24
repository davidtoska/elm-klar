module Page.Student exposing (Model, Msg, init, overlays, update, view)

{-| One student: header, medical marker and tabs; a limited view has no contact data or notes.
-}

import Api
import Api.People exposing (GuardianRef, Student)
import Api.Sections exposing (Consequences, StudentEnrolment)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Html.Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.FeesTab as FeesTab
import Page.GuardianColumns as GuardianColumns
import Page.MessagesTab as MessagesTab
import Page.StudentAttendance as Attendance
import Page.StudentGrades as Grades
import Page.StudentNotes as Notes
import Page.StudentParts exposing (address, dash, history, identityItems, notesAllowed)
import Route
import Ui exposing (Effect(..))
import WeekPlan


type alias Model =
    { id : Int
    , student : Remote Student
    , medical : Popover.State
    , guardians : Table.State Int
    , tabs : Tabs.State Tab
    , enrolments : Remote (List StudentEnrolment)
    , enrolmentTable : Table.State Int
    , dialog : ConfirmDialog.State
    , pending : Maybe Action
    , target : Select.State Int
    , reason : String
    , consequences : Remote Consequences
    , keys : Api.Keys
    , week : WeekPlan.Model
    , attendance : Attendance.Model
    , grades : Grades.Model
    , messages : MessagesTab.Model
    , fees : FeesTab.Model
    , notes : Notes.Model
    }


type Tab
    = OverviewTab
    | EnrolmentTab
    | AttendanceTab
    | GradesTab
    | MessagesPanel
    | FeesPanel
    | NotesTab
    | HistoryTab


{-| What the one confirm dialog is asked for.
-}
type Action
    = DropAction StudentEnrolment
    | MoveAction StudentEnrolment
    | WithdrawAction


type Msg
    = Got (Result Api.Failure Student)
    | Reload
    | MedicalMsg Popover.Msg
    | GuardiansMsg Table.Msg
    | TabsMsg (Tabs.Msg Tab)
    | GotEnrolments (Result Api.Failure (List StudentEnrolment))
    | EnrolmentsMsg Table.Msg
    | Ask String Action
    | DialogMsg ConfirmDialog.Msg
    | TargetMsg (Select.Msg Int)
    | ReasonInput String
    | GotConsequences (Result Api.Failure Consequences)
    | Confirm
    | Cancel
    | Done (Result Api.Failure ())
    | WeekMsg WeekPlan.Msg
    | AttendanceMsg Attendance.Msg
    | GradesMsg Grades.Msg
    | MessagesMsg MessagesTab.Msg
    | FeesMsg FeesTab.Msg
    | NotesMsg Notes.Msg


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    let
        ( week, weekCmd ) =
            WeekPlan.setToday context ("student=" ++ String.fromInt id) (WeekPlan.init "student-week")
    in
    ( { id = id
      , student = Remote.Loading
      , medical = Popover.init "student-medical"
      , guardians = Table.init "student-guardians"
      , tabs = Tabs.init "student-tabs" OverviewTab
      , enrolments = Remote.Loading
      , enrolmentTable = Table.init "student-enrolments"
      , dialog = ConfirmDialog.init "student-action-dialog"
      , pending = Nothing
      , target = Select.init "student-move-target"
      , reason = ""
      , consequences = Remote.Loading
      , keys = Api.initKeys nonce
      , week = week
      , attendance = Attendance.init context id
      , grades = Grades.init id
      , messages = MessagesTab.init ("/api/students/" ++ String.fromInt id ++ "/messages") "student-messages"
      , fees = FeesTab.init FeesTab.Student ("/api/students/" ++ String.fromInt id ++ "/invoices") "student-fees"
      , notes = Notes.init nonce id
      }
    , Cmd.batch [ load context id, loadEnrolments context id, Cmd.map WeekMsg weekCmd ]
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/students/" ++ String.fromInt id) Api.People.studentDecoder Got


loadEnrolments : Context -> Int -> Cmd Msg
loadEnrolments context id =
    Ui.get context.settings ("/api/students/" ++ String.fromInt id ++ "/enrolments") Api.Sections.studentEnrolmentsDecoder GotEnrolments


today : Context -> String
today context =
    Settings.today context.settings |> Maybe.map Date.toIso |> Maybe.withDefault ""


send : Context -> String -> String -> String -> Encode.Value -> Decode.Decoder a -> (Result Api.Failure a -> Msg) -> Cmd Msg
send context key method path body decoder toMsg =
    Api.request
        { language = Context.language context.settings
        , method = method
        , path = path
        , key = key
        , body = Just body
        , decoder = decoder
        , toMsg = toMsg
        }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        WeekMsg inner ->
            let
                out =
                    WeekPlan.update context inner model.week
            in
            ( { model | week = out.model }
            , Cmd.map WeekMsg out.cmd
            , case out.opened of
                Just lesson ->
                    GoTo (Route.href (Route.SectionDetail lesson.sectionId))

                Nothing ->
                    out.effect
            )

        Got result ->
            let
                ( student, effect ) =
                    Ui.settle model.student result
            in
            ( { model | student = student }
            , Remote.toMaybe student |> Maybe.map (\loaded -> Cmd.map NotesMsg (Notes.loadIf (notesAllowed context loaded) context model.notes)) |> Maybe.withDefault Cmd.none
            , effect
            )

        Reload ->
            ( { model | student = Remote.refresh model.student, enrolments = Remote.refresh model.enrolments }
            , Cmd.batch [ load context model.id, loadEnrolments context model.id ]
            , NoEffect
            )

        MedicalMsg inner ->
            let
                ( medical, cmd ) =
                    Popover.update inner model.medical
            in
            ( { model | medical = medical }, Cmd.map MedicalMsg cmd, NoEffect )

        GuardiansMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.guardians
            in
            ( { model | guardians = table }, Cmd.map GuardiansMsg cmd, NoEffect )

        AttendanceMsg inner ->
            let
                ( attendance, cmd, effect ) =
                    Attendance.update context inner model.attendance
            in
            ( { model | attendance = attendance }, Cmd.map AttendanceMsg cmd, effect )

        GradesMsg inner ->
            Grades.update context inner model.grades |> (\( grades, cmd, effect ) -> ( { model | grades = grades }, Cmd.map GradesMsg cmd, effect ))

        FeesMsg inner ->
            FeesTab.update context inner model.fees |> (\( fees, cmd, effect ) -> ( { model | fees = fees }, Cmd.map FeesMsg cmd, effect ))

        MessagesMsg inner ->
            MessagesTab.update context inner model.messages |> (\( messages, cmd, effect ) -> ( { model | messages = messages }, Cmd.map MessagesMsg cmd, effect ))

        NotesMsg inner ->
            Notes.update context inner model.notes |> (\( notes, cmd, effect ) -> ( { model | notes = notes }, Cmd.map NotesMsg cmd, effect ))

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                -- a tab asks for its rows when it is opened
                open tab activate inside =
                    if Tabs.active tabs == tab then
                        activate context inside

                    else
                        ( inside, Cmd.none )

                ( messages, messagesAsked ) =
                    open MessagesPanel MessagesTab.activate model.messages

                ( attendance, asked ) =
                    open AttendanceTab Attendance.activate model.attendance

                ( grades, gradesAsked ) =
                    open GradesTab Grades.activate model.grades

                ( fees, feesAsked ) =
                    open FeesPanel FeesTab.activate model.fees
            in
            ( { model | tabs = tabs, attendance = attendance, grades = grades, messages = messages, fees = fees }, Cmd.batch [ Cmd.map FeesMsg feesAsked, Cmd.map TabsMsg cmd, Cmd.map AttendanceMsg asked, Cmd.map GradesMsg gradesAsked, Cmd.map MessagesMsg messagesAsked ], NoEffect )

        GotEnrolments result ->
            let
                ( enrolments, effect ) =
                    Ui.settle model.enrolments result
            in
            ( { model | enrolments = enrolments }, Cmd.none, effect )

        EnrolmentsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.enrolmentTable
            in
            ( { model | enrolmentTable = table }, Cmd.map EnrolmentsMsg cmd, NoEffect )

        TargetMsg inner ->
            let
                ( target, cmd ) =
                    Select.update inner model.target
            in
            ( { model | target = target }, Cmd.map TargetMsg cmd, NoEffect )

        ReasonInput text ->
            ( { model | reason = text }, Cmd.none, NoEffect )

        Ask opener action ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open opener model.dialog

                asked =
                    { model | dialog = dialog, pending = Just action, reason = "", target = Select.clear model.target, consequences = Remote.Loading }
            in
            case action of
                WithdrawAction ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys
                    in
                    ( { asked | keys = keys }
                    , Cmd.batch
                        [ Cmd.map DialogMsg cmd
                        , send context key "POST" ("/api/students/" ++ String.fromInt model.id ++ "/withdraw/preview") (Encode.object [ ( "date", Encode.string (today context) ), ( "reason", Encode.string "" ) ]) Api.Sections.consequencesDecoder GotConsequences
                        ]
                    , NoEffect
                    )

                _ ->
                    ( asked, Cmd.map DialogMsg cmd, NoEffect )

        GotConsequences result ->
            let
                ( consequences, effect ) =
                    Ui.settle model.consequences result
            in
            ( { model | consequences = consequences, keys = Api.settleKey result model.keys }, Cmd.none, effect )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.dialog
                in
                ( { model | dialog = dialog, pending = Nothing }, Cmd.map DialogMsg cmd, NoEffect )

        Confirm ->
            let
                ( key, keys ) =
                    Api.takeKey model.keys

                busy =
                    { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }

                enrolmentPath e suffix =
                    "/api/enrolments/" ++ String.fromInt e.id ++ suffix
            in
            case model.pending of
                Just (DropAction e) ->
                    ( busy, send context key "POST" (enrolmentPath e "/drop") (Encode.object [ ( "version", Encode.int e.version ) ]) (Decode.succeed ()) Done, NoEffect )

                Just (MoveAction e) ->
                    case Select.value model.target of
                        Just sectionId ->
                            ( busy
                            , send context key "POST" (enrolmentPath e "/move") (Encode.object [ ( "version", Encode.int e.version ), ( "sectionId", Encode.int sectionId ) ]) (Decode.succeed ()) Done
                            , NoEffect
                            )

                        Nothing ->
                            ( model, Cmd.none, NoEffect )

                Just WithdrawAction ->
                    if String.isEmpty (String.trim model.reason) then
                        ( model, Cmd.none, NoEffect )

                    else
                        ( busy
                        , send context key "POST" ("/api/students/" ++ String.fromInt model.id ++ "/withdraw") (Encode.object [ ( "date", Encode.string (today context) ), ( "reason", Encode.string (String.trim model.reason) ) ]) (Decode.succeed ()) Done
                        , NoEffect
                        )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Done result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok () ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog
                    in
                    ( { settled | dialog = dialog, pending = Nothing, student = Remote.refresh model.student, enrolments = Remote.refresh model.enrolments }
                    , Cmd.batch [ Cmd.map DialogMsg cmd, load context model.id, loadEnrolments context model.id ]
                    , Notice (say "Lagret" "Saved" (Settings.locale context.settings)) ""
                    )

                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog }
                    , if failure.status == 409 then
                        Cmd.batch [ load context model.id, loadEnrolments context model.id ]

                      else
                        Cmd.none
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.student
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = Copy.student locale
            , subtitle =
                loaded
                    |> Maybe.map (\s -> s.firstName ++ " " ++ s.lastName)
                    |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Students, Copy.students locale )
            , actions =
                if Context.can context "student.write" then
                    [ Button.view
                        [ Button.secondary
                        , Button.icon Icon.edit
                        , Button.href (Link.internal (Route.href (Route.StudentEdit model.id)))
                        , Button.id "student-edit"
                        , Button.settings settings
                        ]
                        (Locale.pick locale { nb = "Rediger", en = "Edit" })
                    ]
                        ++ (case loaded of
                                Just s ->
                                    if s.status == "active" || s.status == "leave" then
                                        [ Button.view
                                            [ Button.secondary
                                            , Button.id "student-withdraw"
                                            , Button.onClick (Ask "student-withdraw" WithdrawAction)
                                            , Button.settings settings
                                            ]
                                            (say "Meld ut" "Withdraw" locale)
                                        ]

                                    else
                                        []

                                Nothing ->
                                    []
                           )

                else
                    []
            , badges =
                case loaded of
                    Just s ->
                        [ Badge.status (Ui.statusTone s.status) (Copy.statusName locale s.status)
                        , Badge.view [ Badge.settings settings ] (People.yearShort locale s.yearLevel)
                        ]
                            ++ medicalMarker context model s

                    Nothing ->
                        []
            }
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (Copy.student locale)
            , Tabs.settings settings
            , Tabs.tabs
                ([ Tabs.tab OverviewTab (People.overview locale) |> Tabs.withPanel (\() -> overviewPanel context model)
                 , Tabs.tab EnrolmentTab (say "Påmelding" "Enrolment" locale) |> Tabs.withPanel (\() -> enrolmentPanel context model)
                 ]
                    ++ (if Context.can context "fees.read" then
                            [ Tabs.tab FeesPanel (say "Økonomi" "Fees" locale) |> Tabs.withPanel (\() -> Html.map FeesMsg (FeesTab.view context model.fees)) ]

                        else
                            []
                       )
                    ++ (if hasDetail loaded then
                            (if Context.can context "attendance.read" then
                                [ Tabs.tab AttendanceTab (say "Fravær" "Attendance" locale) |> Tabs.withPanel (\() -> Html.map AttendanceMsg (Attendance.view context model.attendance)) ]

                             else
                                []
                            )
                                ++ (if Context.can context "gradebook.read" then
                                        [ Tabs.tab GradesTab (say "Karakterer" "Grades" locale) |> Tabs.withPanel (\() -> Html.map GradesMsg (Grades.view context (Context.can context "reportcard.read" && Maybe.map (notesAllowed context) loaded == Just True) model.grades)) ]

                                    else
                                        []
                                   )
                                ++ (if Context.can context "message.read" then
                                        [ Tabs.tab MessagesPanel (say "Meldinger" "Messages" locale) |> Tabs.withPanel (\() -> Html.map MessagesMsg (MessagesTab.view context model.messages)) ]

                                    else
                                        []
                                   )
                                ++ (if Maybe.map (notesAllowed context) loaded == Just True then
                                        [ Tabs.tab NotesTab (say "Notater" "Notes" locale) |> Tabs.withPanel (\() -> Html.map NotesMsg (Notes.view context model.notes)) ]

                                    else
                                        []
                                   )
                                ++ [ Tabs.tab HistoryTab (People.history locale) |> Tabs.withPanel (\() -> history context model.student) ]

                        else
                            []
                       )
                )
            ]
            model.tabs
        ]


enrolmentPanel : Context -> Model -> Html Msg
enrolmentPanel context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        canWrite =
            Context.can context "enrolment.write"

        open e =
            e.termStatus /= "closed" && (e.status == "enrolled" || e.status == "waitlisted")

        statusText e =
            case e.status of
                "enrolled" ->
                    say "Påmeldt" "Enrolled" locale

                "waitlisted" ->
                    say "Venteliste " "Waiting list " locale ++ String.fromInt e.position

                "completed" ->
                    say "Fullført" "Completed" locale

                _ ->
                    say "Meldt av" "Dropped" locale

        actions e =
            if canWrite && open e then
                Layout.row [ Layout.gap 2 ]
                    ([ Button.view
                        [ Button.small
                        , Button.secondary
                        , Button.id ("student-drop-" ++ String.fromInt e.id)
                        , Button.onClick (Ask ("student-drop-" ++ String.fromInt e.id) (DropAction e))
                        , Button.title (say "Meld av " "Drop " locale ++ e.section)
                        , Button.settings settings
                        ]
                        (say "Meld av" "Drop" locale)
                     ]
                        ++ (if List.isEmpty e.alternatives then
                                []

                            else
                                [ Button.view
                                    [ Button.small
                                    , Button.secondary
                                    , Button.id ("student-move-" ++ String.fromInt e.id)
                                    , Button.onClick (Ask ("student-move-" ++ String.fromInt e.id) (MoveAction e))
                                    , Button.title (say "Bytt gruppe for " "Change section of " locale ++ e.section)
                                    , Button.settings settings
                                    ]
                                    (say "Bytt gruppe" "Change section" locale)
                                ]
                           )
                    )

            else
                Html.text ""
    in
    Table.view EnrolmentsMsg
        [ Table.ariaLabel (say "Påmeldinger" "Enrolments" locale)
        , Table.settings settings
        , Table.columns
            [ Table.text (Table.columnId "term") (say "Termin" "Term" locale) .term [ Table.minWidth 140 ]
            , Table.text (Table.columnId "section")
                (say "Gruppe" "Section" locale)
                .section
                [ Table.minWidth 160, Table.cell (\e -> Html.a [ Html.Attributes.href (Route.href (Route.SectionDetail e.sectionId)) ] [ Html.text e.section ]) ]
            , Table.text (Table.columnId "block") (say "Blokk" "Block" locale) .block [ Table.width 90 ]
            , Table.text (Table.columnId "status") (say "Status" "Status" locale) statusText [ Table.minWidth 140 ]
            , Table.text (Table.columnId "mark") (say "Karakter" "Mark" locale) (\e -> dash e.finalMark) [ Table.width 100 ]
            , Table.text (Table.columnId "actions") (say "Handling" "Action" locale) (\_ -> "") [ Table.minWidth 240, Table.unsortable, Table.cell actions ]
            ]
        , Table.rowId Ids.int .id
        , Table.remote model.enrolments
        , Table.emptyState [ EmptyState.title (say "Ingen påmeldinger" "No enrolments" locale) ]
        ]
        model.enrolmentTable


{-| The one confirm dialog: drop, change section (with the alternatives and their free places) or withdraw
(with the consequences the server lists).
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        common =
            [ ConfirmDialog.tone Theme.Warning, ConfirmDialog.onCancel Cancel, ConfirmDialog.settings settings ]

        name =
            model.student |> Remote.toMaybe |> Maybe.map (\s -> s.firstName ++ " " ++ s.lastName) |> Maybe.withDefault ""
    in
    [ case model.pending of
        Just (DropAction e) ->
            ConfirmDialog.view DialogMsg
                (common
                    ++ [ ConfirmDialog.message (say ("Meld " ++ name ++ " av " ++ e.section ++ "?") ("Drop " ++ name ++ " from " ++ e.section ++ "?") locale)
                       , ConfirmDialog.confirmLabel (say "Meld av" "Drop" locale)
                       , ConfirmDialog.onConfirm Confirm
                       ]
                )
                model.dialog
                (say "Melde av eleven?" "Drop the student?" locale)

        Just (MoveAction e) ->
            ConfirmDialog.view DialogMsg
                (common
                    ++ [ ConfirmDialog.message (say ("Flytt " ++ name ++ " fra " ++ e.section ++ ".") ("Move " ++ name ++ " out of " ++ e.section ++ ".") locale)
                       , ConfirmDialog.body
                            [ Select.view TargetMsg
                                [ Select.label (say "Ny gruppe" "New section" locale)
                                , Select.options
                                    (List.map
                                        (\a ->
                                            Select.option a.sectionId a.name
                                                |> Select.withDescription (say "Blokk " "Block " locale ++ a.block ++ " · " ++ String.fromInt (a.capacity - a.enrolled) ++ " " ++ say "ledige plasser" "free places" locale)
                                        )
                                        e.alternatives
                                    )
                                , Select.settings settings
                                ]
                                model.target
                            ]
                       , ConfirmDialog.confirmLabel (say "Bytt gruppe" "Change section" locale)
                       , ConfirmDialog.confirmDisabled (Select.value model.target == Nothing)
                       , ConfirmDialog.onConfirm Confirm
                       ]
                )
                model.dialog
                (say "Bytte gruppe?" "Change section?" locale)

        Just WithdrawAction ->
            ConfirmDialog.view DialogMsg
                (common
                    ++ [ ConfirmDialog.message (say ("Melde ut " ++ name ++ " fra " ++ today context ++ "?") ("Withdraw " ++ name ++ " from " ++ today context ++ "?") locale)
                       , ConfirmDialog.consequences (model.consequences |> Remote.toMaybe |> Maybe.map .consequences |> Maybe.withDefault [])
                       , ConfirmDialog.body
                            [ TextInput.view
                                [ TextInput.id "student-withdraw-reason"
                                , TextInput.label (say "Grunn" "Reason" locale)
                                , TextInput.required
                                , TextInput.value model.reason
                                , TextInput.onInput ReasonInput
                                , TextInput.settings settings
                                ]
                            ]
                       , ConfirmDialog.confirmLabel (say "Meld ut" "Withdraw" locale)
                       , ConfirmDialog.confirmDisabled (String.isEmpty (String.trim model.reason) || Remote.toMaybe model.consequences == Nothing)
                       , ConfirmDialog.onConfirm Confirm
                       ]
                )
                model.dialog
                (say "Melde ut eleven?" "Withdraw the student?" locale)

        Nothing ->
            ConfirmDialog.view DialogMsg common model.dialog ""
    ]


hasDetail : Maybe Student -> Bool
hasDetail loaded =
    case Maybe.andThen .detail loaded of
        Just _ ->
            True

        Nothing ->
            False


overviewPanel : Context -> Model -> Html Msg
overviewPanel context model =
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view
            [ RemoteView.onRetry Reload
            , RemoteView.id "student-overview"
            , RemoteView.settings context.settings
            ]
            model.student
            (overview context model)
        )


{-| The "Medical note" marker on the name: only when the server sent a note (a teacher of the
student, the registrar and the administrator) and it is not empty.
-}
medicalMarker : Context -> Model -> Student -> List (Html Msg)
medicalMarker context model student =
    case student.detail |> Maybe.andThen .medicalNote of
        Just note ->
            if String.isEmpty note then
                []

            else
                [ Popover.view MedicalMsg
                    [ Popover.icon Icon.info
                    , Popover.title (People.medicalNote (Settings.locale context.settings))
                    , Popover.closeButton
                    , Popover.trigger [ Button.small, Button.secondary ]
                    , Popover.settings context.settings
                    ]
                    model.medical
                    (People.medicalMarker (Settings.locale context.settings))
                    [ Text.paragraph note ]
                ]

        Nothing ->
            []


overview : Context -> Model -> Student -> List (Html Msg)
overview context model student =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case student.detail of
        Nothing ->
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (People.limitedNote locale)
            , Card.view [ Card.title (People.overview locale), Card.headingLevel 2 ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                    (identityItems settings student)
                ]
            ]

        Just detail ->
            [ Card.view [ Card.title (People.overview locale), Card.headingLevel 2 ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                    (identityItems settings student
                        ++ [ DescriptionList.text (People.dateOfBirth locale) (Ui.date settings detail.dateOfBirth)
                           , DescriptionList.text (People.enrolledOn locale) (Ui.date settings detail.enrolledOn)
                           , DescriptionList.maybe (People.leftOn locale) (Maybe.map (Ui.date settings) detail.leftOn)
                           , DescriptionList.text (People.email locale) (dash detail.email)
                           , DescriptionList.text (People.phone locale) (dash detail.phone)
                           , DescriptionList.text (People.postal locale) (address detail)
                           , DescriptionList.text (People.notes locale) (dash detail.notes)
                           ]
                    )
                ]
            , Card.view [ Card.title (Copy.guardians locale), Card.headingLevel 2 ]
                [ Table.view GuardiansMsg
                    [ Table.ariaLabel (Copy.guardians locale)
                    , Table.settings settings
                    , Table.columns (GuardianColumns.columns locale)
                    , Table.rowId Ids.int .id
                    , Table.remote (Remote.Loaded detail.guardians)
                    ]
                    model.guardians
                ]
            , Card.view [ Card.title (Locale.pick locale { nb = "Timeplan denne uken", en = "Timetable this week" }), Card.headingLevel 2 ]
                [ Html.map WeekMsg
                    (WeekPlan.view context
                        { label = Locale.pick locale { nb = "Timeplan for uken, ", en = "Timetable of the week, " } ++ student.firstName ++ " " ++ student.lastName
                        , controls = True
                        }
                        model.week
                    )
                ]
            ]
