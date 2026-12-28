module Dialog exposing (Command, Config, Model, Msg, Out(..), init, isDirty, open, reset, update, view)

{-| A form in a dialog that sends one business action: open, submit, wait, close. The page that uses it
gives the `Klar.Form` and draws the fields; this keeps the state, the command id and the focus.

    -- KLAR GAP: no module holds a form in a dialog as one state: `Klar.Form` ends a submission and `Klar.Modal`
    -- opens and closes, but the ticket, the command id that a lost answer keeps, the closing after a success
    -- and the refusal shown in the open dialog are wired here.



-}

import Api
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Text as Text
import Wish exposing (Wish)


type alias Model =
    { modal : Modal.State, id : String, form : Form.State (), pending : Maybe Submission.Ticket, wish : Wish }


type Msg
    = FormMsg Form.Msg
    | ModalMsg Modal.Msg
    | Close
    | Send
    | Answered (Result Remote.Problem Outcome)


type Out
    = Stay
    | Saved Outcome
    | SignedOut Remote.Problem


{-| `send` gets the key and the revision of the command, and what the form holds.
-}
type alias Command values =
    { key : String, revision : Int } -> values -> (Result Remote.Problem Outcome -> Msg) -> Cmd Msg


{-| `record` and `revision` are those on screen; the first press decides which revision is sent (`Wish`).
-}
type alias Config fields values =
    { locale : Locale, form : Form.Form () fields values, seed : String, done : String, record : String, revision : Int, send : Command values }


init : String -> Form.Form () fields values -> Model
init id form =
    { modal = Modal.init id, id = id, form = Form.init form, pending = Nothing, wish = Wish.first }


{-| Closed, and the wish goes on, so no command id is used twice.
-}
reset : Model -> Model
reset model =
    { model | modal = Modal.init model.id, pending = Nothing, wish = Wish.next model.wish }


isDirty : Model -> Bool
isDirty model =
    Modal.isOpen model.modal && Form.isDirty model.form


{-| `opener` is the id of the button, `state` the form as it starts.
-}
open : String -> Form.State () -> Model -> ( Model, Cmd Msg )
open opener state model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal
    in
    ( { model | modal = modal, form = Form.markClean state, pending = Nothing, wish = Wish.next model.wish }, Cmd.map ModalMsg cmd )


update : Config fields values -> Msg -> Model -> ( Model, Cmd Msg, Out )
update config msg model =
    case msg of
        FormMsg inner ->
            Form.update config.form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Stay ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        Close ->
            Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        Send ->
            let
                attempt =
                    Form.submit config.locale config.form model.form

                ( wish, press ) =
                    Wish.begin config.record config.revision model.wish

                sent =
                    { key = String.join "-" [ config.seed, model.id, press.number ], revision = press.revision }
            in
            case attempt.request of
                Just request ->
                    ( { model | form = attempt.state, pending = Just request.ticket, wish = wish }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, config.send sent request.values Answered ], Stay )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

        Answered result ->
            case model.pending of
                Nothing ->
                    ( model, Cmd.none, Stay )

                Just ticket ->
                    answered config ticket result model


answered : Config fields values -> Submission.Ticket -> Result Remote.Problem Outcome -> Model -> ( Model, Cmd Msg, Out )
answered config ticket result model =
    let
        ( state, cmd ) =
            Form.finish ticket (result |> Result.map (\_ -> config.done) |> Result.mapError (Api.toSubmission config.locale)) config.form model.form

        next =
            { model | form = state, pending = Nothing, wish = Wish.settle result model.wish }
    in
    case result of
        Ok outcome ->
            let
                ( modal, closing ) =
                    Modal.close model.modal
            in
            ( { next | modal = modal }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closing ], Saved outcome )

        Err failure ->
            ( next
            , Cmd.map FormMsg cmd
            , if Api.endsSession failure then
                SignedOut failure

              else
                Stay
            )


{-| `fields` draws the fields of `form`; the summary of the problems stands above them. The button that sends
has the id "<id>-send".
-}
view : Context -> Form.Form () fields values -> { title : String, intro : String, submit : String, cancel : String, fields : Form.View Form.Msg -> List (Html Form.Msg) } -> Model -> Overlay.Overlay Msg
view ctx form texts model =
    let
        v =
            Form.bind ctx.locale identity form model.form

        busy =
            model.pending /= Nothing

        button attributes =
            Button.view (Button.settings ctx.settings :: attributes)
    in
    Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy busy
        , Modal.onRequestClose Close
        , Modal.footer
            [ button [ Button.secondary, Button.disabled busy, Button.onClick Close ] texts.cancel
            , button [ Button.primary, Button.id (model.id ++ "-send"), Button.loading busy, Button.onClick Send ] texts.submit
            ]
        ]
        model.modal
        texts.title
        [ FormLayout.view [ FormLayout.onSubmit Send, FormLayout.ariaLabel texts.title, FormLayout.settings ctx.settings ]
            [ Html.map FormMsg (Layout.stack [ Layout.gap 5 ] (Text.paragraph texts.intro :: Form.summary v :: texts.fields v))
            , Submission.view [ FormLayout.onRetry Send, FormLayout.settings ctx.settings ] (Form.submission model.form)
            ]
        ]
