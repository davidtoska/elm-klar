module Page.QuickCreate exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , leads
    , open
    , overlays
    , update
    )

{-| The quick-create dialog, opened with `c` from any page: a title and a project, a task of
medium priority. The full form is one link away.
-}

import Api
import Context exposing (Context)
import Copy
import Copy.Failure
import Copy.IssueForm as CopyForm
import Dict
import Discard
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.IssueForm.Spec as Spec


type alias Model =
    { modal : Modal.State
    , discard : Discard.State
    , title : String
    , project : Select.State Int
    , projects : Remote (List Api.Project)
    , busy : Bool
    , problem : Maybe String
    , keys : KlarApi.Keys
    , forms : KlarApi.Keys
    }


type Event
    = Created Api.IssueDetail
    | FullForm E.Value
    | Expired


{-| The dialog closed and another page opens: the new issue, or the full form.
-}
leads : Maybe Event -> Bool
leads event =
    case event of
        Just (Created _) ->
            True

        Just (FullForm _) ->
            True

        _ ->
            False


type Msg
    = DialogMsg Modal.Msg
    | ProjectMsg (Select.Msg Int)
    | Title String
    | GotProjects (Result Remote.Problem (List Api.Project))
    | Submit
    | Cancel
    | DiscardMsg Discard.Msg
    | Drop
    | OpenFull
    | Reply (KlarApi.Reply Api.IssueDetail)


init : String -> Model
init prefix =
    { modal = Modal.init "quick-create-dialog" |> Modal.setInitialFocus [ "quick-title" ]
    , discard = Discard.init "quick-create-dialog"
    , title = ""
    , project = Select.init "quick-project"
    , projects = Remote.NotAsked
    , busy = False
    , problem = Nothing
    , keys = KlarApi.keys prefix
    , forms = KlarApi.keys (prefix ++ "form")
    }


{-| Open the dialog; the projects load the first time. The current project is chosen when there is one.
-}
open : Context -> Model -> ( Model, Cmd Msg )
open ctx model =
    let
        ( modal, cmd ) =
            Modal.open "" model.modal
    in
    ( Api.newKeys
        { model
            | modal = modal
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
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map DialogMsg cmd, Nothing )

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
                        ( { model | projects = Remote.settle model.projects (Result.map (List.filter (not << .archived)) result) }
                        , Cmd.none
                        )
            in
            ( next, cmd, Nothing )

        Cancel ->
            if model.busy then
                ( model, Cmd.none, Nothing )

            else
                Discard.request messages (String.trim model.title /= "") model |> withoutEvent

        DiscardMsg inner ->
            Discard.update messages inner model |> withoutEvent

        Drop ->
            Discard.drop messages model |> withoutEvent

        OpenFull ->
            -- The dialog closes and what was typed goes along.
            let
                ( closed, cmd ) =
                    Discard.drop messages model
            in
            ( closed, cmd, Just (FullForm (Spec.quickDraft { project = Select.value model.project, title = model.title })) )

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
                        in
                        { model | busy = True, problem = Nothing }
                            |> Api.write { method = "POST", path = "issues", body = Just body } Api.issueDetailDecoder Reply
                            |> withoutEvent

                ( Nothing, _ ) ->
                    ( { model | problem = Just (Copy.project l ++ ": " ++ CopyForm.required l) }, Cmd.none, Nothing )

        Reply reply ->
            case Api.settle reply model of
                ( settled, Ok detail ) ->
                    let
                        ( modal, cmd ) =
                            Modal.close settled.modal
                    in
                    ( { settled | modal = modal, busy = False, title = "" }
                    , Cmd.map DialogMsg cmd
                    , Just (Created detail)
                    )

                ( settled, Err problem ) ->
                    ( { settled | busy = False, problem = Just (firstMessage (Settings.locale ctx.settings) problem) }
                    , Cmd.none
                    , if KlarApi.sessionEnded problem then
                        Just Expired

                      else
                        Nothing
                    )


messages : Discard.Messages Msg
messages =
    { toModal = DialogMsg, toDiscard = DiscardMsg }


withoutEvent : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Maybe Event )
withoutEvent ( model, cmd ) =
    ( model, cmd, Nothing )


firstMessage : Locale -> Remote.Problem -> String
firstMessage l problem =
    case Dict.values (KlarApi.fields problem) of
        message :: _ ->
            message

        [] ->
            Copy.Failure.message l problem


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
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
    [ Modal.view DialogMsg
        [ Modal.subtitle (CopyForm.quickHint l)
        , Modal.footer
            [ Button.view
                [ Button.id "quick-open-form", Button.onClick OpenFull, Button.disabled model.busy, Button.settings settings ]
                (CopyForm.quickOpen l)
            , Button.view [ Button.id "quick-cancel", Button.onClick Cancel, Button.disabled model.busy, Button.settings settings ] (Copy.cancel l)
            , Button.view [ Button.id "quick-create", Button.primary, Button.onClick Submit, Button.loading model.busy, Button.settings settings ] (Copy.newIssueShort l)
            ]
        , Modal.onRequestClose Cancel
        , Modal.busy model.busy
        , Modal.settings settings
        ]
        model.modal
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
    , Discard.view settings { toDiscard = DiscardMsg, onDiscard = Drop } model.discard
    ]
