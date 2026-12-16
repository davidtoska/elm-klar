module Page.NewHire exposing (Model, Msg, init, isDirty, update, view)

{-| New hire (screen 5): a wizard of four steps, Person, Job, Pay and Review. One request
creates the person, the first job and pay records and the vacation grant. Problems the
server finds come back on their fields and the form goes to the first step that has one
(a duplicate email returns to step 1). The Onboarding step comes with the checklists
(S17): there is no template list to choose from yet.

  - The save has one `Idempotency-Key` per body and ignores a second press while the first
    is on its way, so two fast presses create one person.
  - The person is "Starting" when the start date is after today.

-}

import Api exposing (Failure)
import Api.Employee exposing (EmployeeOption)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui



-- The declaration


type Step
    = Person
    | Job
    | Pay
    | Review


type alias Fields =
    { firstName : Form.Field String
    , lastName : Form.Field String
    , email : Form.Field String
    , phone : Form.Field String
    , birthDate : Form.Field (Maybe Date)
    , startDate : Form.Field (Maybe Date)
    , department : Form.Field (Maybe String)
    , title : Form.Field String
    , jobFamily : Form.Field (Maybe String)
    , level : Form.Field (Maybe Float)
    , manager : Form.Field (Maybe String)
    , location : Form.Field (Maybe String)
    , employmentType : Form.Field (Maybe String)
    , fte : Form.Field (Maybe Float)
    , workDays : Form.Field (Maybe String)
    , salary : Form.Field (Maybe Float)
    , bonus : Form.Field (Maybe Float)
    , outsideBand : Form.Field Bool
    }


type alias Values =
    { firstName : String
    , lastName : String
    , email : String
    , phone : Maybe String
    , birthDate : Maybe Date
    , startDate : Date
    , department : String
    , title : String
    , jobFamily : String
    , level : Float
    , manager : Maybe String
    , location : String
    , employmentType : String
    , fte : Float
    , workDays : String
    , salary : Float
    , bonus : Maybe Float
    , outsideBand : Bool
    }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form Step Fields Values
form =
    Spec.define "newhire" Fields Values
        |> Spec.step Person "Person"
        |> Spec.with (Spec.text "First name" |> Spec.label (words "Fornavn" "First name") |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text "Last name" |> Spec.label (words "Etternavn" "Last name") |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "lastName")
        |> Spec.with (Spec.text "Email" |> Spec.label (words "E-post" "Email") |> Spec.required |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.text "Phone" |> Spec.label (words "Telefon" "Phone") |> Spec.serverKey "phone")
        |> Spec.with (Spec.date "Birth date" |> Spec.label (words "Fødselsdato" "Birth date") |> Spec.serverKey "birthDate")
        |> Spec.step Job "Job"
        |> Spec.with (Spec.date "Start date" |> Spec.label (words "Startdato" "Start date") |> Spec.required |> Spec.serverKey "startDate")
        |> Spec.with (Spec.choice Ids.string "Department" |> Spec.label Copy.departmentName |> Spec.required |> Spec.serverKey "departmentId")
        |> Spec.with (Spec.text "Job title" |> Spec.label Copy.jobTitle |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.string "Job family" |> Spec.label (words "Stillingsfamilie" "Job family") |> Spec.required |> Spec.serverKey "jobFamily")
        |> Spec.with (Spec.number "Level" |> Spec.label (words "Nivå" "Level") |> Spec.required |> Spec.range 1 7 |> Spec.whole |> Spec.initial (Just 3) |> Spec.serverKey "level")
        |> Spec.with (Spec.choice Ids.string "Manager" |> Spec.label Copy.manager |> Spec.serverKey "managerId")
        |> Spec.with (Spec.choice Ids.string "Location" |> Spec.label (words "Arbeidssted" "Location") |> Spec.required |> Spec.serverKey "locationId")
        |> Spec.with (Spec.choice Ids.string "Employment type" |> Spec.label (words "Ansettelsesform" "Employment type") |> Spec.required |> Spec.initial (Just "permanent") |> Spec.serverKey "employmentType")
        |> Spec.with (Spec.number "Employment share" |> Spec.label (words "Stillingsprosent" "Employment share (%)") |> Spec.required |> Spec.range 1 100 |> Spec.whole |> Spec.initial (Just 100) |> Spec.serverKey "ftePercent")
        |> Spec.with (Spec.choice Ids.string "Work pattern" |> Spec.label (words "Arbeidsmønster" "Work pattern") |> Spec.required |> Spec.initial (Just "12345") |> Spec.serverKey "workDays")
        |> Spec.step Pay "Pay"
        |> Spec.with (Spec.number "Annual salary" |> Spec.label (words "Årslønn (hele enheter)" "Annual salary (whole units)") |> Spec.required |> Spec.range 0 100000000 |> Spec.whole |> Spec.serverKey "salaryMinor")
        |> Spec.with (Spec.number "Bonus percent" |> Spec.label (words "Bonus i prosent" "Bonus percent") |> Spec.range 0 100 |> Spec.whole |> Spec.initial (Just 0) |> Spec.serverKey "bonusPercent")
        |> Spec.with (Spec.toggle "Outside the band" |> Spec.label (words "Utenfor lønnsbåndet" "Outside the salary band") |> Spec.serverKey "outsideBand")
        |> Spec.step Review "Review"
        |> Spec.build


fields : Fields
fields =
    Form.fields form



-- The model


type alias Location =
    { id : Int, name : String, currency : String }


type alias Model =
    { form : Form.State Step
    , departments : Remote (List (Select.Option String))
    , locations : Remote (List Location)
    , managers : Remote (List (Select.Option String))
    , names : Dict.Dict String String
    , writes : Api.Writes
    , submitting : Bool
    , failure : Maybe String
    }


type Msg
    = FormMsg Form.Msg
    | GotDepartments (Result Failure (List Api.Department))
    | GotLocations (Result Failure (List Location))
    | GotManagers String (Result Failure (List EmployeeOption))
    | Next
    | Previous
    | GoTo Step
    | Replied (Result Failure Int)
    | Reload


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { form = Form.init form
      , departments = Remote.Loading
      , locations = Remote.Loading
      , managers = Remote.NotAsked
      , names = Dict.empty
      , writes = Api.noWrites
      , submitting = False
      , failure = Nothing
      }
    , load ctx
    )


load : Context -> Cmd Msg
load ctx =
    Cmd.batch
        [ Api.get (Ui.lang ctx) "/api/departments" Api.departmentsDecoder GotDepartments
        , Api.get (Ui.lang ctx) "/api/locations" (D.field "items" (D.list locationDecoder)) GotLocations
        ]


locationDecoder : D.Decoder Location
locationDecoder =
    D.map3 Location (D.field "id" D.int) (D.field "name" D.string) (D.field "currency" D.string)


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form && not model.submitting



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                text =
                    Form.query fields.manager state

                search =
                    if text /= Form.query fields.manager model.form && String.length text >= 2 then
                        Api.get (Ui.lang ctx) ("/api/employee-options?q=" ++ text) Api.Employee.employeeOptionsDecoder (GotManagers text)

                    else
                        Cmd.none
            in
            ( { model | form = state }, Cmd.batch [ Cmd.map FormMsg cmd, search ], False )

        GotDepartments result ->
            ( { model | departments = Result.map (List.map (\d -> Select.option (String.fromInt d.id) d.name)) result |> Ui.settle model.departments }
            , Cmd.none
            , Ui.expired result
            )

        GotLocations result ->
            ( { model | locations = Ui.settle model.locations result }, Cmd.none, Ui.expired result )

        GotManagers text result ->
            if text /= Form.query fields.manager model.form then
                ( model, Cmd.none, False )

            else
                ( { model
                    | managers = Result.map (List.map (\o -> Select.option (String.fromInt o.id) (o.name ++ " · " ++ o.number))) result |> Ui.settle model.managers
                    , names = Result.map (List.foldl (\o -> Dict.insert (String.fromInt o.id) o.name) model.names) result |> Result.withDefault model.names
                  }
                , Cmd.none
                , Ui.expired result
                )

        Reload ->
            ( { model | departments = Remote.Loading, locations = Remote.Loading }, load ctx, False )

        Previous ->
            let
                ( state, cmd ) =
                    Form.back form model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, False )

        GoTo step ->
            let
                ( state, cmd ) =
                    Form.goTo form step model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, False )

        Next ->
            if model.submitting then
                ( model, Cmd.none, False )

            else
                let
                    next =
                        Form.advance form model.form
                in
                case next.submit of
                    Just values ->
                        let
                            payload =
                                body values

                            ( key, writes ) =
                                Api.keyFor ctx.keySeed "hire" payload model.writes
                        in
                        ( { model | form = next.state, writes = writes, submitting = True, failure = Nothing }
                        , Cmd.batch
                            [ Cmd.map FormMsg next.cmd
                            , Api.send (Ui.lang ctx) "POST" "/api/employees" key payload (D.field "id" D.int) Replied
                            ]
                        , False
                        )

                    Nothing ->
                        ( { model | form = next.state }, Cmd.map FormMsg next.cmd, False )

        Replied result ->
            let
                writes =
                    Api.settleWrite result model.writes
            in
            case result of
                Ok id ->
                    ( { model | form = Form.markClean model.form, writes = writes, submitting = False }
                    , Nav.pushUrl ctx.key (Route.toPath (Route.Employee id))
                    , False
                    )

                Err failure ->
                    let
                        problems =
                            failure.fields
                                |> Dict.toList
                                |> List.map (\( field, message ) -> { field = field, label = "", message = message, step = Nothing })

                        ( rejected, rejectedCmd ) =
                            Form.rejected problems form model.form

                        -- the review step has no fields: go to the first problem, as the summary's buttons do
                        ( state, cmd ) =
                            case Form.problems (Ui.lang ctx) form rejected |> List.head of
                                Just first ->
                                    Form.goToProblem form first rejected

                                Nothing ->
                                    ( rejected, rejectedCmd )
                    in
                    ( { model
                        | form = state
                        , writes = writes
                        , submitting = False
                        , failure =
                            if Dict.isEmpty failure.fields then
                                Just failure.message

                            else
                                Nothing
                      }
                    , Cmd.map FormMsg cmd
                    , Ui.expired result
                    )


body : Values -> E.Value
body v =
    let
        id text =
            String.toInt text |> Maybe.withDefault 0
    in
    E.object
        [ ( "firstName", E.string (String.trim v.firstName) )
        , ( "lastName", E.string (String.trim v.lastName) )
        , ( "email", E.string (String.trim v.email) )
        , ( "phone", E.string (v.phone |> Maybe.withDefault "" |> String.trim) )
        , ( "birthDate", E.string (v.birthDate |> Maybe.map Date.toIso |> Maybe.withDefault "") )
        , ( "startDate", E.string (Date.toIso v.startDate) )
        , ( "departmentId", E.int (id v.department) )
        , ( "title", E.string (String.trim v.title) )
        , ( "jobFamily", E.string v.jobFamily )
        , ( "level", E.int (round v.level) )
        , ( "managerId", E.int (v.manager |> Maybe.map id |> Maybe.withDefault 0) )
        , ( "locationId", E.int (id v.location) )
        , ( "employmentType", E.string v.employmentType )
        , ( "ftePercent", E.int (round v.fte) )
        , ( "workDays", E.string v.workDays )
        , ( "salaryMinor", E.int (round v.salary * 100) )
        , ( "bonusPercent", E.int (v.bonus |> Maybe.map round |> Maybe.withDefault 0) )
        , ( "outsideBand", E.bool v.outsideBand )
        ]



-- Options


families : Locale -> List (Select.Option String)
families l =
    List.map (\( key, nb, en ) -> Select.option key (words nb en l))
        [ ( "engineering", "Utvikling", "Engineering" )
        , ( "product", "Produkt", "Product" )
        , ( "design", "Design", "Design" )
        , ( "sales", "Salg", "Sales" )
        , ( "support", "Kundeservice", "Support" )
        , ( "operations", "Drift", "Operations" )
        , ( "finance", "Økonomi", "Finance" )
        , ( "people", "Personal", "People" )
        ]


types : Locale -> List (Select.Option String)
types l =
    [ Select.option "permanent" (words "Fast" "Permanent" l)
    , Select.option "fixed_term" (words "Midlertidig" "Fixed term" l)
    , Select.option "contractor" (words "Innleid" "Contractor" l)
    , Select.option "intern" (words "Praktikant" "Intern" l)
    ]


patterns : Locale -> List (Select.Option String)
patterns l =
    [ Select.option "12345" (words "Mandag til fredag" "Monday to Friday" l)
    , Select.option "1234" (words "Mandag til torsdag" "Monday to Thursday" l)
    , Select.option "123" (words "Mandag til onsdag" "Monday to Wednesday" l)
    , Select.option "135" (words "Mandag, onsdag og fredag" "Monday, Wednesday and Friday" l)
    ]



-- View


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (words "Ny ansatt" "New hire" (Ui.lang ctx))
            , PageHeader.subtitle (words "Person, stilling, lønn og kontroll i én forespørsel." "Person, job, pay and a check, saved in one request." (Ui.lang ctx))
            , PageHeader.backLink { href = Route.toPath Route.Directory, label = Ui.t ctx Copy.back }
            ]
            :: RemoteView.view [ RemoteView.id "new-hire", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                (Remote.map2 (\_ _ -> ()) model.departments model.locations)
                (\_ -> [ wizard ctx model ])
        )


wizard : Context -> Model -> Html Msg
wizard ctx model =
    let
        lang =
            Ui.lang ctx

        v =
            Form.bind lang FormMsg form model.form

        step =
            Form.currentStep form model.form |> Maybe.withDefault Person

        locations =
            Remote.toMaybe model.locations |> Maybe.withDefault []

        currencyOf =
            Form.get fields.location model.form
                |> Maybe.andThen (\key -> List.filter (\l -> String.fromInt l.id == key) locations |> List.head)
                |> Maybe.map .currency

        locationOptions =
            Remote.map (List.map (\l -> Select.option (String.fromInt l.id) l.name)) model.locations

        last =
            step == Review

        attrs =
            [ Select.settings ctx.settings ]

        stepBody =
            case step of
                Person ->
                    [ FormLayout.grid 2
                        [ Form.textInput v fields.firstName [ TextInput.settings ctx.settings ]
                        , Form.textInput v fields.lastName [ TextInput.settings ctx.settings ]
                        , Form.textInput v fields.email [ TextInput.settings ctx.settings ]
                        , Form.textInput v fields.phone [ TextInput.settings ctx.settings ]
                        , Form.datePicker v fields.birthDate [ DatePicker.settings ctx.settings ]
                        ]
                    ]

                Job ->
                    [ FormLayout.grid 2
                        [ Form.datePicker v fields.startDate [ DatePicker.settings ctx.settings ]
                        , Form.select v fields.department model.departments attrs
                        , Form.textInput v fields.title [ TextInput.settings ctx.settings ]
                        , Form.select v fields.jobFamily (Remote.Loaded (families lang)) attrs
                        , Form.numberInput v fields.level [ NumberInput.settings ctx.settings ]
                        , Form.select v fields.manager model.managers (Select.serverSearch :: attrs)
                        , Form.select v fields.location locationOptions attrs
                        , Form.select v fields.employmentType (Remote.Loaded (types lang)) attrs
                        , Form.numberInput v fields.fte [ NumberInput.settings ctx.settings ]
                        , Form.select v fields.workDays (Remote.Loaded (patterns lang)) attrs
                        ]
                    ]

                Pay ->
                    [ Text.muted (words "Lønnen er i valutaen til arbeidsstedet: " "The salary is in the currency of the location: " lang ++ Maybe.withDefault "-" currencyOf)
                    , FormLayout.grid 2
                        [ Form.numberInput v fields.salary [ NumberInput.settings ctx.settings ]
                        , Form.numberInput v fields.bonus [ NumberInput.settings ctx.settings ]
                        ]
                    , Form.checkbox v fields.outsideBand []
                    ]

                Review ->
                    [ review ctx model currencyOf ]

        stepper =
            Form.stepper v [ Stepper.ariaLabel (words "Trinn" "Steps" lang) ]
    in
    FormLayout.view [ FormLayout.id "new-hire-form", FormLayout.onSubmit Next, FormLayout.saving model.submitting, FormLayout.settings ctx.settings ]
        [ stepper
        , Form.summary v
        , case model.failure of
            Just message ->
                Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] message

            Nothing ->
                Html.text ""
        , Form.stepBody v stepBody
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ if step == Person then
                Button.view [ Button.secondary, Button.href (Link.internal (Route.toPath Route.Directory)), Button.settings ctx.settings ] (Ui.t ctx Copy.cancel)

              else
                Button.view [ Button.secondary, Button.id "hire-back", Button.onClick Previous, Button.settings ctx.settings ] (words "Tilbake" "Back" lang)
            , Layout.spacer
            , Button.view
                [ Button.primary
                , Button.submit
                , Button.id
                    (if last then
                        "hire-save"

                     else
                        "hire-next"
                    )
                , Button.loading model.submitting
                , Button.icon
                    (if last then
                        Icon.check

                     else
                        Icon.arrowRight
                    )
                , Button.settings ctx.settings
                ]
                (if last then
                    words "Opprett ansatt" "Create employee" lang

                 else
                    words "Neste" "Next" lang
                )
            ]
        ]


review : Context -> Model -> Maybe String -> Html Msg
review ctx model currency =
    let
        lang =
            Ui.lang ctx

        text field =
            String.trim (Form.get field model.form)

        pick field options =
            Form.get field model.form
                |> Maybe.map (\key -> List.filter (\o -> Select.optionValue o == key) options |> List.head |> Maybe.map Select.optionLabel |> Maybe.withDefault key)

        date field =
            Form.get field model.form |> Maybe.map (Format.date lang)

        number field =
            Form.get field model.form |> Maybe.map (round >> String.fromInt)

        departments =
            Remote.toMaybe model.departments |> Maybe.withDefault []

        locations =
            Remote.toMaybe model.locations |> Maybe.withDefault [] |> List.map (\l -> Select.option (String.fromInt l.id) l.name)

        manager =
            Form.get fields.manager model.form
                |> Maybe.map (\key -> Dict.get key model.names |> Maybe.withDefault key)

        edit step =
            Button.view [ Button.secondary, Button.small, Button.id ("edit-" ++ stepKey step), Button.onClick (GoTo step), Button.settings ctx.settings ] (words "Endre" "Edit" lang)

        section title step items =
            Card.view [ Card.title title, Card.actions [ edit step ] ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ] items ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ section (words "Person" "Person" lang)
            Person
            [ DescriptionList.text (words "Navn" "Name" lang) (text fields.firstName ++ " " ++ text fields.lastName)
            , DescriptionList.text (words "E-post" "Email" lang) (text fields.email)
            , DescriptionList.text (words "Telefon" "Phone" lang) (text fields.phone)
            , DescriptionList.maybe (words "Fødselsdato" "Birth date" lang) (date fields.birthDate)
            ]
        , section (words "Stilling" "Job" lang)
            Job
            [ DescriptionList.maybe (words "Startdato" "Start date" lang) (date fields.startDate)
            , DescriptionList.maybe (Copy.departmentName lang) (pick fields.department departments)
            , DescriptionList.text (Copy.jobTitle lang) (text fields.title)
            , DescriptionList.maybe (words "Stillingsfamilie" "Job family" lang) (pick fields.jobFamily (families lang))
            , DescriptionList.maybe (words "Nivå" "Level" lang) (number fields.level)
            , DescriptionList.maybe (Copy.manager lang) manager
            , DescriptionList.maybe (words "Arbeidssted" "Location" lang) (pick fields.location locations)
            , DescriptionList.maybe (words "Ansettelsesform" "Employment type" lang) (pick fields.employmentType (types lang))
            , DescriptionList.maybe (words "Stillingsprosent" "Employment share" lang) (number fields.fte |> Maybe.map (\n -> n ++ " %"))
            , DescriptionList.maybe (words "Arbeidsmønster" "Work pattern" lang) (pick fields.workDays (patterns lang))
            ]
        , section (words "Lønn" "Pay" lang)
            Pay
            [ DescriptionList.maybe (Copy.salary lang) (number fields.salary |> Maybe.map (\n -> n ++ " " ++ Maybe.withDefault "" currency))
            , DescriptionList.maybe (Copy.bonus lang) (number fields.bonus |> Maybe.map (\n -> n ++ " %"))
            ]
        , Text.muted (words "Vi oppretter ansatt, stillingspost, lønnspost og feriegrunnlag i ett steg." "Saving creates the person, the job and pay records and the vacation grant in one step." lang)
        ]


stepKey : Step -> String
stepKey step =
    case step of
        Person ->
            "person"

        Job ->
            "job"

        Pay ->
            "pay"

        Review ->
            "review"
