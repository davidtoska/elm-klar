module Page.ReviewCycleForm exposing (Model, Msg, init, isDirty, update, view)

{-| The cycle form (new, and edit while the cycle is a draft). The audience is a
`RuleBuilder` over the filters of the employee list; the number beside it is the total of
`GET /api/employees` for the same query, and the stored audience is read back as text.
-}

import Api exposing (Failure)
import Api.Review as Review exposing (Cycle)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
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
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui
import Ui.Conflict as Conflict
import Url.Builder


type alias Fields =
    { name : Form.Field String
    , periodFrom : Form.Field (Maybe Date)
    , periodTo : Form.Field (Maybe Date)
    , selfDue : Form.Field (Maybe Date)
    , managerDue : Form.Field (Maybe Date)
    , calibrationDue : Form.Field (Maybe Date)
    }


type alias Values =
    { name : String
    , periodFrom : Date
    , periodTo : Date
    , selfDue : Date
    , managerDue : Date
    , calibrationDue : Date
    }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    let
        date nb label key =
            Spec.date label |> Spec.label (words nb label) |> Spec.required |> Spec.serverKey key
    in
    Spec.define "review-cycle" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (words "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (date "Perioden starter" "Period from" "periodFrom")
        |> Spec.with (date "Perioden slutter" "Period to" "periodTo")
        |> Spec.with (date "Frist for egenvurdering" "Self reviews due" "selfDue")
        |> Spec.with (date "Frist for ledervurdering" "Manager reviews due" "managerDue")
        |> Spec.with (date "Frist for kalibrering" "Calibration due" "calibrationDue")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { id : Maybe Int
    , source : Remote (Maybe Cycle)
    , form : Form.State ()
    , rules : RuleBuilder.State
    , departments : List ( String, String )
    , count : Remote Int
    , asked : String
    , saved : String
    , conflict : Maybe (List Conflict.Change)
    , writes : Api.Writes
    }


type Msg
    = FormMsg Form.Msg
    | RulesMsg RuleBuilder.Msg
    | GotCycle (Result Failure Cycle)
    | GotDepartments (Result Failure (List Api.Department))
    | GotCount String (Result Failure Int)
    | Save
    | Replied Submission.Ticket (Result Failure Cycle)
    | RetryCount
    | NoOp


init : Context -> Maybe Int -> ( Model, Cmd Msg )
init ctx id =
    let
        model =
            { id = id
            , source =
                case id of
                    Just _ ->
                        Remote.Loading

                    Nothing ->
                        Remote.Loaded Nothing
            , form = Form.init form
            , rules = RuleBuilder.init "review-audience"
            , departments = []
            , count = Remote.Loading
            , asked = ""
            , saved = ""
            , conflict = Nothing
            , writes = Api.noWrites
            }
    in
    ( model
    , Cmd.batch
        [ Api.get (Ui.lang ctx) "/api/departments" Api.departmentsDecoder GotDepartments
        , case id of
            Just n ->
                Api.get (Ui.lang ctx) ("/api/review-cycles/" ++ String.fromInt n) (D.field "cycle" Review.cycleDecoder) GotCycle

            Nothing ->
                askCount ctx ""
        ]
    )


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form || model.asked /= model.saved


audienceFields : Context -> Model -> List (Rule.Field ())
audienceFields ctx model =
    Review.audienceFields (Ui.lang ctx) model.departments


audienceProblem : Context -> Model -> Maybe String
audienceProblem ctx model =
    Review.audienceProblem (Ui.lang ctx) (audienceFields ctx model) (RuleBuilder.rule model.rules)


query : Context -> Model -> String
query ctx model =
    Review.audienceQuery (audienceFields ctx model) (RuleBuilder.rule model.rules)


askCount : Context -> String -> Cmd Msg
askCount ctx q =
    Api.get (Ui.lang ctx)
        -- the people who get forms: those of the filter who are employed today
        (Url.Builder.absolute [ "api", "review-cycles", "audience" ] [ Url.Builder.string "audience" q ])
        (D.field "total" D.int)
        (GotCount q)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        RulesMsg inner ->
            let
                ( rules, cmd ) =
                    RuleBuilder.update inner model.rules

                next =
                    { model | rules = rules }

                q =
                    query ctx next
            in
            if q /= model.asked then
                ( { next | asked = q, count = Remote.refresh model.count }, Cmd.batch [ Cmd.map RulesMsg cmd, askCount ctx q ], [] )

            else
                ( next, Cmd.map RulesMsg cmd, [] )

        GotDepartments result ->
            case result of
                Ok list ->
                    ( { model | departments = List.map (\d -> ( String.fromInt d.id, String.repeat d.depth "  " ++ d.name )) list }, Cmd.none, [] )

                Err failure ->
                    ( model, Cmd.none, ended failure )

        GotCycle result ->
            case result of
                Ok c ->
                    ( { model | source = Remote.Loaded (Just c), form = fill c model.form, conflict = Nothing, rules = RuleBuilder.setRule (Review.audienceRule c.audience) model.rules, asked = c.audience, saved = c.audience }
                    , askCount ctx c.audience
                    , []
                    )

                Err failure ->
                    ( { model | source = Remote.Failed (Api.toProblem failure) }, Cmd.none, ended failure )

        GotCount asked result ->
            if asked /= model.asked then
                ( model, Cmd.none, [] )

            else
                ( { model | count = Ui.settle model.count result }, Cmd.none, [] )

        RetryCount ->
            ( { model | count = Remote.refresh model.count }, askCount ctx model.asked, [] )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, [] )

            else
                let
                    attempt =
                        Form.submit (Ui.lang ctx) form model.form

                    audienceFine =
                        List.isEmpty (RuleBuilder.issues (Ui.lang ctx) (audienceFields ctx model) model.rules) && audienceProblem ctx model == Nothing

                    marked =
                        { model | rules = RuleBuilder.showIssues model.rules }
                in
                case ( attempt.request, audienceFine ) of
                    ( Just _, False ) ->
                        -- A condition that is left out would send the forms to more people than it names.
                        ( marked, Cmd.map RulesMsg (RuleBuilder.focusIssue (audienceFields ctx model) model.rules), [] )

                    ( Just request, True ) ->
                        let
                            payload =
                                body (query ctx model) (Remote.toMaybe model.source |> Maybe.andThen identity) request.values

                            ( method, path ) =
                                case model.id of
                                    Just n ->
                                        ( "PUT", "/api/review-cycles/" ++ String.fromInt n )

                                    Nothing ->
                                        ( "POST", "/api/review-cycles" )

                            ( key, writes ) =
                                Api.keyFor ctx.keySeed "review-cycle" payload model.writes
                        in
                        ( { model | form = attempt.state, writes = writes }
                        , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Api.send (Ui.lang ctx) method path key payload Review.cycleDecoder (Replied request.ticket) ]
                        , []
                        )

                    ( Nothing, _ ) ->
                        ( { marked | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Replied ticket result ->
            let
                writes =
                    Api.settleWrite result model.writes

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Ui.pick ctx "Lagret." "Saved.") |> Result.mapError Api.toSubmission) form model.form
            in
            case result of
                Ok c ->
                    ( { model | form = Form.markClean state, writes = writes, saved = model.asked }, Cmd.map FormMsg cmd, [ Go (Route.ReviewCycle c.id) ] )

                Err failure ->
                    case ( Remote.toMaybe model.source |> Maybe.andThen identity, Api.current Review.cycleDecoder failure ) of
                        ( Just old, Just c ) ->
                            conflicted ctx old c { model | form = state, writes = writes }

                        _ ->
                            ( { model | form = state, writes = writes, conflict = Nothing }, Cmd.map FormMsg cmd, ended failure )

        NoOp ->
            ( model, Cmd.none, [] )


{-| The form as the cycle stands on the server: nothing typed.
-}
fill : Cycle -> Form.State () -> Form.State ()
fill c state =
    state
        |> Form.set fields.name c.name
        |> Form.set fields.periodFrom (Date.fromIso c.periodFrom)
        |> Form.set fields.periodTo (Date.fromIso c.periodTo)
        |> Form.set fields.selfDue (Date.fromIso c.selfDue)
        |> Form.set fields.managerDue (Date.fromIso c.managerDue)
        |> Form.set fields.calibrationDue (Date.fromIso c.calibrationDue)
        |> Form.markClean


{-| Somebody else saved the cycle first: go on from the cycle as it is now, with what was typed
here on top.
-}
conflicted : Context -> Cycle -> Cycle -> Model -> ( Model, Cmd Msg, List Out )
conflicted ctx old c model =
    let
        date nb en control =
            Conflict.field (Ui.pick ctx nb en)
                { get = .form >> Form.get control
                , set = \x v -> { v | form = Form.set control x v.form }
                , text = Maybe.map (Date.toIso >> Ui.day ctx) >> Maybe.withDefault ""
                }

        found =
            Conflict.merge
                [ Conflict.field (Ui.pick ctx "Navn" "Name") { get = .form >> Form.get fields.name, set = \x v -> { v | form = Form.set fields.name x v.form }, text = identity }
                , date "Perioden starter" "Period from" fields.periodFrom
                , date "Perioden slutter" "Period to" fields.periodTo
                , date "Frist for egenvurdering" "Self reviews due" fields.selfDue
                , date "Frist for ledervurdering" "Manager reviews due" fields.managerDue
                , date "Frist for kalibrering" "Calibration due" fields.calibrationDue
                , Conflict.field (Ui.pick ctx "Målgruppe" "Audience")
                    { get = .audience, set = \x v -> { v | audience = x }, text = Review.audienceRule >> describe ctx (audienceFields ctx model) }
                ]
                { base = { form = fill old (Form.init form), audience = old.audience }
                , mine = { form = model.form, audience = model.asked }
                , theirs = { form = fill c model.form, audience = c.audience }
                }

        merged =
            { model | source = Remote.Loaded (Just c), form = found.merged.form, saved = c.audience, conflict = Just found.changes }

        said =
            Klar.focus "review-cycle-conflict" NoOp
    in
    if found.merged.audience == model.asked then
        ( merged, said, [] )

    else
        ( { merged | rules = RuleBuilder.setRule (Review.audienceRule found.merged.audience) model.rules, asked = found.merged.audience, count = Remote.refresh model.count }
        , Cmd.batch [ said, askCount ctx found.merged.audience ]
        , []
        )


ended : Failure -> List Out
ended failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


body : String -> Maybe Cycle -> Values -> E.Value
body audience source v =
    E.object
        [ ( "name", E.string v.name )
        , ( "periodFrom", E.string (Date.toIso v.periodFrom) )
        , ( "periodTo", E.string (Date.toIso v.periodTo) )
        , ( "selfDue", E.string (Date.toIso v.selfDue) )
        , ( "managerDue", E.string (Date.toIso v.managerDue) )
        , ( "calibrationDue", E.string (Date.toIso v.calibrationDue) )
        , ( "audience", E.string audience )
        , ( "version", E.int (source |> Maybe.map .version |> Maybe.withDefault 0) )
        ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        title =
            case model.id of
                Just _ ->
                    t "Endre vurderingssyklus" "Edit review cycle"

                Nothing ->
                    t "Ny vurderingssyklus" "New review cycle"
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view [ PageHeader.title title, PageHeader.backLink { href = Route.href Route.Reviews, label = t "Vurderinger" "Reviews" } ]
            :: Ui.block ctx RetryCount "review-cycle-form" model.source (\source -> [ formView ctx model source ])
        )


formView : Context -> Model -> Maybe Cycle -> Html Msg
formView ctx model source =
    let
        t =
            Ui.pick ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        locked =
            source |> Maybe.map (\c -> c.status /= "draft") |> Maybe.withDefault False

        fieldList =
            audienceFields ctx model

        rule =
            RuleBuilder.rule model.rules

        problem =
            audienceProblem ctx model

        date field =
            Form.datePicker v field [ DatePicker.disabled locked, DatePicker.settings ctx.settings ]
    in
    FormLayout.view [ FormLayout.id "review-cycle", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Conflict.view ctx "review-cycle-conflict" model.conflict
        , Form.summary v
        , if locked then
            Alert.view [ Alert.tone Theme.Warning, Alert.id "cycle-locked", Alert.settings ctx.settings ] (t "Syklusen er startet og kan ikke endres." "The cycle has started and can no longer be edited.")

          else
            Html.text ""
        , FormLayout.section (t "Syklus" "Cycle")
            ""
            [ Form.textInput v fields.name [ TextInput.disabled locked, TextInput.settings ctx.settings ]
            , FormLayout.grid 2 [ date fields.periodFrom, date fields.periodTo ]
            , FormLayout.grid 3 [ date fields.selfDue, date fields.managerDue, date fields.calibrationDue ]
            ]
        , FormLayout.section (t "Målgruppe" "Audience")
            (t "Alle aktive personer som passer til filteret får skjemaer når syklusen starter." "Every active person the filter matches gets forms when the cycle starts.")
            [ RuleBuilder.view RulesMsg
                ([ RuleBuilder.fields fieldList

                 -- the stored audience has no "not" and no groups in groups
                 , RuleBuilder.noNegation
                 , RuleBuilder.maxDepth 1
                 , RuleBuilder.errorMaybe problem
                 , RuleBuilder.ariaLabel (t "Målgruppe" "Audience")
                 , RuleBuilder.emptyText (t "Alle ansatte" "Everyone")
                 , RuleBuilder.settings ctx.settings
                 ]
                    ++ (if problem == Nothing then
                            [ RuleBuilder.matchCount model.count, RuleBuilder.onRetry RetryCount ]

                        else
                            []
                       )
                )
                model.rules
            , Text.muted (t "Målgruppen: " "Audience: " ++ describe ctx fieldList rule)
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (isDirty model)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal (Route.href Route.Reviews)), Button.settings ctx.settings ] (t "Avbryt" "Cancel")
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "save-cycle", Button.disabled locked, Button.loading saving, Button.settings ctx.settings ] (t "Lagre" "Save")
            ]
        ]


describe : Context -> List (Rule.Field ()) -> Rule.Rule -> String
describe ctx fieldList rule =
    if Rule.isEmpty (Rule.settled fieldList rule) then
        Ui.pick ctx "alle ansatte" "everyone"

    else
        Rule.describe (Ui.lang ctx) fieldList rule
