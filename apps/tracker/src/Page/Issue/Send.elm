module Page.Issue.Send exposing (addCmd, answered, labelsChange, loadActivity, selectStep, send, withDetail)

{-| Sending one field change from the issue page, shared by `Page.Issue` and `Page.Issue.Scope`.
-}

import Api exposing (IssueDetail)
import Api.Issues
import Context exposing (Out)
import Dict
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Klar.Select as Select
import Page.Issue.Types exposing (Change, Model, Msg(..), Save(..))


{-| The answer to a write of the page: its key is settled first, also when the page has been read again since.
-}
answered : KlarApi.Reply a -> Model -> (a -> Model -> ( Model, Cmd Msg, List Out )) -> (Remote.Problem -> Model -> ( Model, Cmd Msg, List Out )) -> ( Model, Cmd Msg, List Out )
answered reply model done failed =
    case Api.settle reply model of
        ( settled, Ok answer ) ->
            done answer settled

        ( settled, Err problem ) ->
            failed problem settled


addCmd : Cmd Msg -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
addCmd extra ( model, cmd ) =
    ( model, Cmd.batch [ cmd, extra ] )


{-| Send one field change from the version this page last read; the description from the version its
editor was opened on, since the page may have read a newer one meanwhile.
-}
send : Change -> Model -> ( Model, Cmd Msg )
send change model =
    case Remote.toMaybe model.detail of
        Just d ->
            let
                version =
                    if change.field == "description" then
                        model.descVersion

                    else
                        d.issue.version
            in
            { model | saves = Dict.insert change.field Saving model.saves, changes = Dict.insert change.field change model.changes }
                |> Api.Issues.patch d.issue.id version ( change.field, change.value ) (Saved model.generation change)

        Nothing ->
            ( model, Cmd.none )


labelsChange : List String -> Change
labelsChange chosen =
    { field = "labels", value = E.list E.string chosen, text = String.join ", " chosen }


{-| Shared handling of a `Select` that saves on change.
-}
selectStep :
    (Select.Msg a -> Msg)
    -> Select.Msg a
    -> Select.State a
    -> (Select.State a -> Model)
    -> (Maybe a -> Maybe Change)
    -> ( Model, Cmd Msg )
selectStep toMsg inner state set toChange =
    let
        ( next, cmd ) =
            Select.update inner state

        moved =
            set next
    in
    if Select.value next /= Select.value state then
        case toChange (Select.value next) of
            Just change ->
                send change moved |> addCmd (Cmd.map toMsg cmd)

            Nothing ->
                ( moved, Cmd.map toMsg cmd )

    else
        ( moved, Cmd.map toMsg cmd )


withDetail : Model -> (IssueDetail -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withDetail model run =
    case Remote.toMaybe model.detail of
        Just d ->
            run d

        Nothing ->
            ( model, Cmd.none )


{-| Read the issue's history again, after a change.
-}
loadActivity : Model -> ( Model, Cmd Msg )
loadActivity model =
    case Remote.toMaybe model.detail of
        Just d ->
            ( { model | activity = Remote.refresh model.activity }
            , Api.get (Api.Issues.activityPath d.issue.id) Api.activityPageDecoder (ActivityReply model.generation)
            )

        Nothing ->
            ( model, Cmd.none )
