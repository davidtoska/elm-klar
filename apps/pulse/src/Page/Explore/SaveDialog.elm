module Page.Explore.SaveDialog exposing (Event(..), Model, Msg, init, open, update, view)

{-| "Save to dashboard": one of the dashboards of the person's teams and a title for the panel. The explorer holds it,
passes the messages through and acts on the `Event`.
-}

import Api
import Api.Dashboards as Dashboards exposing (Dashboard, Row)
import Context exposing (Context)
import Copy.Dashboards as Copy
import Explore
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Validate as Validate
import Teams


type alias Fields =
    { dashboard : Form.Field (Maybe Int), title : Form.Field String }


type alias Values =
    { dashboard : Int, title : String }


form : Form.Form () Fields Values
form =
    Spec.define "panel" Fields Values
        |> Spec.with (Spec.choice Ids.int "Dashboard" |> Spec.label Copy.dashboard |> Spec.required |> Spec.serverKey "dashboard")
        |> Spec.with (Spec.text "Title" |> Spec.label Copy.panelTitle |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "title")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { dialog : Modal.State, form : Form.State (), rows : Remote (List Row), keys : KlarApi.Keys }


type Msg
    = DialogMsg Modal.Msg
    | Close
    | FormMsg Form.Msg
    | Got (Result Remote.Problem (List Row))
    | Reload
    | Save
    | Saved String Submission.Ticket (KlarApi.Reply Dashboard)


type Event
    = NoEvent
    | Added String
    | SessionOver


init : String -> Model
init seed =
    { dialog = Modal.init "save-panel-dialog", form = Form.init form, rows = Remote.NotAsked, keys = KlarApi.keys (seed ++ "-save") }


{-| Open with a title made from the query, for the person to change.
-}
open : Context -> String -> Model -> ( Model, Cmd Msg )
open ctx title model =
    let
        ( dialog, cmd ) =
            Modal.open "save-panel" model.dialog
    in
    ( { model | dialog = dialog, keys = KlarApi.keys (ctx.keySeed ++ "-save"), form = Form.init form |> Form.set fields.title title |> Form.markClean, rows = Remote.refresh model.rows }
    , Cmd.batch [ Cmd.map DialogMsg cmd, Dashboards.list (Settings.locale ctx.settings) Got ]
    )


over : Remote.Problem -> Event
over failure =
    if KlarApi.sessionEnded failure then
        SessionOver

    else
        NoEvent


update : Context -> Explore.Query -> Msg -> Model -> ( Model, Cmd Msg, Event )
update ctx query msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        DialogMsg inner ->
            Modal.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEvent ))

        Close ->
            Modal.close model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEvent ))

        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, NoEvent ))

        Got result ->
            ( { model | rows = Api.settle model.rows (Result.map (List.filter (.teamId >> Teams.owns ctx)) result) |> Tuple.first }
            , Cmd.none
            , case result of
                Err failure ->
                    over failure

                Ok _ ->
                    NoEvent
            )

        Reload ->
            ( { model | rows = Remote.refresh model.rows }, Dashboards.list l Got, NoEvent )

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                ( keys, cmd ) =
                    case attempt.request of
                        Just request ->
                            Dashboards.addPanel l
                                request.values.dashboard
                                { id = 0
                                , title = request.values.title
                                , span =
                                    if Explore.groupOf query == "none" then
                                        1

                                    else
                                        2
                                , query = query
                                }
                                (Saved request.values.title request.ticket)
                                model.keys

                        Nothing ->
                            ( model.keys, Cmd.none )
            in
            ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], NoEvent )

        Saved title ticket reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> saved l title ticket result { model | keys = keys })


saved : Locale -> String -> Submission.Ticket -> Result Remote.Problem Dashboard -> Model -> ( Model, Cmd Msg, Event )
saved l title ticket result model =
    case result of
        Ok dashboard ->
            let
                text =
                    Copy.added l title dashboard.row.title

                ( state, cmd ) =
                    Form.finish ticket (Ok text) form model.form

                ( dialog, dialogCmd ) =
                    Modal.close model.dialog
            in
            ( { model | form = state, dialog = dialog }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg dialogCmd ], Added text )

        Err failure ->
            Form.finish ticket (Err (KlarApi.submissionError failure)) form model.form
                |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, over failure ))


view : Context -> Model -> Overlay Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        cancel =
            Button.view [ Button.onClick Close, Button.settings ctx.settings ] (Copy.cancel l)
    in
    Modal.view DialogMsg
        [ Modal.onRequestClose Close, Modal.settings ctx.settings ]
        model.dialog
        (Copy.saveTo l)
        (if Remote.toMaybe model.rows == Just [] then
            [ Alert.view [ Alert.tone Theme.Info, Alert.id "no-own-dashboard", Alert.settings ctx.settings ] (Copy.noneOfYours l) ]

         else
            [ FormLayout.view [ FormLayout.id "save-panel-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
                [ Form.summary v
                , Form.select v fields.dashboard (Remote.map (List.map (\r -> Select.option r.id r.title |> Select.withMeta r.teamName)) model.rows) [ Select.onRetry Reload ]
                , Form.textInput v fields.title []
                , FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                    , Layout.spacer
                    , cancel
                    , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "panel-save", Button.settings ctx.settings ] (Copy.save l)
                    ]
                ]
            ]
        )
