module Page.EmployeeForm exposing (Model, Msg, init, update, view)

{-| Edit the personal details of an employee. The server answers per-field problems
(422) and a stale version (409); both show on the form. Job and pay edits return in S7;
a new employee returns as the hiring wizard in S18a.
-}

import Api exposing (Failure)
import Api.Employee exposing (Detail)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui



-- The declaration


type alias Fields =
    { firstName : Form.Field String
    , lastName : Form.Field String
    , email : Form.Field String
    , phone : Form.Field String
    , birthDate : Form.Field (Maybe Date)
    , address : Form.Field String
    , emergencyName : Form.Field String
    , emergencyPhone : Form.Field String
    , emergencyRelation : Form.Field String
    }


type alias Values =
    { firstName : String
    , lastName : String
    , email : String
    , phone : Maybe String
    , birthDate : Maybe Date
    , address : Maybe String
    , emergencyName : Maybe String
    , emergencyPhone : Maybe String
    , emergencyRelation : Maybe String
    }


{-| The labels are fixed text in a declaration, so the declaration is a function
of the language. The page is entered in one language and the language cannot
change while the form is open.
-}
form : ((Locale -> String) -> String) -> Form.Form () Fields Values
form l =
    Spec.define "employee" Fields Values
        |> Spec.with (Spec.text (l Copy.firstName) |> Spec.rules [ Validate.maxLength 60 ] |> Spec.required |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text (l Copy.lastName) |> Spec.rules [ Validate.maxLength 60 ] |> Spec.required |> Spec.serverKey "lastName")
        |> Spec.with (Spec.text (l Copy.email) |> Spec.rules [ Validate.email ] |> Spec.required |> Spec.serverKey "email")
        |> Spec.with (Spec.text (l Copy.phone) |> Spec.serverKey "phone")
        |> Spec.with (Spec.date (l Copy.birthDate) |> Spec.serverKey "birthDate")
        |> Spec.with (Spec.text (l Copy.address) |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "address")
        |> Spec.with (Spec.text (l Copy.emergencyName) |> Spec.serverKey "emergencyName")
        |> Spec.with (Spec.text (l Copy.emergencyPhone) |> Spec.serverKey "emergencyPhone")
        |> Spec.with (Spec.text (l Copy.emergencyRelation) |> Spec.serverKey "emergencyRelation")
        |> Spec.build


formFor : Context -> Form.Form () Fields Values
formFor ctx =
    form (Ui.t ctx)



-- The model


type alias Model =
    { id : Int
    , source : Remote ()
    , form : Form.State ()
    , base : Maybe Detail
    , writes : Api.Writes
    , conflict : Bool
    }


type Msg
    = FormMsg Form.Msg
    | GotDetail (Result Failure Detail)
    | Save
    | Replied Submission.Ticket (Result Failure Detail)
    | Reload


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , source = Remote.Loading
      , form = Form.init (formFor ctx)
      , base = Nothing
      , writes = Api.noWrites
      , conflict = False
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/employees/" ++ String.fromInt id) Api.Employee.detailDecoder GotDetail


fill : Detail -> Fields -> Form.State () -> Form.State ()
fill d fields state =
    let
        text value =
            Maybe.withDefault "" value
    in
    state
        |> Form.set fields.firstName d.employee.firstName
        |> Form.set fields.lastName d.employee.lastName
        |> Form.set fields.email d.employee.email
        |> Form.set fields.phone d.employee.phone
        |> Form.set fields.birthDate (d.birthDate |> Maybe.andThen Date.fromIso)
        |> Form.set fields.address (text d.address)
        |> Form.set fields.emergencyName (text d.emergencyName)
        |> Form.set fields.emergencyPhone (text d.emergencyPhone)
        |> Form.set fields.emergencyRelation (text d.emergencyRelation)
        |> Form.markClean


{-| The personal fields as typed; the job and pay fields the server still asks for
travel unchanged from the record that was loaded (`Api.Employee.unchangedJobFields`).
-}
body : Detail -> Values -> E.Value
body base v =
    let
        text value =
            E.string (Maybe.withDefault "" value)
    in
    E.object
        ([ ( "firstName", E.string v.firstName )
         , ( "lastName", E.string v.lastName )
         , ( "email", E.string v.email )
         , ( "phone", text v.phone )
         , ( "birthDate", E.string (v.birthDate |> Maybe.map Date.toIso |> Maybe.withDefault "") )
         , ( "address", text v.address )
         , ( "emergencyName", text v.emergencyName )
         , ( "emergencyPhone", text v.emergencyPhone )
         , ( "emergencyRelation", text v.emergencyRelation )
         , ( "version", E.int base.version )
         ]
            ++ Api.Employee.unchangedJobFields base
        )



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    let
        f =
            formFor ctx

        fields =
            Form.fields f
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update f inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, False )

        GotDetail result ->
            case result of
                Ok detail ->
                    ( { model | source = Remote.Loaded (), base = Just detail, conflict = False, form = fill detail fields model.form }, Cmd.none, False )

                Err failure ->
                    ( { model | source = Remote.Failed (Api.toProblem failure) }, Cmd.none, Ui.expired result )

        Reload ->
            ( { model | source = Remote.Loading }, load model.id, False )

        Save ->
            let
                attempt =
                    Form.submit (Ui.lang ctx) f model.form
            in
            case ( attempt.request, model.base ) of
                ( Just request, Just base ) ->
                    let
                        payload =
                            body base request.values

                        ( key, writes ) =
                            Api.keyFor ctx.keySeed "employee" payload model.writes
                    in
                    ( { model | form = attempt.state, writes = writes, conflict = False }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send "PUT" ("/api/employees/" ++ String.fromInt model.id) key payload Api.Employee.detailDecoder (Replied request.ticket)
                        ]
                    , False
                    )

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

        Replied ticket result ->
            let
                writes =
                    Api.settleWrite result model.writes

                outcome =
                    result |> Result.map (\_ -> Ui.t ctx Copy.saved) |> Result.mapError Api.toSubmission

                ( state, cmd ) =
                    Form.finish ticket outcome f model.form

                conflict =
                    case result of
                        Err failure ->
                            failure.status == 409

                        Ok _ ->
                            False
            in
            ( { model | form = state, writes = writes, conflict = conflict }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , case result of
                    Ok detail ->
                        Nav.pushUrl ctx.key (Route.toPath (Route.Employee detail.employee.id))

                    Err _ ->
                        Cmd.none
                ]
            , Ui.expired result
            )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx

        backTo =
            Route.toPath (Route.Employee model.id)
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (t Copy.editEmployee)
            , PageHeader.backLink { href = backTo, label = t Copy.back }
            ]
            :: RemoteView.view [ RemoteView.id "employee-form", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.source
                (\_ -> [ formView ctx model backTo ])
        )


formView : Context -> Model -> String -> Html Msg
formView ctx model backTo =
    let
        t =
            Ui.t ctx

        f =
            formFor ctx

        fields =
            Form.fields f

        v =
            Form.bind (Ui.lang ctx) FormMsg f model.form

        lock =
            not (ctx.can "personal.editAll")

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    FormLayout.view [ FormLayout.id "employee", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , if model.conflict then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.polite
                , Alert.settings ctx.settings
                , Alert.actions [ Button.view [ Button.small, Button.onClick Reload, Button.settings ctx.settings ] (t Copy.reloadCurrent) ]
                ]
                (t Copy.versionConflict)

          else
            Html.text ""
        , FormLayout.section (t Copy.sectionPersonal)
            (t Copy.formPersonalHint)
            [ FormLayout.grid 2
                [ Form.textInput v fields.firstName [ TextInput.disabled lock, TextInput.autocomplete "off", TextInput.settings ctx.settings ]
                , Form.textInput v fields.lastName [ TextInput.disabled lock, TextInput.settings ctx.settings ]
                , Form.textInput v fields.email [ TextInput.email, TextInput.disabled lock, TextInput.settings ctx.settings ]
                , Form.textInput v fields.phone [ TextInput.settings ctx.settings ]
                , Form.datePicker v fields.birthDate [ DatePicker.disabled lock, DatePicker.settings ctx.settings ]
                , FormLayout.fullRow (Form.textInput v fields.address [ TextInput.settings ctx.settings ])
                ]
            ]
        , FormLayout.section (t Copy.sectionEmergency)
            (t Copy.formEmergencyHint)
            [ FormLayout.grid 3
                [ Form.textInput v fields.emergencyName [ TextInput.settings ctx.settings ]
                , Form.textInput v fields.emergencyPhone [ TextInput.settings ctx.settings ]
                , Form.textInput v fields.emergencyRelation [ TextInput.settings ctx.settings ]
                ]
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal backTo), Button.settings ctx.settings ] (t Copy.cancel)
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "save-employee", Button.loading saving, Button.settings ctx.settings ] (t Copy.save)
            ]
        ]
