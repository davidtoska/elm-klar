module Page.People.Hours exposing (Model, Msg, Result_(..), fill, init, isDirty, refused, update, view)

{-| A person's own working hours: rows of weekday, from and to. The rows are the form's; the version
they were read at goes with the save, so that hours changed in another window are not overwritten.
-}

import Api exposing (Failure)
import Api.People as People exposing (Detail)
import Api.Write as Write
import Context exposing (Context)
import Copy.People as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.Text as Text
import Klar.Theme as Theme
import Page.People.HourRows as HourRows
import WriteKey


type alias Fields =
    { hours : Form.Field (Form.Rows HourRows.Fields) }


type alias Values =
    { hours : List HourRows.Values }


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "hours" Fields Values
        |> Spec.with (HourRows.spec l "hours")
        |> Spec.build


type alias Model =
    { form : Form.State ()
    , version : Int
    , elsewhere : Bool
    , keys : WriteKey.State
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Failure Detail)
    | ShowSaved


{-| What the page does after a message: nothing, show the saved person, or read the person again.
-}
type Result_
    = Quiet
    | Changed Detail
    | Lost
    | ReadAgain


init : String -> Model
init person =
    { form = Form.init (form Locale.default), version = 0, elsewhere = False, keys = WriteKey.init ("hours-" ++ person) }


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| The stored hours in the form, unless something typed is waiting there.
-}
fill : Detail -> Model -> Model
fill detail model =
    if isDirty model then
        model

    else
        load detail model


load : Detail -> Model -> Model
load detail model =
    { model
        | form = Form.fillRows (Form.fields (form Locale.default)).hours HourRows.put detail.hours model.form |> Form.markClean
        , version = detail.version
        , elsewhere = False
    }


{-| The hours were changed elsewhere (409): the words of the server, without a field.
-}
refused : Locale.Locale -> Failure -> Submission.Error
refused l failure =
    if failure.status == 409 then
        Submission.Rejected [ { field = "", message = Api.message l (Api.toProblem failure) } ]

    else
        Api.toSubmission failure


update : Context -> Maybe Detail -> Msg -> Model -> ( Model, Cmd Msg, Result_ )
update ctx saved msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        FormMsg inner ->
            Form.update (form l) inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Quiet ))

        Save ->
            let
                attempt =
                    Form.submit l (form l) model.form

                next =
                    { model | form = attempt.state }
            in
            case attempt.request of
                Just request ->
                    let
                        ( keys, cmd ) =
                            Write.send ctx.now (Saved request.ticket) (People.saveHours ctx.user.email model.version (List.map HourRows.hourOf request.values.hours)) model.keys
                    in
                    ( { next | keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], Quiet )

                Nothing ->
                    ( next, Cmd.map FormMsg attempt.cmd, Quiet )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Copy.saved l) result |> Result.mapError (refused l)) (form l) model.form

                next =
                    { model | form = state }
            in
            case result of
                Ok detail ->
                    ( { next | version = detail.version, elsewhere = False, keys = WriteKey.confirm model.keys }, Cmd.map FormMsg cmd, Changed detail )

                Err failure ->
                    if failure.status == 409 then
                        ( { next | elsewhere = True }, Cmd.map FormMsg cmd, ReadAgain )

                    else
                        ( next
                        , Cmd.map FormMsg cmd
                        , if failure.status == 401 then
                            Lost

                          else
                            Quiet
                        )

        ShowSaved ->
            ( saved |> Maybe.map (\detail -> load detail { model | form = Form.init (form l) }) |> Maybe.withDefault model, Cmd.none, Quiet )


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx

        f =
            Form.fields (form l)

        v =
            Form.bind l FormMsg (form l) model.form
    in
    FormLayout.view [ FormLayout.id "hours-form", FormLayout.onSubmit Save, FormLayout.settings ctx.settings ]
        (Text.muted (Copy.hoursHelp l)
            :: (if model.elsewhere then
                    Alert.view
                        [ Alert.tone Theme.Warning
                        , Alert.id "hours-elsewhere"
                        , Alert.settings ctx.settings
                        , Alert.actions [ Button.view [ Button.id "hours-show-saved", Button.onClick ShowSaved, Button.settings ctx.settings ] (Copy.showSaved l) ]
                        ]
                        (Copy.changedElsewhere l)

                else
                    Html.text ""
               )
            :: Form.summary v
            :: HourRows.view ctx v f.hours model.form
            ++ [ FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                    , Button.view [ Button.primary, Button.submit, Button.id "hours-save", Button.settings ctx.settings ] (Copy.save l)
                    ]
               ]
        )
