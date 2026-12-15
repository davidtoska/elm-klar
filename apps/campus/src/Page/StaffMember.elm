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
import Klar.Button as Button
import Klar.Card as Card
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
import Page.StaffSpec as Spec
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , person : Remote Staff
    , sections : Table.State Int
    , departments : Remote (List Department)
    , drawer : Drawer.State
    , form : Form.State ()
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure Staff)
    | GotDepartments (Result Api.Failure (List Department))
    | Reload
    | SectionsMsg Table.Msg
    | OpenEdit
    | CloseEdit
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Staff)


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , person = Remote.Loading
      , sections = Table.init "staff-sections"
      , departments = Remote.Loading
      , drawer = Drawer.init "staff-drawer"
      , form = Form.init Spec.form |> Form.markClean
      , keys = Api.initKeys nonce
      }
    , Cmd.batch
        [ load context id
        , Ui.get context.settings "/api/departments" Api.Catalogue.departmentsDecoder GotDepartments
        ]
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/staff/" ++ String.fromInt id) Api.Catalogue.staffDecoder Got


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

        Reload ->
            ( { model | person = Remote.refresh model.person }, load context model.id, NoEffect )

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
                    ( { model | drawer = drawer, form = Form.init Spec.form |> Spec.fill s |> Form.markClean }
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
                    ( { settled | form = Form.markClean state, person = Remote.Loaded s, drawer = drawer }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd ]
                    , Notice (text (Settings.locale context.settings) "Ansatte" "Staff") (s.firstName ++ " " ++ s.lastName)
                    )

                Err failure ->
                    ( settled
                    , Cmd.map FormMsg cmd
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )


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
            , DescriptionList.text (text locale "Timer denne terminen" "Lessons this term") (String.fromInt (List.length s.sections))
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


sectionColumns : Locale -> List (Table.Column StaffSection Msg)
sectionColumns locale =
    [ Table.text (Table.columnId "name") (text locale "Gruppe" "Section") .name [ Table.minWidth 160 ]
    , Table.text (Table.columnId "course") (text locale "Fag" "Course") .course [ Table.width 130 ]
    , Table.text (Table.columnId "block") (text locale "Blokk" "Block") .block [ Table.width 90 ]
    , Table.text (Table.columnId "role") (text locale "Rolle" "Role") .role [ Table.width 130 ]
    , Table.int (Table.columnId "enrolled") (text locale "Påmeldt" "Enrolled") .enrolled [ Table.alignRight, Table.width 110 ]
    ]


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
        [ viewForm context model ]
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
            , Form.select bound f.department (Remote.map (List.map (\d -> Select.option d.id d.name)) model.departments) [ Select.clearable, Select.settings settings ]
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
