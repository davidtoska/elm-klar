module Page.Issue.Send exposing (addCmd, labelsChange, loadActivity, nextKey, selectStep, send, withDetail)

{-| Sending one field change from the issue page, shared by `Page.Issue` and `Page.Issue.Scope`.
-}

import Api exposing (IssueDetail)
import Api.Issues
import Context exposing (Context)
import Dict
import Json.Encode as E
import Klar.Remote as Remote
import Klar.Select as Select
import Page.Issue.Types exposing (Change, Model, Msg(..), Save(..))


nextKey : Context -> Model -> ( String, Model )
nextKey ctx model =
    ( ctx.keySeed ++ "i" ++ String.fromInt model.sequence, { model | sequence = model.sequence + 1 } )


addCmd : Cmd Msg -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
addCmd extra ( model, cmd ) =
    ( model, Cmd.batch [ cmd, extra ] )


{-| Send one field change from the version this page last read; the description from the version its
editor was opened on, since the page may have read a newer one meanwhile.
-}
send : Context -> Change -> Model -> ( Model, Cmd Msg )
send ctx change model =
    case Remote.toMaybe model.detail of
        Just d ->
            let
                ( key, keyed ) =
                    nextKey ctx model

                version =
                    if change.field == "description" then
                        model.descVersion

                    else
                        d.issue.version
            in
            ( { keyed | saves = Dict.insert change.field Saving keyed.saves, changes = Dict.insert change.field change keyed.changes }
            , Api.Issues.patch d.issue.id version ( change.field, change.value ) key (Saved model.generation change)
            )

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
    -> Context
    -> Model
    -> ( Model, Cmd Msg )
selectStep toMsg inner state set toChange ctx model =
    let
        ( next, cmd ) =
            Select.update inner state

        moved =
            set next
    in
    if Select.value next /= Select.value state then
        case toChange (Select.value next) of
            Just change ->
                send ctx change moved |> addCmd (Cmd.map toMsg cmd)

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
