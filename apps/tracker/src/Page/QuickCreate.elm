module Page.QuickCreate exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , open
    , overlay
    , update
    )

{-| The quick-create dialog, opened with `c` from any page: a title and a project, a task of
medium priority. The full form is one link away.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy
import Copy.IssueForm as CopyForm
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type alias Model =
    { dialog : Modal.State
    , title : String
    , project : Select.State Int
    , projects : Remote (List Api.Project)
    , busy : Bool
    , problem : Maybe String
    , keys : Api.KeyBook
    }


type Event
    = Created Api.IssueDetail
    | Expired


type Msg
    = DialogMsg Modal.Msg
    | ProjectMsg (Select.Msg Int)
    | Title String
    | GotProjects (Result Failure (List Api.Project))
    | Submit
    | Cancel
    | Reply (Result Failure Api.IssueDetail)


init : String -> Model
init prefix =
    { dialog = Modal.init "quick-create-dialog" |> Modal.setInitialFocus [ "quick-title" ]
    , title = ""
    , project = Select.init "quick-project"
    , projects = Remote.NotAsked
    , busy = False
    , problem = Nothing
    , keys = Api.newKeyBook prefix
    }


{-| Open the dialog; the projects load the first time. The current project is chosen when there is one.
-}
open : Context -> Model -> ( Model, Cmd Msg )
open ctx model =
    let
        -- klar-lint: verified a keyboard shortcut has no button as its opener; "" returns focus to the element that had it
        ( dialog, cmd ) =
            Modal.open "" model.dialog
    in
    ( { model
        | dialog = dialog
        , title = ""
        , problem = Nothing
        , busy = False
        , projects =
            if Remote.isLoaded model.projects then
                model.projects

            else
                Remote.Loading
      }
    , Cmd.batch
        [ Cmd.map DialogMsg cmd
        , if Remote.isLoaded model.projects then
            Cmd.none

          else
            Api.get "projects" Api.projectsDecoder GotProjects
        ]
    )
        |> chooseProject ctx


chooseProject : Context -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
chooseProject ctx ( model, cmd ) =
    case ( Select.value model.project, Remote.toMaybe model.projects ) of
        ( Nothing, Just projects ) ->
            let
                open_ =
                    List.filter (not << .archived) projects

                pick =
                    case List.filter (\p -> Just p.key == ctx.currentProject) open_ of
                        p :: _ ->
                            Just p.id

                        [] ->
                            case open_ of
                                [ only ] ->
                                    Just only.id

                                _ ->
                                    Nothing
            in
            ( { model | project = Select.setValue pick model.project }, cmd )

        _ ->
            ( model, cmd )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    case msg of
        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Nothing )

        ProjectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.project
            in
            ( { model | project = select }, Cmd.map ProjectMsg cmd, Nothing )

        Title text ->
            ( { model | title = text }, Cmd.none, Nothing )

        GotProjects result ->
            let
                ( next, cmd ) =
                    chooseProject ctx
                        ( { model | projects = Remote.settle model.projects (result |> Result.map (List.filter (not << .archived)) |> Result.mapError Api.failureProblem) }
                        , Cmd.none
                        )
            in
            ( next, cmd, Nothing )

        Cancel ->
            if model.busy then
                ( model, Cmd.none, Nothing )

            else
                let
                    ( dialog, cmd ) =
                        Modal.close model.dialog
                in
                ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Nothing )

        Submit ->
            let
                l =
                    Settings.locale ctx.settings
            in
            case ( Select.value model.project, String.trim model.title ) of
                ( Just project, title ) ->
                    if title == "" then
                        ( { model | problem = Just (Copy.title l ++ ": " ++ CopyForm.required l) }, Cmd.none, Nothing )

                    else if model.busy then
                        ( model, Cmd.none, Nothing )

                    else
                        let
                            body =
                                E.object [ ( "projectId", E.int project ), ( "title", E.string title ) ]

                            ( key, keys ) =
                                Api.keyFor body model.keys
                        in
                        ( { model | busy = True, problem = Nothing, keys = keys }
                        , Api.send { method = "POST", path = "issues", body = Just body, key = Just key } Api.issueDetailDecoder Reply
                        , Nothing
                        )

                ( Nothing, _ ) ->
                    ( { model | problem = Just (Copy.project l ++ ": " ++ CopyForm.required l) }, Cmd.none, Nothing )

        Reply (Ok detail) ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog, busy = False, title = "", keys = Api.keyDone model.keys }
            , Cmd.map DialogMsg cmd
            , Just (Created detail)
            )

        Reply (Err failure) ->
            ( { model | busy = False, problem = Just (firstMessage failure) }
            , Cmd.none
            , if failure.status == 401 then
                Just Expired

              else
                Nothing
            )


firstMessage : Failure -> String
firstMessage failure =
    case Dict.values failure.fields of
        message :: _ ->
            message

        [] ->
            failure.message


overlay : Context -> Model -> Overlay Msg
overlay ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        projects =
            Remote.map (List.map (\p -> Select.option p.id (p.key ++ " · " ++ p.name))) model.projects
                |> Remote.toMaybe
                |> Maybe.withDefault []
    in
    Modal.view DialogMsg
        [ Modal.subtitle (CopyForm.quickHint l)
        , Modal.footer
            [ Button.view
                [ Button.id "quick-open-form", Button.href (Link.internal "/issues/new"), Button.settings settings ]
                (CopyForm.quickOpen l)
            , Button.view [ Button.id "quick-cancel", Button.onClick Cancel, Button.disabled model.busy, Button.settings settings ] (Copy.cancel l)
            , Button.view [ Button.id "quick-create", Button.primary, Button.onClick Submit, Button.loading model.busy, Button.settings settings ] (Copy.newIssueShort l)
            ]
        , Modal.settings settings
        ]
        model.dialog
        (CopyForm.quickCreate l)
        [ Layout.stack [ Layout.gap 4 ]
            [ case model.problem of
                Just text ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] text

                Nothing ->
                    Html.text ""
            , TextInput.view
                [ TextInput.id "quick-title"
                , TextInput.label (Copy.title l)
                , TextInput.value model.title
                , TextInput.onInput Title
                , TextInput.onEnter Submit
                , TextInput.settings settings
                ]
            , Select.view ProjectMsg
                [ Select.label (Copy.project l)
                , Select.options projects
                , Select.settings settings
                ]
                model.project
            ]
        ]
