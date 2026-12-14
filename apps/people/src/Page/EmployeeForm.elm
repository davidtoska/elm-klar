module Page.EmployeeForm exposing (Model, Msg, init, update, view)

{-| Create and edit an employee: one long form in sections. The server answers
per-field problems (422) and a stale version (409); both show on the form.
-}

import Api exposing (Detail, Failure)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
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
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Shared exposing (Context, Writes)



-- The declaration


type alias Fields =
    { firstName : Form.Field String
    , lastName : Form.Field String
    , email : Form.Field String
    , phone : Form.Field String
    , title : Form.Field String
    , department : Form.Field (Maybe Int)
    , manager : Form.Field (Maybe Int)
    , status : Form.Field (Maybe String)
    , location : Form.Field (Maybe String)
    , employmentType : Form.Field (Maybe String)
    , hireDate : Form.Field (Maybe Date)
    , birthDate : Form.Field (Maybe Date)
    , address : Form.Field String
    , salary : Form.Field (Maybe Float)
    , currency : Form.Field (Maybe String)
    , bonus : Form.Field (Maybe Float)
    , emergencyName : Form.Field String
    , emergencyPhone : Form.Field String
    , emergencyRelation : Form.Field String
    }


type alias Values =
    { firstName : String
    , lastName : String
    , email : String
    , phone : Maybe String
    , title : String
    , department : Int
    , manager : Maybe Int
    , status : String
    , location : String
    , employmentType : String
    , hireDate : Date
    , birthDate : Maybe Date
    , address : Maybe String
    , salary : Float
    , currency : String
    , bonus : Float
    , emergencyName : Maybe String
    , emergencyPhone : Maybe String
    , emergencyRelation : Maybe String
    }


{-| The labels are fixed text in a declaration, so the declaration is a function
of the language. The page is entered in one language and the language cannot
change while the form is open.
-}
form : (Copy.Key -> String) -> Form.Form () Fields Values
form l =
    Spec.define "employee" Fields Values
        |> Spec.with (Spec.text (l FirstName) |> Spec.rules [ Validate.maxLength 60 ] |> Spec.required |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text (l LastName) |> Spec.rules [ Validate.maxLength 60 ] |> Spec.required |> Spec.serverKey "lastName")
        |> Spec.with (Spec.text (l Email) |> Spec.rules [ Validate.email ] |> Spec.required |> Spec.serverKey "email")
        |> Spec.with (Spec.text (l Phone) |> Spec.serverKey "phone")
        |> Spec.with (Spec.text (l JobTitle) |> Spec.rules [ Validate.maxLength 80 ] |> Spec.required |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.int (l DepartmentName) |> Spec.required |> Spec.serverKey "departmentId")
        |> Spec.with (Spec.choice Ids.int (l Manager) |> Spec.serverKey "managerId")
        |> Spec.with (Spec.choice Ids.string (l Status) |> Spec.required |> Spec.serverKey "status")
        |> Spec.with (Spec.choice Ids.string (l Location) |> Spec.required |> Spec.serverKey "location")
        |> Spec.with (Spec.choice Ids.string (l EmploymentType) |> Spec.required |> Spec.serverKey "employmentType")
        |> Spec.with (Spec.date (l Hired) |> Spec.required |> Spec.serverKey "hireDate")
        |> Spec.with (Spec.date (l BirthDate) |> Spec.serverKey "birthDate")
        |> Spec.with (Spec.text (l Address) |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "address")
        |> Spec.with (Spec.number (l Salary) |> Spec.range 0 10000000 |> Spec.whole |> Spec.required |> Spec.serverKey "salary")
        |> Spec.with (Spec.choice Ids.string (l Currency) |> Spec.required |> Spec.serverKey "currency")
        |> Spec.with (Spec.number (l Bonus) |> Spec.range 0 100 |> Spec.whole |> Spec.required |> Spec.serverKey "bonusPercent")
        |> Spec.with (Spec.text (l EmergencyName) |> Spec.serverKey "emergencyName")
        |> Spec.with (Spec.text (l EmergencyPhone) |> Spec.serverKey "emergencyPhone")
        |> Spec.with (Spec.text (l EmergencyRelation) |> Spec.serverKey "emergencyRelation")
        |> Spec.build


formFor : Context -> Form.Form () Fields Values
formFor ctx =
    form (Shared.t ctx)



-- The model


type alias Model =
    { id : Maybe Int
    , source : Remote ()
    , form : Form.State ()
    , departments : Remote (List Api.Department)
    , managers : Remote (List (Select.Option Int))
    , managerAsk : Int
    , version : Int
    , writes : Writes
    , conflict : Bool
    }


type Msg
    = FormMsg Form.Msg
    | GotDetail (Result Failure Detail)
    | GotDepartments (Result Failure (List Api.Department))
    | GotManagers Int (Result Failure (List Api.EmployeeOption))
    | Save
    | Replied Submission.Ticket (Result Failure Detail)
    | Reload
    | RetryDepartments


init : Context -> Maybe Int -> ( Model, Cmd Msg )
init ctx id =
    let
        f =
            formFor ctx

        fields =
            Form.fields f

        blank =
            Form.init f
                |> Form.set fields.status (Just "active")
                |> Form.set fields.location (Just "Oslo")
                |> Form.set fields.employmentType (Just "permanent")
                |> Form.set fields.currency (Just "NOK")
                |> Form.set fields.bonus (Just 0)
                |> Form.markClean
    in
    ( { id = id
      , source =
            case id of
                Just _ ->
                    Remote.Loading

                Nothing ->
                    Remote.Loaded ()
      , form = blank
      , departments = Remote.Loading
      , managers = Remote.NotAsked
      , managerAsk = 0
      , version = 0
      , writes = Shared.noWrites
      , conflict = False
      }
    , Cmd.batch
        [ Api.get "/api/departments" Api.departmentsDecoder GotDepartments
        , case id of
            Just n ->
                Api.get ("/api/employees/" ++ String.fromInt n) Api.detailDecoder GotDetail

            Nothing ->
                Cmd.none
        ]
    )


fill : Detail -> Fields -> Form.State () -> Form.State ()
fill d fields state =
    let
        e =
            d.employee

        text value =
            Maybe.withDefault "" value
    in
    state
        |> Form.set fields.firstName e.firstName
        |> Form.set fields.lastName e.lastName
        |> Form.set fields.email e.email
        |> Form.set fields.phone e.phone
        |> Form.set fields.title e.title
        |> Form.set fields.department (Just e.departmentId)
        |> (if e.managerId == 0 then
                Form.set fields.manager Nothing

            else
                Form.setOption fields.manager (Select.option e.managerId e.managerName)
           )
        |> Form.set fields.status (Just e.status)
        |> Form.set fields.location (Just e.location)
        |> Form.set fields.employmentType (Just e.employmentType)
        |> Form.set fields.hireDate (Date.fromIso e.hireDate)
        |> Form.set fields.birthDate (d.birthDate |> Maybe.andThen Date.fromIso)
        |> Form.set fields.address (text d.address)
        |> Form.set fields.salary (d.salary |> Maybe.map toFloat)
        |> Form.set fields.currency (d.currency |> Maybe.withDefault "NOK" |> Just)
        |> Form.set fields.bonus (d.bonusPercent |> Maybe.withDefault 0 |> toFloat |> Just)
        |> Form.set fields.emergencyName (text d.emergencyName)
        |> Form.set fields.emergencyPhone (text d.emergencyPhone)
        |> Form.set fields.emergencyRelation (text d.emergencyRelation)
        |> Form.markClean


body : Int -> Values -> E.Value
body version v =
    let
        text value =
            E.string (Maybe.withDefault "" value)
    in
    E.object
        [ ( "firstName", E.string v.firstName )
        , ( "lastName", E.string v.lastName )
        , ( "email", E.string v.email )
        , ( "phone", text v.phone )
        , ( "title", E.string v.title )
        , ( "departmentId", E.int v.department )
        , ( "managerId", E.int (Maybe.withDefault 0 v.manager) )
        , ( "status", E.string v.status )
        , ( "location", E.string v.location )
        , ( "employmentType", E.string v.employmentType )
        , ( "hireDate", E.string (Date.toIso v.hireDate) )
        , ( "birthDate", E.string (v.birthDate |> Maybe.map Date.toIso |> Maybe.withDefault "") )
        , ( "address", text v.address )
        , ( "salary", E.int (round v.salary) )
        , ( "currency", E.string v.currency )
        , ( "bonusPercent", E.int (round v.bonus) )
        , ( "emergencyName", text v.emergencyName )
        , ( "emergencyPhone", text v.emergencyPhone )
        , ( "emergencyRelation", text v.emergencyRelation )
        , ( "version", E.int version )
        ]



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

                asked =
                    Form.query fields.manager state
            in
            if asked /= Form.query fields.manager model.form then
                ( { model | form = state, managers = Remote.refresh model.managers |> startIfEmpty, managerAsk = model.managerAsk + 1 }
                , Cmd.batch [ Cmd.map FormMsg cmd, Api.get ("/api/employee-options?q=" ++ asked) Api.employeeOptionsDecoder (GotManagers (model.managerAsk + 1)) ]
                , False
                )

            else
                ( { model | form = state }, Cmd.map FormMsg cmd, False )

        GotDetail result ->
            case result of
                Ok detail ->
                    ( { model | source = Remote.Loaded (), version = detail.version, conflict = False, form = fill detail fields model.form }, Cmd.none, False )

                Err failure ->
                    ( { model | source = Remote.Failed (Api.failureProblem failure) }, Cmd.none, Shared.expired result )

        GotDepartments result ->
            ( { model | departments = Shared.settle model.departments result }, Cmd.none, Shared.expired result )

        GotManagers ask result ->
            if ask /= model.managerAsk then
                ( model, Cmd.none, False )

            else
                ( { model
                    | managers =
                        Shared.settle model.managers (Result.map (List.map (\o -> Select.option o.id (o.name ++ " · " ++ o.number) |> Select.withDescription o.title)) result)
                  }
                , Cmd.none
                , Shared.expired result
                )

        RetryDepartments ->
            ( { model | departments = Remote.refresh model.departments }, Api.get "/api/departments" Api.departmentsDecoder GotDepartments, False )

        Reload ->
            case model.id of
                Just n ->
                    ( { model | source = Remote.Loading }, Api.get ("/api/employees/" ++ String.fromInt n) Api.detailDecoder GotDetail, False )

                Nothing ->
                    ( model, Cmd.none, False )

        Save ->
            let
                attempt =
                    Form.submit (Shared.lang ctx) f model.form
            in
            case attempt.request of
                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

                Just request ->
                    let
                        payload =
                            body model.version request.values

                        ( key, writes ) =
                            Shared.keyFor ctx "employee" payload model.writes

                        ( method, path ) =
                            case model.id of
                                Just n ->
                                    ( "PUT", "/api/employees/" ++ String.fromInt n )

                                Nothing ->
                                    ( "POST", "/api/employees" )
                    in
                    ( { model | form = attempt.state, writes = writes, conflict = False }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send method path key payload Api.detailDecoder (Replied request.ticket)
                        ]
                    , False
                    )

        Replied ticket result ->
            let
                writes =
                    Shared.settleWrite result model.writes

                outcome =
                    result |> Result.map (\_ -> Shared.t ctx Saved) |> Result.mapError Shared.submissionError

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
            , Shared.expired result
            )


startIfEmpty : Remote a -> Remote a
startIfEmpty remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Shared.t ctx

        backTo =
            case model.id of
                Just n ->
                    Route.toPath (Route.Employee n)

                Nothing ->
                    Route.toPath Route.Directory
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title
                (case model.id of
                    Just _ ->
                        t EditEmployee

                    Nothing ->
                        t NewEmployee
                )
            , PageHeader.backLink { href = backTo, label = t Back }
            ]
            :: RemoteView.view [ RemoteView.id "employee-form", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.source
                (\_ -> [ formView ctx model backTo ])
        )


formView : Context -> Model -> String -> Html Msg
formView ctx model backTo =
    let
        t =
            Shared.t ctx

        f =
            formFor ctx

        fields =
            Form.fields f

        v =
            Form.bind (Shared.lang ctx) FormMsg f model.form

        hr =
            ctx.me.user.role == "hr"

        lock =
            not hr && model.id /= Nothing

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        departmentOptions =
            Remote.map (List.map (\d -> Select.option d.id (String.repeat d.depth "  " ++ d.name))) model.departments

        choices keys label =
            List.map (\k -> Select.option k (label k)) keys

        locale =
            Shared.lang ctx

        sel =
            Select.settings ctx.settings
    in
    FormLayout.view [ FormLayout.id "employee", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , if model.conflict then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.polite
                , Alert.settings ctx.settings
                , Alert.actions [ Button.view [ Button.small, Button.onClick Reload, Button.settings ctx.settings ] (t ReloadCurrent) ]
                ]
                (t VersionConflict)

          else
            Html.text ""
        , FormLayout.section (t SectionPersonal)
            (t FormPersonalHint)
            [ FormLayout.grid 2
                [ Form.textInput v fields.firstName [ TextInput.disabled lock, TextInput.autocomplete "off", TextInput.settings ctx.settings ]
                , Form.textInput v fields.lastName [ TextInput.disabled lock, TextInput.settings ctx.settings ]
                , Form.textInput v fields.email [ TextInput.email, TextInput.disabled lock, TextInput.settings ctx.settings ]
                , Form.textInput v fields.phone [ TextInput.settings ctx.settings ]
                , Form.datePicker v fields.birthDate [ DatePicker.disabled lock, DatePicker.settings ctx.settings ]
                , FormLayout.fullRow (Form.textInput v fields.address [ TextInput.settings ctx.settings ])
                ]
            ]
        , FormLayout.section (t SectionJob)
            (t FormJobHint)
            [ FormLayout.grid 2
                [ Form.textInput v fields.title [ TextInput.disabled lock, TextInput.settings ctx.settings ]
                , Form.select v fields.department departmentOptions [ Select.disabled lock, Select.onRetry RetryDepartments, sel ]
                , Form.select v
                    fields.manager
                    model.managers
                    [ Select.serverSearch, Select.clearable, Select.disabled lock, Select.searchPlaceholder (t SearchEmployees), sel ]
                , Form.select v fields.status (Remote.Loaded (choices [ "active", "on_leave", "terminated" ] (Copy.statusLabel locale))) [ Select.disabled lock, sel ]
                , Form.select v fields.location (Remote.Loaded (choices [ "Oslo", "Bergen", "Trondheim", "Stavanger", "Stockholm", "Copenhagen", "Remote" ] identity)) [ Select.disabled lock, sel ]
                , Form.select v fields.employmentType (Remote.Loaded (choices [ "permanent", "fixed_term", "contractor", "intern" ] (Copy.employmentLabel locale))) [ Select.disabled lock, sel ]
                , Form.datePicker v fields.hireDate [ DatePicker.disabled lock, DatePicker.settings ctx.settings ]
                ]
            ]
        , FormLayout.section (t SectionCompensation)
            (t FormCompensationHint)
            [ FormLayout.grid 3
                [ Form.numberInput v fields.salary [ NumberInput.disabled lock, NumberInput.settings ctx.settings ]
                , Form.select v fields.currency (Remote.Loaded (choices [ "NOK", "EUR", "SEK", "DKK", "USD" ] identity)) [ Select.disabled lock, sel ]
                , Form.numberInput v fields.bonus [ NumberInput.disabled lock, NumberInput.suffixText "%", NumberInput.settings ctx.settings ]
                ]
            ]
        , FormLayout.section (t SectionEmergency)
            (t FormEmergencyHint)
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
            , Button.view [ Button.secondary, Button.href (Link.internal backTo), Button.settings ctx.settings ] (t Cancel)
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "save-employee", Button.loading saving, Button.settings ctx.settings ] (t Save_)
            ]
        ]
