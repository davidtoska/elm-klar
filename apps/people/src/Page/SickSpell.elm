module Page.SickSpell exposing (Model, Msg, Out(..), card, init, overlay, update)

{-| The part of a leave request that only a sick leave has (S28): which day of the
employer's period it is, the follow-ups of a long one, and "Back at work", which closes a
sick leave without a last day. `Page.LeaveRequest` holds the model and reloads on `Changed`.
-}

import Api
import Api.Inbox
import Api.Leave as Leave exposing (FollowUp, Spell)
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


type alias Fields =
    { lastDay : Form.Field (Maybe Date) }


type alias Values =
    { lastDay : Date }


form : Form.Form () Fields Values
form =
    Spec.define "return" Fields Values
        |> Spec.with
            (Spec.date "Last day of absence"
                |> Spec.label (\l -> Locale.pick l { nb = "Siste fraværsdag", en = "Last day of absence" })
                |> Spec.required
                |> Spec.serverKey "lastDay"
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { modal : Modal.State
    , form : Form.State ()
    , keys : KlarApi.Keys
    , busy : Maybe Int
    , notice : Maybe String
    }


type Msg
    = Open Leave.Request
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Cancel
    | Save Int
    | Returned Submission.Ticket (KlarApi.Reply ())
    | Done Int Int
    | Completed (KlarApi.Reply ())
    | DismissNotice
    | NoOp


type Out
    = Stay
    | Changed
    | Expired


init : Context -> Model
init ctx =
    { modal = Modal.init "return-dialog", form = Form.init form, keys = Context.keys ctx "sick-spell", busy = Nothing, notice = Nothing }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    case msg of
        Open request ->
            let
                ( modal, cmd ) =
                    Modal.open "back-at-work" model.modal

                -- Most people press it on their first day back: yesterday was the last one.
                lastDay =
                    if request.endDate > request.startDate then
                        Date.fromIso request.endDate |> Maybe.map (Date.addDays -1)

                    else
                        Date.fromIso request.startDate
            in
            ( { model | modal = modal, form = Form.init form |> Form.set fields.lastDay lastDay |> Form.markClean }, Cmd.map ModalMsg cmd, Stay )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Stay )

        Cancel ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay )

        Save id ->
            let
                attempt =
                    Form.submit (Ui.lang ctx) form model.form
            in
            case ( Submission.status (Form.submission model.form) == FormLayout.Submitting, attempt.request ) of
                ( False, Just request ) ->
                    let
                        payload =
                            E.object [ ( "lastDay", E.string (Date.toIso request.values.lastDay) ) ]

                        -- a sick leave that is closed is not closed again
                        ( keys, cmd ) =
                            Api.write (Ui.lang ctx)
                                { method = "POST", url = "/api/leave/requests/" ++ String.fromInt id ++ "/return", body = Just payload }
                                (D.succeed ())
                                (Returned request.ticket)
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], Stay )

                ( False, Nothing ) ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

                _ ->
                    ( model, Cmd.none, Stay )

        Returned ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> C.savedWord (Ui.lang ctx)) |> Result.mapError KlarApi.submissionError) form model.form

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok () ->
                    let
                        ( modal, closeCmd ) =
                            Modal.close model.modal
                    in
                    ( { next | modal = modal }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closeCmd ], Changed )

                Err _ ->
                    ( next, Cmd.map FormMsg cmd, endOf result )

        Done event id ->
            if model.busy /= Nothing then
                ( model, Cmd.none, Stay )

            else
                let
                    -- a follow-up can be opened again: the event tells this press from one before that
                    payload =
                        E.object [ ( "note", E.string "" ), ( "event", E.int event ) ]

                    ( keys, cmd ) =
                        Api.write (Ui.lang ctx) { method = "POST", url = Api.Inbox.completeFollowUpPath id, body = Just payload } (D.succeed ()) Completed model.keys
                in
                ( { model | busy = Just id, keys = keys, notice = Nothing }, cmd, Stay )

        Completed reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                next =
                    { model | busy = Nothing, keys = keys }
            in
            case result of
                Ok () ->
                    ( next, Klar.focus "follow-ups" NoOp, Changed )

                Err failure ->
                    -- it may have gone through, so the page asks how things are now
                    ( { next | notice = Just (Ui.explain (Ui.lang ctx) failure) }
                    , Cmd.none
                    , if Ui.expired result then
                        Expired

                      else
                        Changed
                    )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, Stay )

        NoOp ->
            ( model, Cmd.none, Stay )


endOf : Result Remote.Problem a -> Out
endOf result =
    if Ui.expired result then
        Expired

    else
        Stay



-- View


{-| `event` is the newest thing that happened to the request (`Leave.Detail`).
-}
card : Context -> Model -> Int -> Leave.Request -> Spell -> Html Msg
card ctx model event request spell =
    let
        t =
            Ui.pick ctx

        notice =
            case model.notice of
                Just text ->
                    [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] text ]

                Nothing ->
                    []
    in
    Card.view [ Card.title (t "Oppfølging av sykefraværet" "Following up the sick leave"), Card.id "sick-spell" ]
        [ Layout.stack [ Layout.gap 4 ]
            (notice
                ++ period ctx spell
                ++ (if List.isEmpty spell.followUps then
                        []

                    else
                        [ Ui.landing "follow-ups" [ ListItem.list [ ListItem.ariaLabel (t "Oppfølging" "Follow-ups") ] (List.map (followUp ctx model event) spell.followUps) ] ]
                   )
                ++ (if spell.canReturn then
                        [ Layout.row [] [ Button.view [ Button.primary, Button.id "back-at-work", Button.icon Icon.check, Button.onClick (Open request), Button.settings ctx.settings ] (t "Tilbake på jobb" "Back at work") ] ]

                    else
                        []
                   )
            )
        ]


period : Context -> Spell -> List (Html Msg)
period ctx spell =
    let
        t =
            Ui.pick ctx

        ( day, days ) =
            ( String.fromInt spell.day, String.fromInt spell.employerDays )
    in
    if spell.employerDays == 0 then
        [ Text.paragraph (t ("Dag " ++ day ++ " av fraværet.") ("Day " ++ day ++ " of the absence.")) ]

    else if spell.day > spell.employerDays then
        [ Text.paragraph
            (t ("Dag " ++ day ++ ". Arbeidsgiverperioden på " ++ days ++ " dager er over.")
                ("Day " ++ day ++ ". The employer period of " ++ days ++ " days is over.")
            )
        ]

    else
        [ Progress.view
            [ Progress.outOf spell.day spell.employerDays
            , Progress.label (t "Arbeidsgiverperioden" "Employer period")
            , Progress.showValue
            , Progress.valueText (t ("Dag " ++ day ++ " av " ++ days) ("Day " ++ day ++ " of " ++ days))
            , Progress.settings ctx.settings
            ]
        ]


followUp : Context -> Model -> Int -> FollowUp -> Html Msg
followUp ctx model event f =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx

        ( tone, state ) =
            case f.status of
                "done" ->
                    ( Theme.Success, t "Gjort" "Done" )

                "cancelled" ->
                    ( Theme.Neutral, t "Falt bort" "No longer needed" )

                _ ->
                    ( Theme.Warning, t "Åpen" "Open" )
    in
    ListItem.view
        [ ListItem.secondary
            (t "Frist " "Due "
                ++ C.date lang f.dueDay
                ++ (if f.doneByName == "" then
                        ""

                    else
                        ", " ++ t "gjort av " "done by " ++ f.doneByName
                   )
                ++ (if f.note == "" then
                        ""

                    else
                        ": " ++ f.note
                   )
            )
        , ListItem.trailing
            (Badge.view [ Badge.tone tone, Badge.settings ctx.settings ] state
                :: (if f.canDo then
                        [ Button.view [ Button.secondary, Button.small, Button.id ("follow-up-done-" ++ String.fromInt f.id), Button.loading (model.busy == Just f.id), Button.onClick (Done event f.id), Button.settings ctx.settings ] (t "Merk som gjort" "Mark as done") ]

                    else
                        []
                   )
            )
        ]
        (C.followUpName lang f.kind)


overlay : Context -> Int -> Model -> Overlay Msg
overlay ctx id model =
    let
        t =
            Ui.pick ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    Modal.view ModalMsg
        [ Modal.small, Modal.busy saving, Modal.settings ctx.settings ]
        model.modal
        (t "Tilbake på jobb" "Back at work")
        [ FormLayout.view [ FormLayout.id "return", FormLayout.onSubmit (Save id), FormLayout.saving saving, FormLayout.settings ctx.settings ]
            [ Form.summary v
            , Form.datePicker v fields.lastDay [ DatePicker.settings ctx.settings ]
            , Text.muted (t "Fraværet avsluttes denne dagen, og åpne oppfølginger faller bort." "The absence ends on this day, and open follow-ups are dropped.")
            , Submission.view [ FormLayout.onRetry (Save id), FormLayout.settings ctx.settings ] (Form.submission model.form)
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.id "return-cancel", Button.onClick Cancel, Button.settings ctx.settings ] (t "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "return-save", Button.loading saving, Button.settings ctx.settings ] (t "Avslutt fraværet" "Close the absence")
                ]
            ]
        ]
