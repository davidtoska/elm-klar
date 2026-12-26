module Page.StaffMember exposing (Model, Msg, init, overlays, update, view)

{-| Screen 7, one member of staff: the overview, the sections they teach this term and the
homeroom groups, and the edit in a `Drawer` (the pattern of `Page.Guardian`: one `Form.State`
refilled each time the drawer opens, one request per save, the server's messages on their fields).
-}

import Api
import Api.Catalogue exposing (Department, Staff, StaffSection)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as Conflict
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.StaffSpec as Spec
import Route
import Ui exposing (Effect(..))
import WeekPlan


type alias Model =
    { id : Int
    , person : Remote Staff
    , sections : Table.State Int
    , departments : Remote (List Department)
    , drawer : Drawer.State
    , form : Form.State ()
    , base : Maybe Staff
    , latest : Remote Staff
    , conflict : Conflict.State
    , keys : Api.Keys
    , week : WeekPlan.Model
    }


type Msg
    = Got (Result Api.Failure Staff)
    | GotDepartments (Result Api.Failure (List Department))
    | RetryDepartments
    | Reload
    | SectionsMsg Table.Msg
    | OpenEdit
    | CloseEdit
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Staff)
    | GotLatest (Result Api.Failure Staff)
    | ConflictMsg Conflict.Msg
    | Merged (List ( String, Maybe String ))
    | WeekMsg WeekPlan.Msg


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    let
        ( week, weekCmd ) =
            WeekPlan.setToday context ("teacher=" ++ String.fromInt id) (WeekPlan.init "staff-week")
    in
    ( { id = id
      , person = Remote.Loading
      , sections = Table.init "staff-sections"
      , departments = Remote.Loading
      , drawer = Drawer.init "staff-drawer"
      , form = Form.init Spec.form |> Form.markClean
      , base = Nothing
      , latest = Remote.NotAsked
      , conflict = Conflict.init "staff-conflict"
      , keys = Api.initKeys nonce
      , week = week
      }
    , Cmd.batch
        [ Cmd.map WeekMsg weekCmd
        , load context id
        , loadDepartments context
        ]
    )


loadDepartments : Context -> Cmd Msg
loadDepartments context =
    Ui.get context.settings "/api/departments" Api.Catalogue.departmentsDecoder GotDepartments


load : Context -> Int -> Cmd Msg
load context id =
    loadWith context id Got


loadWith : Context -> Int -> (Result Api.Failure Staff -> Msg) -> Cmd Msg
loadWith context id toMsg =
    Ui.get context.settings ("/api/staff/" ++ String.fromInt id) Api.Catalogue.staffDecoder toMsg


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( person, effect ) =
                    Ui.settle model.person result
            in
            ( { model | person = person }, Cmd.none, effect )

        GotDepartments result ->
            let
                ( departments, effect ) =
                    Ui.settle model.departments result
            in
            ( { model | departments = departments }, Cmd.none, effect )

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

        Reload ->
            ( { model | person = Remote.refresh model.person, departments = Remote.refresh model.departments }
            , Cmd.batch [ load context model.id, loadDepartments context ]
            , NoEffect
            )

        RetryDepartments ->
            ( { model | departments = Remote.refresh model.departments }, loadDepartments context, NoEffect )

        SectionsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.sections
            in
            ( { model | sections = table }, Cmd.map SectionsMsg cmd, NoEffect )

        OpenEdit ->
            case Remote.toMaybe model.person of
                Just s ->
                    let
                        ( drawer, cmd ) =
                            Drawer.open "staff-edit" (Drawer.setInitialFocus [ "staff-firstname" ] model.drawer)
                    in
                    ( { model
                        | drawer = drawer
                        , form = Form.init Spec.form |> Spec.fill s |> Form.markClean
                        , base = Just s
                        , latest = Remote.NotAsked
                        , conflict = Conflict.reset model.conflict
                      }
                    , Cmd.map DrawerMsg cmd
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        CloseEdit ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( drawer, cmd ) =
                        Drawer.close model.drawer
                in
                ( { model | drawer = drawer, latest = Remote.NotAsked }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.form inner model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) Spec.form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                version =
                    case model.base of
                        Just b ->
                            b.version

                        Nothing ->
                            Remote.toMaybe model.person |> Maybe.map .version |> Maybe.withDefault 0

                send r =
                    Api.request
                        { language = Context.language context.settings
                        , method = "PUT"
                        , path = "/api/staff/" ++ String.fromInt model.id
                        , key = key
                        , body = Just (Spec.encode version r.values)
                        , decoder = Api.Catalogue.staffDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) Spec.form model.form

                settled =
                    { model | form = state, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok s ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer
                    in
                    ( { settled
                        | form = Form.markClean state
                        , person = Remote.Loaded s
                        , base = Just s
                        , latest = Remote.NotAsked
                        , conflict = Conflict.reset model.conflict
                        , drawer = drawer
                      }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd ]
                    , Notice (text (Settings.locale context.settings) "Den ansatte er lagret" "Staff member saved") (s.firstName ++ " " ++ s.lastName)
                    )

                Err failure ->
                    if failure.status == 409 then
                        ( { settled | latest = Remote.refresh model.latest, conflict = Conflict.reset model.conflict }
                        , Cmd.batch [ Cmd.map FormMsg cmd, loadWith context model.id GotLatest ]
                        , NoEffect
                        )

                    else
                        ( settled
                        , Cmd.map FormMsg cmd
                        , if failure.status == 401 then
                            Unauthorized

                          else
                            NoEffect
                        )

        GotLatest result ->
            let
                ( latest, effect ) =
                    Ui.settle model.latest result
            in
            ( { model | latest = latest }, Cmd.none, effect )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    Conflict.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, NoEffect )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    -- the merged draft is saved at once, against the version that was just read
                    update context
                        Save
                        { model
                            | form = List.foldl (merge (Settings.locale context.settings) (Remote.withDefault [] model.departments)) model.form choices
                            , base = Just theirs
                            , latest = Remote.NotAsked
                            , conflict = Conflict.reset model.conflict
                        }

                Nothing ->
                    ( model, Cmd.none, NoEffect )


yesNo : Locale -> Bool -> String
yesNo locale on =
    if on then
        text locale "Ja" "Yes"

    else
        text locale "Nei" "No"


compared : Locale -> List Department -> List ( String, String, Spec.Values -> String )
compared locale departments =
    let
        department id =
            id
                |> Maybe.andThen (\n -> departments |> List.filter (\d -> d.id == n) |> List.head)
                |> Maybe.map .name
                |> Maybe.withDefault ""

        plain pick =
            pick >> Maybe.withDefault ""
    in
    [ ( "number", text locale "Ansattnummer" "Staff number", .number )
    , ( "firstName", text locale "Fornavn" "First name", .firstName )
    , ( "lastName", text locale "Etternavn" "Last name", .lastName )
    , ( "kind", text locale "Rolle" "Role", .kind >> kindName locale )
    , ( "department", text locale "Avdeling" "Department", .departmentId >> department )
    , ( "email", text locale "E-post" "Email", plain .email )
    , ( "phone", text locale "Telefon" "Phone", plain .phone )
    , ( "maxWeeklyLessons", text locale "Maks timer per uke" "Max lessons per week", .maxWeeklyLessons >> String.fromInt )
    , ( "active", text locale "Aktiv" "Active", .active >> yesNo locale )
    ]


merge : Locale -> List Department -> ( String, Maybe String ) -> Form.State () -> Form.State ()
merge locale departments ( id, value ) state =
    let
        v =
            Maybe.withDefault "" value

        f =
            Spec.fields
    in
    case id of
        "number" ->
            Form.set f.number v state

        "firstName" ->
            Form.set f.firstName v state

        "lastName" ->
            Form.set f.lastName v state

        "kind" ->
            Form.set f.kind
                (Just
                    (if v == kindName locale "teacher" then
                        "teacher"

                     else
                        "office"
                    )
                )
                state

        "department" ->
            Form.set f.department (departments |> List.filter (\d -> d.name == v) |> List.head |> Maybe.map .id) state

        "email" ->
            Form.set f.email v state

        "phone" ->
            Form.set f.phone v state

        "maxWeeklyLessons" ->
            Form.set f.maxWeeklyLessons (String.toInt v) state

        "active" ->
            Form.set f.active (v == yesNo locale True) state

        _ ->
            state


conflictFields : Locale -> Model -> Staff -> List (Conflict.Field String)
conflictFields locale model theirs =
    case ( model.base, Result.toMaybe (Form.toValues locale Spec.form model.form) ) of
        ( Just base, Just yours ) ->
            List.map
                (\( id, label, get ) ->
                    Conflict.field id
                        label
                        { base = Just (get (Spec.fromStaff base))
                        , yours = Just (get yours)
                        , theirs = Just (get (Spec.fromStaff theirs))
                        }
                )
                (compared locale (Remote.withDefault [] model.departments))

        _ ->
            []


viewConflict : Context -> Model -> Html Msg
viewConflict context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        title =
            text locale "Den ansatte er endret av noen andre" "Someone else changed this staff member"
    in
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.title title, Alert.settings settings ]
                    (text locale "Utkastet ditt er beholdt. Velg verdi for hvert felt dere begge har endret, og bruk valget." "Your draft is kept. Choose a value for each field you both changed, then apply.")
                , Conflict.view ConflictMsg
                    [ Conflict.onApply Merged, Conflict.settings settings ]
                    { label = title
                    , ids = Ids.string
                    , fields = Remote.map (conflictFields locale model) model.latest
                    }
                    model.conflict
                ]


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "teacher" ->
            text locale "Lærer" "Teacher"

        _ ->
            text locale "Kontor" "Office"


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.person
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader
            { title = text locale "Ansatt" "Staff member"
            , subtitle = loaded |> Maybe.map (\s -> s.firstName ++ " " ++ s.lastName) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.StaffList, text locale "Ansatte" "Staff" )
            , actions =
                if Context.can context "staff.write" && loaded /= Nothing then
                    [ Button.view
                        [ Button.secondary
                        , Button.icon Icon.edit
                        , Button.id "staff-edit"
                        , Button.onClick OpenEdit
                        , Button.settings settings
                        ]
                        (text locale "Rediger" "Edit")
                    ]

                else
                    []
            , badges = []
            }
            :: RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "staff-overview", RemoteView.settings settings ]
                model.person
                (overview context model)
        )


overview : Context -> Model -> Staff -> List (Html Msg)
overview context model s =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        dash value =
            if String.isEmpty value then
                "–"

            else
                value
    in
    [ Card.view [ Card.title (text locale "Oversikt" "Overview"), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (text locale "Navn" "Name") (s.firstName ++ " " ++ s.lastName)
            , DescriptionList.text (text locale "Nummer" "Number") s.number
            , DescriptionList.text (text locale "Rolle" "Role") (kindName locale s.kind)
            , DescriptionList.text (text locale "Avdeling" "Department") (dash s.department)
            , DescriptionList.text (text locale "E-post" "Email") (dash s.email)
            , DescriptionList.text (text locale "Telefon" "Phone") (dash s.phone)
            , DescriptionList.text (text locale "Maks timer per uke" "Max lessons per week") (String.fromInt s.maxWeeklyLessons)
            , DescriptionList.text (text locale "Undervisningsgrupper denne terminen" "Sections this term") (String.fromInt (List.length s.sections))
            , DescriptionList.text (text locale "Kontaktlærer for" "Homeroom teacher of") (dash (String.join ", " s.homeroomGroups))
            ]
        ]
    , Card.view [ Card.title (text locale "Grupper denne terminen" "Sections this term"), Card.headingLevel 2 ]
        [ Table.view SectionsMsg
            [ Table.ariaLabel (text locale "Grupper" "Sections")
            , Table.settings settings
            , Table.columns (sectionColumns locale)
            , Table.rowId Ids.int .id
            , Table.remote (Remote.Loaded s.sections)
            , Table.emptyState [ EmptyState.title (text locale "Ingen grupper" "No sections") ]
            ]
            model.sections
        ]
    ]
        ++ (if s.kind == "teacher" then
                [ Card.view [ Card.title (text locale "Timeplan denne uken" "Timetable this week"), Card.headingLevel 2 ]
                    [ Html.map WeekMsg
                        (WeekPlan.view context
                            { label = text locale "Timeplan for uken, " "Timetable of the week, " ++ s.firstName ++ " " ++ s.lastName
                            , controls = True
                            }
                            model.week
                        )
                    ]
                ]

            else
                []
           )


sectionColumns : Locale -> List (Table.Column StaffSection Msg)
sectionColumns locale =
    [ Table.text (Table.columnId "name") (text locale "Gruppe" "Section") .name [ Table.minWidth 160 ]
    , Table.text (Table.columnId "course") (text locale "Fag" "Course") .course [ Table.width 130 ]
    , Table.text (Table.columnId "block") (text locale "Blokk" "Block") .block [ Table.width 90 ]
    , Table.text (Table.columnId "role") (text locale "Rolle" "Role") (.role >> teachingRole locale) [ Table.width 130 ]
    , Table.int (Table.columnId "enrolled") (text locale "Påmeldt" "Enrolled") .enrolled [ Table.alignRight, Table.width 110 ]
    ]


{-| What the teacher is for the section: the one who answers for it, or a co-teacher.
-}
teachingRole : Locale -> String -> String
teachingRole locale role =
    if role == "primary" then
        text locale "Hovedlærer" "Main teacher"

    else
        text locale "Medlærer" "Co-teacher"


{-| The edit drawer, for the shell's overlays.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseEdit
        , Drawer.busy (saving model)
        , Drawer.large
        , Drawer.settings settings
        ]
        model.drawer
        (text locale "Rediger ansatt" "Edit staff member")
        [ viewForm context model
        , viewConflict context model
        ]
    ]


viewForm : Context -> Model -> Html Msg
viewForm context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields

        busy =
            saving model
    in
    FormLayout.view
        [ FormLayout.id "staff-form", FormLayout.onSubmit Save, FormLayout.saving busy, FormLayout.settings settings ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.grid 2
            [ Form.textInput bound f.firstName [ TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.lastName [ TextInput.settings settings ]
            , Form.textInput bound f.number [ TextInput.settings settings ]
            , Form.select bound f.kind (Remote.Loaded [ Select.option "teacher" (kindName locale "teacher"), Select.option "office" (kindName locale "office") ]) [ Select.settings settings ]
            , Form.select bound f.department (Remote.map (List.map (\d -> Select.option d.id d.name)) model.departments) [ Select.onRetry RetryDepartments, Select.clearable, Select.settings settings ]
            , Form.select bound f.maxWeeklyLessons (Remote.Loaded (List.map (\n -> Select.option n (String.fromInt n)) (List.range 1 35))) [ Select.settings settings ]
            , Form.textInput bound f.email [ TextInput.email, TextInput.settings settings ]
            , Form.textInput bound f.phone [ TextInput.settings settings ]
            ]
        , Form.switch bound f.active [ Switch.settings settings ]
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.id "staff-cancel", Button.onClick CloseEdit, Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.id "staff-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]
