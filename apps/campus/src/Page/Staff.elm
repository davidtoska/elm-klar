module Page.Staff exposing (Model, Msg, enter, init, overlays, update, view)

{-| Screen 7, the list: every member of staff with the department, searchable by name or number and
sortable by name, number, department or kind. The query is kept in the address. "New staff member"
opens a drawer with the same form as the edit drawer of `Page.StaffMember`.
-}

import Api
import Api.Catalogue exposing (Department, Staff, StaffRow)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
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
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Page.ListKit as ListKit
import Page.StaffSpec as Spec
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int StaffRow
    , drawer : Drawer.State
    , form : Form.State ()
    , departments : Remote (List Department)
    , keys : KlarApi.Keys
    , formKeys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg StaffRow)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer StaffRow))
    | GotDepartments (Result Remote.Problem (List Department))
    | RetryDepartments
    | OpenNew
    | CloseNew
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Staff)


init : String -> Model
init nonce =
    { list = (ServerList.init "staff" []).state
    , drawer = Drawer.init "staff-new-drawer"
    , form = blank
    , departments = Remote.NotAsked
    , keys = KlarApi.keys nonce
    , formKeys = KlarApi.keys (nonce ++ "-form")
    }


blank : Form.State ()
blank =
    Form.init Spec.form
        |> Form.set Spec.fields.kind (Just "teacher")
        |> Form.set Spec.fields.maxWeeklyLessons (Just 22)
        |> Form.set Spec.fields.active True
        |> Form.markClean


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    follow context model (ServerList.fromQueryString query model.list)


loadDepartments : Context -> Cmd Msg
loadDepartments context =
    Ui.get context.settings "/api/departments" Api.Catalogue.departmentsDecoder GotDepartments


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

        GotDepartments result ->
            let
                ( departments, effect ) =
                    Ui.settle model.departments result
            in
            ( { model | departments = departments }, Cmd.none, effect )

        RetryDepartments ->
            ( { model | departments = Remote.refresh model.departments }, loadDepartments context, NoEffect )

        OpenNew ->
            let
                ( drawer, cmd ) =
                    Drawer.open "staff-new" (Drawer.setInitialFocus [ "staff-firstname" ] model.drawer)

                ( keys, formKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | drawer = drawer, form = blank, keys = keys, formKeys = formKeys, departments = Remote.refresh model.departments }
            , Cmd.batch
                [ Cmd.map DrawerMsg cmd
                , loadDepartments context
                ]
            , NoEffect
            )

        CloseNew ->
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

                ( formKeys, sending ) =
                    Api.whenValid attempt.request
                        (\r ->
                            { language = Context.language context.settings
                            , method = "POST"
                            , path = "/api/staff"
                            , body = Just (Spec.encode 0 r.values)
                            , decoder = Api.Catalogue.staffDecoder
                            , toMsg = Saved r.ticket
                            }
                        )
                        model.formKeys
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, formKeys = formKeys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sending ]
                , NoEffect
                )

        Saved ticket reply ->
            let
                ( formKeys, result ) =
                    KlarApi.settle reply model.formKeys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) Spec.form model.form

                settled =
                    { model | form = state, formKeys = formKeys }
            in
            case result of
                Ok s ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer
                    in
                    ( { settled | form = Form.markClean state, drawer = drawer }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd ]
                    , GoToAnnounce (Route.href (Route.StaffDetail s.id)) (Locale.pick (Settings.locale context.settings) { nb = "Den ansatte er lagret", en = "Staff member saved" }) (s.firstName ++ " " ++ s.lastName)
                    )

                Err _ ->
                    ( settled, Cmd.map FormMsg cmd, Ui.ended result )


follow : Context -> Model -> ServerList.Step Int StaffRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "staff"
                , route = Route.StaffList
                , params = []
                , decoder = Api.Catalogue.staffRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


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


columns : Settings.Settings -> Locale -> List (Table.Column StaffRow Msg)
columns settings locale =
    let
        fullName s =
            s.lastName ++ ", " ++ s.firstName
    in
    [ Table.text (Table.columnId "name") (text locale "Navn" "Name") fullName [ Table.minWidth 220, Table.cell (\s -> ListKit.link settings (Route.StaffDetail s.id) (fullName s)) ]
    , Table.text (Table.columnId "number") (text locale "Nummer" "Number") .number [ Table.width 120 ]
    , Table.text (Table.columnId "department") (text locale "Avdeling" "Department") .department [ Table.minWidth 160 ]
    , Table.text (Table.columnId "kind") (text locale "Rolle" "Role") (\s -> kindName locale s.kind) [ Table.width 110 ]
    , Table.int (Table.columnId "load") (text locale "Maks timer" "Max lessons") .maxWeeklyLessons [ Table.alignRight, Table.width 120, Table.unsortable ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = text locale "Ansatte" "Staff"
        , intro = text locale "Lærere og kontoransatte. Søk og åpne en ansatt." "Teachers and office staff. Search and open a person."
        , actions =
            if Context.can context "staff.write" then
                [ Button.view
                    [ Button.primary
                    , Button.icon Icon.plus
                    , Button.id "staff-new"
                    , Button.onClick OpenNew
                    , Button.settings settings
                    ]
                    (text locale "Ny ansatt" "New staff member")
                ]

            else
                []
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Ansatteliste" "Staff list")
            , Table.settings settings
            , Table.columns (columns settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk etter navn eller nummer" "Search by name or number")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "name", "number", "department", "kind" ])
            , Table.emptyState [ EmptyState.title (text locale "Ingen ansatte funnet" "No staff found") ]
            ]
            model.list
        )


{-| The drawer of the new staff member, for the shell's overlays.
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
        [ Drawer.onRequestClose CloseNew
        , Drawer.busy (saving model)
        , Drawer.large
        , Drawer.settings settings
        ]
        model.drawer
        (text locale "Ny ansatt" "New staff member")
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
            , Button.view [ Button.secondary, Button.id "staff-cancel", Button.onClick CloseNew, Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.id "staff-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]
