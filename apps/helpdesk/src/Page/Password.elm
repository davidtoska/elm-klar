module Page.Password exposing (Msg, State, Target(..), init, reopened, update, view)

{-| The card that changes a password: your own under Settings (`PUT /api/me/password`, with the
one you have), or, for an administrator, a new one for somebody else
(`PUT /api/users/:id/password`). Saving signs the person out everywhere else.
-}

import Api
import Copy
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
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
    { form : Form.State (), changed : Bool, keys : KlarApi.Keys, forms : KlarApi.Keys }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply ())


init : KlarApi.Keys -> State
init keys =
    { form = Form.init form, changed = False, keys = keys, forms = keys }


{-| An empty form with keys that the one before it did not have.
-}
reopened : State -> State
reopened state =
    init state.forms |> Api.newKeys


{-| The third part is `True` when the session ended.
-}
update : Locale -> Target -> Msg -> State -> ( State, Cmd Msg, Bool )
update l target msg state =
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update form inner state.form
            in
            ( { state | form = next, changed = state.changed && not (Form.isDirty next) }, Cmd.map FormMsg cmd, False )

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
                        ( path, body ) =
                            case target of
                                Own ->
                                    ( "/api/me/password", [ ( "current", E.string (Maybe.withDefault "" request.values.current) ) ] )

                                Person id ->
                                    ( "/api/users/" ++ String.fromInt id ++ "/password", [] )

                        ( next, cmd ) =
                            Api.write l
                                { method = "PUT", url = path, body = Just (E.object (( "password", E.string request.values.password ) :: body)) }
                                Api.empty
                                (Saved request.ticket)
                                state
                    in
                    ( { next | form = attempt.state, changed = False }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], False )

        Saved ticket reply ->
            let
                ( settled, result ) =
                    Api.settle reply state

                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) form settled.form

                f =
                    Form.fields form
            in
            case result of
                Ok () ->
                    ( { settled | form = next |> Form.set f.current "" |> Form.set f.password "" |> Form.markClean |> Form.revert form, changed = True }, Cmd.map FormMsg cmd, False )

                Err error ->
                    ( { settled | form = next }, Cmd.map FormMsg cmd, KlarApi.sessionEnded error )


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
