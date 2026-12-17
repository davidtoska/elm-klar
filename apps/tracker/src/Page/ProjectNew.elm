module Page.ProjectNew exposing
    ( Model
    , Msg
    , init
    , update
    , view
    )

{-| The create form of S2b, moved as it is (S22 replaces it by the wizard): key, name,
description and lead.
-}

import Api exposing (Failure, ProjectDetail)
import Context exposing (Context)
import Copy
import Copy.Project as Copy
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Page.Projects.Event as Event exposing (Event)


type alias Fields =
    { key : Form.Field String
    , name : Form.Field String
    , description : Form.Field String
    , lead : Form.Field (Maybe Int)
    }


type alias Values =
    { key : String
    , name : String
    , description : Maybe String
    , lead : Maybe Int
    }


form : Form.Form () Fields Values
form =
    Spec.define "project" Fields Values
        |> Spec.with (Spec.text "Key" |> Spec.required |> Spec.rules [ Validate.maxLength 6 ])
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text "Description" |> Spec.rules [ Validate.maxLength 2000 ])
        |> Spec.with (Spec.choice Ids.int "Lead" |> Spec.serverKey "leadId")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { users : Remote (List (Select.Option Int))
    , form : Form.State ()
    , keys : Api.KeyBook
    }


type Msg
    = GotUsers (Result Failure (List Api.User))
    | FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (Result Failure ProjectDetail)
    | Reload


init : Context -> ( Model, Cmd Msg )
init ctx =
    load { users = Remote.NotAsked, form = Form.init form, keys = Api.newKeyBook ctx.keySeed }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | users = Remote.refresh model.users }, Api.get "users" Api.usersDecoder GotUsers )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update { settings } msg model =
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
                        (result |> Result.map (List.map (\u -> Select.option u.id u.name)) |> Result.mapError Api.failureProblem)
              }
            , Cmd.none
            , Nothing
            )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale settings) form model.form
            in
            case attempt.request of
                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

                Just request ->
                    let
                        body =
                            encode request.values

                        ( key, keys ) =
                            Api.keyFor body model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send { method = "POST", path = "projects", body = Just body, key = Just key } Api.projectDetailDecoder (Replied request.ticket)
                        ]
                    , Nothing
                    )

        Replied ticket (Ok detail) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok "saved") form model.form
            in
            ( { model | form = state, keys = Api.keyDone model.keys }, Cmd.map FormMsg cmd, Just (Event.Saved detail) )

        Replied ticket (Err failure) ->
            let
                error =
                    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
                        Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (Dict.toList failure.fields))

                    else
                        Submission.Failed (Api.failureProblem failure)

                ( state, cmd ) =
                    Form.finish ticket (Err error) form model.form
            in
            ( { model | form = state }
            , Cmd.map FormMsg cmd
            , if failure.status == 401 then
                Just Event.Expired

              else
                Nothing
            )


encode : Values -> E.Value
encode v =
    E.object
        [ ( "key", E.string v.key )
        , ( "name", E.string v.name )
        , ( "description", E.string (Maybe.withDefault "" v.description) )
        , ( "leadId", Maybe.map E.int v.lead |> Maybe.withDefault E.null )
        ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.newProject l), PageHeader.backLink { href = "/projects", label = Copy.cancel l } ]
        , formView settings model
        ]


formView : Settings -> Model -> Html Msg
formView settings model =
    let
        l =
            Settings.locale settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    FormLayout.view [ FormLayout.id "project-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (Copy.projectSection l)
            (Copy.projectSectionHint l)
            [ FormLayout.grid 2
                [ Form.textInput v fields.key [ TextInput.label (Copy.key l), TextInput.hint (Copy.keyHint l) ]
                , Form.textInput v fields.name [ TextInput.label (Copy.name l) ]
                , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.label (Copy.description l), TextArea.rows 4 ])
                , Form.select v fields.lead model.users [ Select.label (Copy.lead l), Select.clearable, Select.placeholder (Copy.noLead l), Select.settings settings ]
                ]
            ]
        , FormLayout.unsavedFlag [] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.id "project-save", Button.primary, Button.submit, Button.loading saving, Button.settings settings ] (Copy.save l)
            ]
        ]
