module Page.Reissue exposing (Model, Msg, init, open, overlay, update)

{-| The drawer that corrects a published report card (S34). Choosing the course fills in what the card says
now; saving makes a new card, and the page goes to it. The old one is kept.
-}

import Api
import Api.ReportCards as Data exposing (Card)
import Context exposing (Context)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Page.ReissueSpec as Spec
import Route
import Ui exposing (Effect(..))


type alias Model =
    { drawer : Drawer.State
    , form : Form.State ()
    , keys : Api.Keys
    }


type Msg
    = DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Close
    | Save
    | Saved Submission.Ticket (Result Api.Failure Card)


init : String -> Model
init nonce =
    { drawer = Drawer.init "reissue-drawer", form = Form.init Spec.form, keys = Api.initKeys (nonce ++ "-reissue") }


{-| Open the empty form; the opener is the button on the card's page.
-}
open : String -> Model -> ( Model, Cmd Msg )
open opener model =
    let
        ( drawer, cmd ) =
            Drawer.open opener (Drawer.setInitialFocus [ Form.domId Spec.fields.line ] model.drawer)
    in
    ( { model | drawer = drawer, form = Form.init Spec.form }, Cmd.map DrawerMsg cmd )


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


{-| The Bool is true when somebody else changed the card first: the page reads it again, and the next save is for
the card as it is then.
-}
update : Context -> Card -> Msg -> Model -> ( Model, Cmd Msg, ( Effect, Bool ) )
update context card msg model =
    let
        quiet =
            ( NoEffect, False )
    in
    case msg of
        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, quiet )

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.form inner model.form

                chosen =
                    Form.get Spec.fields.line form

                line =
                    card.lines |> List.filter (\l -> Just l.id == chosen) |> List.head
            in
            ( { model
                | form =
                    case ( chosen /= Form.get Spec.fields.line model.form, line ) of
                        ( True, Just l ) ->
                            Spec.fill l form

                        _ ->
                            form
              }
            , Cmd.map FormMsg cmd
            , quiet
            )

        Close ->
            if saving model then
                ( model, Cmd.none, quiet )

            else
                let
                    ( drawer, cmd ) =
                        Drawer.close model.drawer
                in
                ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, quiet )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) Spec.form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.request
                        { language = Context.language context.settings
                        , method = "POST"
                        , path = "/api/report-cards/" ++ String.fromInt card.id ++ "/reissue"
                        , key = key
                        , body = Just (Spec.encode card.version r.values)
                        , decoder = Data.cardDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if saving model then
                ( model, Cmd.none, quiet )

            else
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, attempt.request |> Maybe.map send |> Maybe.withDefault Cmd.none ]
                , quiet
                )

        Saved ticket result ->
            let
                ( form, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) Spec.form model.form

                settled =
                    { model | form = form, keys = Api.settleKey result model.keys }

                tx nb en =
                    Locale.pick (Settings.locale context.settings) { nb = nb, en = en }
            in
            case result of
                Ok next ->
                    ( settled
                    , Cmd.map FormMsg cmd
                    , ( GoToAnnounce (Route.href (Route.ReportCard next.id)) (tx "Vitnemålet er utstedt på nytt" "Report card reissued") (next.studentName ++ ", " ++ next.term), False )
                    )

                Err failure ->
                    ( settled
                    , Cmd.map FormMsg cmd
                    , ( if failure.status == 401 then
                            Unauthorized

                        else
                            NoEffect
                      , failure.status == 409
                      )
                    )


overlay : Context -> Card -> Model -> Overlay Msg
overlay context card model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            Locale.pick locale { nb = nb, en = en }

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields
    in
    Drawer.view DrawerMsg
        [ Drawer.onRequestClose Close, Drawer.busy (saving model), Drawer.settings settings ]
        model.drawer
        (tx "Rett og utsted på nytt" "Correct and reissue")
        [ FormLayout.view
            [ FormLayout.id "reissue-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
            [ Alert.view [ Alert.settings settings ]
                (tx "Et nytt vitnemål tar plassen til dette, og foresatte ser det med dagens dato som rettet. Det gamle beholdes i arkivet."
                    "A new card takes the place of this one, and guardians see it as corrected today. The old one is kept on file."
                )
            , FormLayout.requiredNote [ FormLayout.settings settings ]
            , Form.summary bound
            , Form.select bound f.line (Remote.Loaded (List.map (\l -> Select.option l.id l.courseTitle |> Select.withMeta l.mark) card.lines)) [ Select.settings settings ]
            , Form.select bound f.mark (Remote.Loaded (List.map (\m -> Select.option m m) Spec.marks)) [ Select.settings settings ]
            , Form.numberInput bound f.percent [ NumberInput.decimals 2, NumberInput.suffixText "%", NumberInput.settings settings ]
            , Form.textInput bound f.comment [ TextInput.settings settings ]
            , Form.textArea bound f.reason [ TextArea.rows 3, TextArea.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "reissue-cancel", Button.onClick Close, Button.settings settings ] (tx "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.id "reissue-save", Button.settings settings ]
                    (tx "Utsted på nytt" "Reissue")
                ]
            ]
        ]
