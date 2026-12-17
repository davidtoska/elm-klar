module Page.ProjectNew exposing
    ( Model
    , Msg
    , init
    , update
    , view
    )

{-| The new-project wizard (screen 10, recipe 5): basics (key with a "key is taken" check while
typing, name, description, visibility), the workflow template (three radio cards, each previewed
as a diagram in the creator's language), members and lead, and a review step. The last
`advance` has no ticket, so the page keeps its own `FormLayout.Status`.
-}

import Api exposing (Failure, ProjectDetail)
import Api.Workflow as Flow exposing (Template)
import Context exposing (Context)
import Copy
import Copy.Project as CopyProject
import Copy.Workflow as W
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.StateMachine as Machine
import Klar.Stepper as Stepper
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Transfer as Transfer
import Klar.Validate as Validate
import Page.Projects.Event as Event exposing (Event)
import Workflow


type Step
    = Basics
    | TemplateStep
    | Members
    | Review


type alias Fields =
    { key : Form.Field String
    , name : Form.Field String
    , description : Form.Field String
    , visibility : Form.Field (Maybe String)
    , template : Form.Field (Maybe String)
    , members : Form.Field (List Int)
    , lead : Form.Field (Maybe Int)
    }


type alias Values =
    { key : String
    , name : String
    , description : Maybe String
    , visibility : String
    , template : String
    , members : List Int
    , lead : Maybe Int
    }


form : Locale -> Form.Form Step Fields Values
form l =
    Spec.define "project" Fields Values
        |> Spec.step Basics (W.basics l)
        |> Spec.with (Spec.text (Copy.key l) |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 6 ])
        |> Spec.with (Spec.text (Copy.name l) |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text (Copy.description l) |> Spec.rules [ Validate.maxLength 2000 ])
        |> Spec.with (Spec.choice Ids.string (W.visibility l) |> Spec.required)
        |> Spec.step TemplateStep (W.templateStep l)
        |> Spec.with (Spec.choice Ids.string (W.template l) |> Spec.required)
        |> Spec.step Members (W.membersStep l)
        |> Spec.with (Spec.choices Ids.int (W.membersStep l))
        |> Spec.with (Spec.choice Ids.int (CopyProject.lead l) |> Spec.serverKey "leadId")
        |> Spec.step Review (W.review l)
        |> Spec.build


type alias Model =
    { locale : Locale
    , form : Form.State Step
    , users : Remote (List (Select.Option Int))
    , templates : Remote (List Template)
    , status : FormLayout.Status
    , keys : Api.KeyBook
    }


type Msg
    = GotUsers (Result Failure (List Api.User))
    | GotTemplates (Result Failure (List Template))
    | FormMsg Form.Msg
    | KeyAnswered String (Result Failure Bool)
    | Next
    | Previous
    | GoTo Step
    | Replied (Result Failure ProjectDetail)
    | Reload


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        l =
            Settings.locale ctx.settings

        f =
            form l

        fields =
            Form.fields f
    in
    load
        { locale = l
        , form =
            Form.init f
                |> Form.set fields.visibility (Just "workspace")
                |> Form.set fields.template (Just "scrum")
        , users = Remote.NotAsked
        , templates = Remote.NotAsked
        , status = FormLayout.Idle
        , keys = Api.newKeyBook ctx.keySeed
        }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | users = Remote.refresh model.users, templates = Remote.refresh model.templates }
    , Cmd.batch
        [ Api.get "users" Api.usersDecoder GotUsers
        , Api.sendIn (Locale.toCode model.locale) { method = "GET", path = "workflow-templates", body = Nothing, key = Nothing } Flow.templatesDecoder GotTemplates
        ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update _ msg model =
    let
        f =
            form model.locale

        fields =
            Form.fields f
    in
    case msg of
        Reload ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        GotUsers result ->
            ( { model
                | users =
                    Remote.settle model.users
                        (result |> Result.map (List.filter .active >> List.map (\u -> Select.option u.id u.name)) |> Result.mapError Api.failureProblem)
              }
            , Cmd.none
            , expired result
            )

        GotTemplates result ->
            ( { model | templates = Remote.settle model.templates (Result.mapError Api.failureProblem result) }, Cmd.none, expired result )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update f inner model.form

                key =
                    String.toUpper (String.trim (Form.get fields.key state))
            in
            if key /= String.toUpper (String.trim (Form.get fields.key model.form)) && String.length key >= 2 then
                ( { model | form = Form.awaiting fields.key state }
                , Cmd.batch [ Cmd.map FormMsg cmd, Api.get ("projects/key-free?key=" ++ key) Flow.keyFreeDecoder (KeyAnswered (String.trim (Form.get fields.key state))) ]
                , Nothing
                )

            else
                ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        KeyAnswered key (Ok False) ->
            ( { model | form = Form.answered fields.key key (Err (W.keyTaken model.locale)) model.form }, Cmd.none, Nothing )

        KeyAnswered key _ ->
            -- A failed question is no refusal: the save asks the server again.
            ( { model | form = Form.answered fields.key key (Ok ()) model.form }, Cmd.none, Nothing )

        Previous ->
            let
                ( state, cmd ) =
                    Form.back f model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        GoTo step ->
            let
                ( state, cmd ) =
                    Form.goTo f step model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        Next ->
            if model.status == FormLayout.Submitting then
                ( model, Cmd.none, Nothing )

            else
                let
                    next =
                        Form.advance f model.form
                in
                case next.submit of
                    Nothing ->
                        ( { model | form = next.state }, Cmd.map FormMsg next.cmd, Nothing )

                    Just values ->
                        let
                            body =
                                encode values

                            ( key, keys ) =
                                Api.keyFor body model.keys
                        in
                        ( { model | form = next.state, keys = keys, status = FormLayout.Submitting }
                        , Cmd.batch
                            [ Cmd.map FormMsg next.cmd
                            , Api.sendIn (Locale.toCode model.locale) { method = "POST", path = "projects", body = Just body, key = Just key } Api.projectDetailDecoder Replied
                            ]
                        , Nothing
                        )

        Replied (Ok detail) ->
            ( { model | status = FormLayout.Idle, keys = Api.keyDone model.keys }, Cmd.none, Just (Event.Saved detail) )

        Replied (Err failure) ->
            if failure.status == 422 && not (Dict.isEmpty failure.fields) then
                let
                    ( state, cmd ) =
                        Form.rejected (List.map (problemOf f) (Dict.toList failure.fields)) f model.form
                in
                ( { model | form = state, status = FormLayout.Idle }, Cmd.map FormMsg cmd, Nothing )

            else
                ( { model | status = FormLayout.Failed (Api.failureProblem failure) }
                , Cmd.none
                , if failure.status == 401 then
                    Just Event.Expired

                  else
                    Nothing
                )


problemOf : Form.Form Step Fields Values -> ( String, String ) -> Form.Problem Step
problemOf f ( field, message ) =
    let
        fields =
            Form.fields f

        at domId step =
            { field = domId, label = field, message = message, step = Just step }
    in
    case field of
        "key" ->
            at (Form.domId fields.key) Basics

        "name" ->
            at (Form.domId fields.name) Basics

        "description" ->
            at (Form.domId fields.description) Basics

        "visibility" ->
            at (Form.domId fields.visibility) Basics

        "template" ->
            at (Form.domId fields.template) TemplateStep

        "leadId" ->
            at (Form.domId fields.lead) Members

        _ ->
            at (Form.domId fields.members) Members


expired : Result Failure a -> Maybe Event
expired result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Event.Expired

            else
                Nothing

        Ok _ ->
            Nothing


encode : Values -> E.Value
encode v =
    E.object
        [ ( "key", E.string (String.toUpper (String.trim v.key)) )
        , ( "name", E.string v.name )
        , ( "description", E.string (Maybe.withDefault "" v.description) )
        , ( "visibility", E.string v.visibility )
        , ( "template", E.string v.template )
        , ( "members", E.list E.int v.members )
        , ( "leadId", Maybe.map E.int v.lead |> Maybe.withDefault E.null )
        ]



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        l =
            model.locale

        f =
            form l

        fields =
            Form.fields f

        v =
            Form.bind l FormMsg f model.form

        step =
            Form.currentStep f model.form

        isReview =
            step == Just Review
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (CopyProject.newProject l), PageHeader.backLink { href = "/projects", label = Copy.cancel l } ]
        , FormLayout.view [ FormLayout.id "project-form", FormLayout.onSubmit Next, FormLayout.saving (model.status == FormLayout.Submitting) ]
            [ Form.stepper v [ Stepper.ariaLabel (W.steps l) ]
            , Form.summary v
            , Form.stepBody v
                (case step of
                    Just Basics ->
                        [ FormLayout.grid 2
                            [ Form.textInput v fields.key [ TextInput.label (Copy.key l), TextInput.hint (CopyProject.keyHint l) ]
                            , Form.textInput v fields.name [ TextInput.label (Copy.name l) ]
                            , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.label (Copy.description l), TextArea.rows 3 ])
                            , Form.segmented v fields.visibility (visibilities l) [ SegmentedControl.label (W.visibility l), SegmentedControl.settings settings ]
                            ]
                        ]

                    Just TemplateStep ->
                        RemoteView.view [ RemoteView.id "templates", RemoteView.onRetry Reload, RemoteView.settings settings ]
                            model.templates
                            (\list ->
                                [ Form.radio v
                                    fields.template
                                    (List.map (\t -> Select.option t.key t.name |> Select.withDescription t.description) list)
                                    [ Radio.label (W.template l), Radio.hint (W.templateHint l) ]
                                , preview settings (Form.get fields.template model.form) list
                                ]
                            )

                    Just Members ->
                        [ Form.transfer v fields.members model.users [ Transfer.label (W.membersStep l), Transfer.hint (W.membersHint l), Transfer.onRetry Reload, Transfer.settings settings ]
                        , Form.select v fields.lead model.users [ Select.label (CopyProject.lead l), Select.clearable, Select.placeholder (CopyProject.noLead l), Select.settings settings ]
                        ]

                    _ ->
                        [ reviewList ctx model fields ]
                )
            , FormLayout.actions
                [ FormLayout.status [ FormLayout.onRetry Next ] model.status
                , if step == Just Basics then
                    Html.text ""

                  else
                    Button.view [ Button.id "wizard-back", Button.onClick Previous, Button.settings settings ] (W.previous l)
                , Layout.spacer
                , Button.view [ Button.id "wizard-next", Button.primary, Button.submit, Button.loading (model.status == FormLayout.Submitting), Button.settings settings ]
                    (if isReview then
                        W.created l

                     else
                        W.next l
                    )
                ]
            ]
        ]


visibilities : Locale -> List (Select.Option String)
visibilities l =
    [ Select.option "workspace" (Copy.pick l "Workspace" "Arbeidsområde"), Select.option "private" (Copy.pick l "Private" "Privat") ]


preview : Settings.Settings -> Maybe String -> List Template -> Html Msg
preview settings chosen list =
    case List.filter (\t -> Just t.key == chosen) list |> List.head of
        Just t ->
            let
                current =
                    List.filter .initial t.flow.statuses |> List.head |> Maybe.map .key |> Maybe.withDefault ""

                machine =
                    Workflow.toMachine (Settings.locale settings)
                        { mode = t.flow.mode
                        , statuses = List.map (\s -> { key = s.key, name = s.name, category = s.category }) t.flow.statuses
                        , transitions = t.flow.transitions
                        , current = current
                        }
            in
            Machine.view [ Machine.id "template-preview", Machine.settings settings ] { machine | transitions = allArrows t }

        Nothing ->
            Html.text ""


allArrows : Template -> List (Machine.Transition String Workflow.Event)
allArrows t =
    List.map (\tr -> { from = tr.from, to = tr.to, event = Workflow.MoveTo tr.to, label = tr.name }) t.flow.transitions


reviewList : Context -> Model -> Fields -> Html Msg
reviewList ctx model fields =
    let
        l =
            model.locale

        nameOf id =
            Remote.toMaybe model.users
                |> Maybe.withDefault []
                |> List.filter (\o -> Select.optionValue o == id)
                |> List.head
                |> Maybe.map Select.optionLabel
                |> Maybe.withDefault ""

        templateName =
            Remote.toMaybe model.templates
                |> Maybe.withDefault []
                |> List.filter (\t -> Just t.key == Form.get fields.template model.form)
                |> List.head
                |> Maybe.map .name
                |> Maybe.withDefault ""

        row label value step =
            DescriptionList.html label (Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Html.text value, Button.view [ Button.onClick (GoTo step), Button.small, Button.settings ctx.settings ] (W.edit l ++ " " ++ String.toLower label) ])
    in
    Layout.stack [ Layout.gap 3 ]
        [ Html.p [] [ Html.text (W.checkValues l) ]
        , DescriptionList.view [ DescriptionList.settings ctx.settings ]
            [ row (Copy.key l) (String.toUpper (Form.get fields.key model.form)) Basics
            , row (Copy.name l) (Form.get fields.name model.form) Basics
            , row (W.template l) templateName TemplateStep
            , row (W.membersStep l) (String.join ", " (List.map nameOf (Form.get fields.members model.form))) Members
            , row (CopyProject.lead l) (Maybe.map nameOf (Form.get fields.lead model.form) |> Maybe.withDefault (CopyProject.noLead l)) Members
            ]
        ]
