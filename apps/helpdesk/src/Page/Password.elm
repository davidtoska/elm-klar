module Page.Password exposing (Msg, State, Target(..), init, reopened, update, view)

{-| The card that changes a password: your own under Settings (`PUT /api/me/password`, with the
one you have), or, for an administrator, a new one for somebody else
(`PUT /api/users/:id/password`). Saving signs the person out everywhere else.
-}

import Api
import Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PasswordInput as PasswordInput
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Validate as Validate


type Target
    = Own
    | Person Int


type alias Fields =
    { current : Form.Field String, password : Form.Field String }


type alias Values =
    { current : Maybe String, password : String }


{-| The current password is not required here, since an administrator is not asked for it; the
server refuses an empty one from a person who changes their own.
-}
form : Form.Form () Fields Values
form =
    Spec.define "change-password" Fields Values
        |> Spec.with (Spec.password "current" |> Spec.label (\l -> Copy.p l "Passordet du har nå" "Current password") |> Spec.serverKey "current")
        |> Spec.with (Spec.password "new" |> Spec.label (\l -> Copy.p l "Nytt passord" "New password") |> Spec.required |> Spec.rules [ Validate.minLength 10 ] |> Spec.serverKey "password")
        |> Spec.build


{-| `changed` is the page's own success message: `Form.revert`, which empties the fields without
leaving them in error, also forgets the form's.
-}
type alias State =
    { form : Form.State (), changed : Bool, key : Maybe String, writes : Int }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure ())


init : State
init =
    { form = Form.init form, changed = False, key = Nothing, writes = 0 }


{-| An empty form that goes on from the writes of the one before it.
-}
reopened : State -> State
reopened state =
    { init | writes = state.writes }


{-| The third part is `True` when the session ended.
-}
update : Locale -> String -> Target -> Msg -> State -> ( State, Cmd Msg, Bool )
update l seed target msg state =
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update form inner state.form
            in
            ( { state | form = next, changed = state.changed && not (Form.isDirty next), key = Nothing }, Cmd.map FormMsg cmd, False )

        Save ->
            let
                attempt =
                    Form.submit l form state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state, changed = False }, Cmd.map FormMsg attempt.cmd, False )

                Just request ->
                    let
                        writes =
                            state.writes + 1

                        key =
                            Maybe.withDefault (seed ++ "-password-" ++ who ++ "-" ++ String.fromInt writes) state.key

                        ( path, who, body ) =
                            case target of
                                Own ->
                                    ( "/api/me/password", "own", [ ( "current", E.string (Maybe.withDefault "" request.values.current) ) ] )

                                Person id ->
                                    ( "/api/users/" ++ String.fromInt id ++ "/password", String.fromInt id, [] )
                    in
                    ( { state | form = attempt.state, changed = False, key = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.write l "PUT" key path (E.object (( "password", E.string request.values.password ) :: body)) (D.succeed ()) (Saved request.ticket)
                        ]
                    , False
                    )

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.toSubmission) form state.form

                f =
                    Form.fields form
            in
            case result of
                Ok () ->
                    ( { state | form = next |> Form.set f.current "" |> Form.set f.password "" |> Form.markClean |> Form.revert form, changed = True, key = Nothing }, Cmd.map FormMsg cmd, False )

                Err error ->
                    ( { state | form = next }, Cmd.map FormMsg cmd, Api.expired error )


view : Settings -> Target -> State -> Html Msg
view settings target state =
    let
        l =
            Settings.locale settings

        f =
            Form.fields form

        bound =
            Form.bind l FormMsg form state.form

        title =
            Copy.p l "Passord" "Password"

        ( hint, asked ) =
            case target of
                Own ->
                    ( Copy.p l "Når du lagrer, blir du logget ut på alle andre enheter." "When you save, you are signed out on every other device."
                    , [ Form.passwordInput bound f.current [ PasswordInput.currentPassword, PasswordInput.settings settings ] ]
                    )

                Person _ ->
                    ( Copy.p l "Gi et nytt passord til en som har mistet sitt. Når du lagrer, blir brukeren logget ut overalt." "Give a new password to somebody who has lost theirs. When you save, the user is signed out everywhere.", [] )
    in
    Card.view [ Card.title title, Card.headingLevel 2 ]
        [ FormLayout.view [ FormLayout.id "password-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel title ]
            (Text.muted hint
                :: Form.summary bound
                :: asked
                ++ [ Form.passwordInput bound f.password [ PasswordInput.newPassword, PasswordInput.settings settings ]
                   , if state.changed then
                        Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.settings settings ] (Copy.p l "Passordet er endret." "Password changed.")

                     else
                        Html.text ""
                   , FormLayout.actions
                        [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                        , Layout.spacer
                        , Button.view
                            [ Button.primary, Button.submit, Button.id "password-save", Button.loading (Submission.status (Form.submission state.form) == FormLayout.Submitting), Button.settings settings ]
                            (Copy.p l "Endre passordet" "Change password")
                        ]
                   ]
            )
        ]
