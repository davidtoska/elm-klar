module Page.ProjectNew exposing
    ( Model
    , Msg
    , init
    , isDirty
    , typed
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
import Json.Decode as D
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
import Url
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


form : Form.Form Step Fields Values
form =
    Spec.define "project" Fields Values
        |> Spec.step Basics W.basics
        |> Spec.with (Spec.text "Key" |> Spec.label Copy.key |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 6 ])
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text "Description" |> Spec.label Copy.description |> Spec.rules [ Validate.maxLength 2000 ])
        |> Spec.with (Spec.choice Ids.string "Visibility" |> Spec.label W.visibility |> Spec.required)
        |> Spec.step TemplateStep W.templateStep
        |> Spec.with (Spec.choice Ids.string "Template" |> Spec.label W.template |> Spec.required)
        |> Spec.step Members W.membersStep
        |> Spec.with (Spec.choices Ids.int "Members" |> Spec.label W.membersStep)
        |> Spec.with (Spec.choice Ids.int "Lead" |> Spec.label CopyProject.lead |> Spec.serverKey "leadId")
        |> Spec.step Review W.review
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { form : Form.State Step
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


init : Context -> Maybe E.Value -> ( Model, Cmd Msg )
init ctx draft =
    load ctx
        { form =
            Form.init form
                |> Form.set fields.visibility (Just "workspace")
                |> Form.set fields.template (Just "scrum")
                |> Form.markClean
                |> applyDraft draft
        , users = Remote.NotAsked
        , templates = Remote.NotAsked
        , status = FormLayout.Idle
        , keys = Api.newKeyBook ctx.keySeed
        }


{-| Whether something was typed or chosen, for the leave guard.
-}
isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| The answers so far, kept across a lost session.
-}
typed : Model -> Maybe E.Value
typed model =
    let
        choice encoder field =
            Maybe.map encoder (Form.get field model.form) |> Maybe.withDefault E.null
    in
    if isDirty model then
        Just
            (E.object
                [ ( "key", E.string (Form.get fields.key model.form) )
                , ( "name", E.string (Form.get fields.name model.form) )
                , ( "description", E.string (Form.get fields.description model.form) )
                , ( "visibility", choice E.string fields.visibility )
                , ( "template", choice E.string fields.template )
                , ( "members", E.list E.int (Form.get fields.members model.form) )
                , ( "lead", choice E.int fields.lead )
                ]
            )

    else
        Nothing


applyDraft : Maybe E.Value -> Form.State Step -> Form.State Step
applyDraft draft state =
    let
        put name decoder field s =
            case Maybe.map (D.decodeValue (D.field name decoder)) draft of
                Just (Ok value) ->
                    Form.set field value s

                _ ->
                    s
    in
    state
        |> put "key" D.string fields.key
        |> put "name" D.string fields.name
        |> put "description" D.string fields.description
        |> put "visibility" (D.nullable D.string) fields.visibility
        |> put "template" (D.nullable D.string) fields.template
        |> put "members" (D.list D.int) fields.members
        |> put "lead" (D.nullable D.int) fields.lead


load : Context -> Model -> ( Model, Cmd Msg )
load ctx model =
    ( { model | users = Remote.refresh model.users, templates = Remote.refresh model.templates }
    , Cmd.batch
        [ Api.get "users" Api.usersDecoder GotUsers
        , Api.sendIn (languageOf ctx) { method = "GET", path = "workflow-templates", body = Nothing, key = Nothing } Flow.templatesDecoder GotTemplates
        ]
    )


languageOf : Context -> String
languageOf ctx =
    Locale.toCode (Settings.locale ctx.settings)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    case msg of
        Reload ->
            let
                ( next, cmd ) =
                    load ctx model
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
                    Form.update form inner model.form

                text =
                    Form.get fields.key state

                key =
                    String.toUpper (String.trim text)
            in
            -- Every new text asks, also one that only differs in case: the last answer went with the old text.
            if text /= Form.get fields.key model.form && String.length key >= 2 then
                ( { model | form = Form.awaiting fields.key state }
                , Cmd.batch [ Cmd.map FormMsg cmd, Api.get ("projects/key-free?key=" ++ Url.percentEncode key) Flow.keyFreeDecoder (KeyAnswered text) ]
                , Nothing
                )

            else
                ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        KeyAnswered key (Ok False) ->
            ( { model | form = Form.answered fields.key key (Err (W.keyTaken (Settings.locale ctx.settings))) model.form }, Cmd.none, Nothing )

        KeyAnswered key _ ->
            -- A failed question is no refusal: the save asks the server again.
            ( { model | form = Form.answered fields.key key (Ok ()) model.form }, Cmd.none, Nothing )

        Previous ->
            let
                ( state, cmd ) =
                    Form.back form model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        GoTo step ->
            let
                ( state, cmd ) =
                    Form.goTo form step model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        Next ->
            if model.status == FormLayout.Submitting then
                ( model, Cmd.none, Nothing )

            else
                let
                    next =
                        Form.advance form model.form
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
                            , Api.sendIn (languageOf ctx) { method = "POST", path = "projects", body = Just body, key = Just key } Api.projectDetailDecoder Replied
                            ]
                        , Nothing
                        )

        Replied (Ok detail) ->
            ( { model | status = FormLayout.Idle, form = Form.markClean model.form, keys = Api.keyDone model.keys }, Cmd.none, Just (Event.Saved detail) )

        Replied (Err failure) ->
            if failure.status == 422 && not (Dict.isEmpty failure.fields) then
                let
                    ( state, cmd ) =
                        Form.rejected (List.map problemOf (Dict.toList failure.fields)) form model.form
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


problemOf : ( String, String ) -> Form.Problem Step
problemOf ( field, message ) =
    let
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
            Settings.locale settings

        v =
            Form.bind l FormMsg form model.form

        step =
            Form.currentStep form model.form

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
                            [ Form.textInput v fields.key [ TextInput.hint (CopyProject.keyHint l) ]
                            , Form.textInput v fields.name []
                            , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.rows 3 ])
                            , Form.segmented v fields.visibility (visibilities l) [ SegmentedControl.settings settings ]
                            ]
                        ]

                    Just TemplateStep ->
                        RemoteView.view [ RemoteView.id "templates", RemoteView.onRetry Reload, RemoteView.settings settings ]
                            model.templates
                            (\list ->
                                [ Form.radio v
                                    fields.template
                                    (List.map (\t -> Select.option t.key t.name |> Select.withDescription t.description) list)
                                    [ Radio.hint (W.templateHint l) ]
                                , preview settings (Form.get fields.template model.form) list
                                ]
                            )

                    Just Members ->
                        [ Form.transfer v fields.members model.users [ Transfer.hint (W.membersHint l), Transfer.onRetry Reload, Transfer.settings settings ]
                        , Form.select v fields.lead model.users [ Select.clearable, Select.placeholder (CopyProject.noLead l), Select.settings settings ]
                        ]

                    _ ->
                        [ reviewList ctx model ]
                )
            , FormLayout.actions
                [ FormLayout.status [ FormLayout.onRetry Next, FormLayout.settings ctx.settings ] model.status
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


visibilityName : Locale -> String -> String
visibilityName l value =
    if value == "private" then
        Copy.pick l "Private" "Privat"

    else
        Copy.pick l "Workspace" "Arbeidsområde"


visibilities : Locale -> List (Select.Option String)
visibilities l =
    [ Select.option "workspace" (visibilityName l "workspace"), Select.option "private" (visibilityName l "private") ]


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


reviewList : Context -> Model -> Html Msg
reviewList ctx model =
    let
        l =
            Settings.locale ctx.settings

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

        orNone none value =
            if String.trim value == "" then
                none

            else
                value

        row label value step =
            DescriptionList.html label (Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Html.text value, Button.view [ Button.onClick (GoTo step), Button.small, Button.settings ctx.settings ] (W.edit l ++ " " ++ String.toLower label) ])
    in
    Layout.stack [ Layout.gap 3 ]
        [ Html.p [] [ Html.text (W.checkValues l) ]
        , DescriptionList.view [ DescriptionList.settings ctx.settings ]
            [ row (Copy.key l) (String.toUpper (Form.get fields.key model.form)) Basics
            , row (Copy.name l) (Form.get fields.name model.form) Basics
            , row (Copy.description l) (orNone "–" (Form.get fields.description model.form)) Basics
            , row (W.visibility l) (visibilityName l (Form.get fields.visibility model.form |> Maybe.withDefault "workspace")) Basics
            , row (W.template l) templateName TemplateStep
            , row (W.membersStep l) (orNone (CopyProject.noMembers l) (String.join ", " (List.map nameOf (Form.get fields.members model.form)))) Members
            , row (CopyProject.lead l) (Maybe.map nameOf (Form.get fields.lead model.form) |> Maybe.withDefault (CopyProject.noLead l)) Members
            ]
        ]
