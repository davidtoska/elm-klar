module Page.AdmissionsPlaces exposing (Model, Msg, init, open, overlay, update)

{-| The small dialog where an administrator changes the places of one year level.
-}

import Api
import Api.Admissions exposing (Board)
import Context exposing (Context)
import Html
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings
import Klar.Text as Text
import Plural
import Ui exposing (Effect(..))


type alias Fields =
    { places : Form.Field (Maybe Float) }


type alias Values =
    { places : Float }


spec : Form.Form () Fields Values
spec =
    Spec.define "intake" Fields Values
        |> Spec.with (Spec.number "places" |> Spec.label (\l -> text l "Plasser" "Places") |> Spec.required |> Spec.whole |> Spec.range 0 400 |> Spec.serverKey "places")
        |> Spec.build


type alias Model =
    { modal : Modal.State, form : Form.State (), board : Maybe Board, theirs : Maybe Board, keys : Api.Keys }


type Msg
    = ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Close
    | Save
    | Saved Submission.Ticket (Result Api.Failure ())
    | LoadAgain
    | Focused


init : String -> Model
init nonce =
    { modal = Modal.init "places-dialog", form = Form.init spec, board = Nothing, theirs = Nothing, keys = Api.initKeys (nonce ++ "-places") }


open : Board -> Model -> ( Model, Cmd Msg )
open board model =
    let
        ( modal, cmd ) =
            Modal.open "places-open" (Modal.setInitialFocus [ Form.domId (Form.fields spec).places ] model.modal)
    in
    ( edit board { model | modal = modal }, Cmd.map ModalMsg cmd )


{-| The form on the places as they are now.
-}
edit : Board -> Model -> Model
edit board model =
    { model | board = Just board, theirs = Nothing, form = Form.init spec |> Form.set (Form.fields spec).places (Just (toFloat board.places)) |> Form.markClean }


{-| The board with what a refused save says the places are now.
-}
now : Board -> Decode.Decoder Board
now board =
    Decode.map2 (\places version -> { board | places = places, intakeVersion = version }) (Decode.field "places" Decode.int) (Decode.field "version" Decode.int)


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


{-| The Bool is true when the places were changed.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, ( Effect, Bool ) )
update context msg model =
    let
        quiet next cmd =
            ( next, cmd, ( NoEffect, False ) )
    in
    case msg of
        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            quiet { model | modal = modal } (Cmd.map ModalMsg cmd)

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update spec inner model.form
            in
            quiet { model | form = form } (Cmd.map FormMsg cmd)

        Close ->
            if saving model then
                quiet model Cmd.none

            else
                let
                    ( modal, cmd ) =
                        Modal.close model.modal
                in
                quiet { model | modal = modal } (Cmd.map ModalMsg cmd)

        LoadAgain ->
            quiet (model.theirs |> Maybe.map (\board -> edit board model) |> Maybe.withDefault model)
                (Klar.focus (Form.domId (Form.fields spec).places) Focused)

        Focused ->
            quiet model Cmd.none

        Save ->
            case ( saving model, model.board ) of
                ( False, Just board ) ->
                    let
                        attempt =
                            Form.submit (Settings.locale context.settings) spec model.form

                        ( key, keys ) =
                            Api.takeKey model.keys

                        send r =
                            Api.request
                                { language = Context.language context.settings
                                , method = "PUT"
                                , path = "/api/intakes"
                                , key = key
                                , body =
                                    Just
                                        (Encode.object
                                            [ ( "version", Encode.int board.intakeVersion )
                                            , ( "yearId", Encode.int board.intakeYearId )
                                            , ( "yearLevel", Encode.int board.yearLevel )
                                            , ( "places", Encode.int (round r.values.places) )
                                            ]
                                        )
                                , decoder = Decode.succeed ()
                                , toMsg = Saved r.ticket
                                }
                    in
                    quiet { model | form = attempt.state, keys = keys }
                        (Cmd.batch [ Cmd.map FormMsg attempt.cmd, attempt.request |> Maybe.map send |> Maybe.withDefault Cmd.none ])

                _ ->
                    quiet model Cmd.none

        Saved ticket result ->
            let
                ( form, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) spec model.form

                settled =
                    { model | form = form, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok () ->
                    let
                        ( modal, closeCmd ) =
                            Modal.close model.modal
                    in
                    ( { settled | modal = modal }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closeCmd ], ( NoEffect, True ) )

                Err failure ->
                    ( { settled | theirs = model.board |> Maybe.andThen (\board -> Api.current (now board) failure) }
                    , Cmd.map FormMsg cmd
                    , ( if failure.status == 401 then
                            Unauthorized

                        else
                            NoEffect
                      , failure.status == 409
                      )
                    )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


overlay : Context -> Model -> Overlay Msg
overlay context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg spec model.form

        ( level, taken ) =
            model.board |> Maybe.map (\b -> ( b.yearLevel, b.taken )) |> Maybe.withDefault ( 0, 0 )
    in
    Modal.view ModalMsg
        [ Modal.onRequestClose Close, Modal.busy (saving model), Modal.settings settings ]
        model.modal
        (text locale (String.fromInt level ++ ". trinn: plasser") ("Year " ++ String.fromInt level ++ ": places"))
        [ FormLayout.view [ FormLayout.id "places-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
            [ if model.theirs == Nothing then
                Html.text ""

              else
                Ui.loadAgain settings { name = "places", onLoad = LoadAgain }
            , Text.paragraph (Plural.count locale taken { nb = ( "plass er allerede tilbudt eller tatt.", "plasser er allerede tilbudt eller tatt." ), en = ( "place is already offered or taken.", "places are already offered or taken." ) })
            , Form.summary bound
            , Form.numberInput bound (Form.fields spec).places [ NumberInput.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.onClick Close, Button.id "places-cancel", Button.settings settings ] (text locale "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "places-save", Button.loading (saving model), Button.settings settings ] (text locale "Lagre" "Save")
                ]
            ]
        ]
