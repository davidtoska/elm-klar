module Page.People.Hours exposing (Model, Msg, Result_(..), again, fill, init, isDirty, left, refused, stored, update, view)

{-| A person's own working hours: rows of weekday, from and to. The rows are the form's; the version
they were read at goes with the save, so that hours changed in another window are not overwritten.
-}

import Api
import Api.People as People exposing (Detail)
import Context exposing (Context, Out)
import Copy.People as Copy
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Problem)
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Left as Left
import Page.People.HourRows as HourRows


type alias Fields =
    { hours : Form.Field (Form.Rows HourRows.Fields) }


type alias Values =
    { hours : List HourRows.Values }


form : Form.Form () Fields Values
form =
    Spec.define "hours" Fields Values
        |> Spec.with (HourRows.spec "hours")
        |> Spec.build


type alias Model =
    { form : Form.State ()
    , version : Int
    , elsewhere : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Detail)
    | ShowSaved
    | Told


{-| What the page does after a message: nothing, show the saved person, or read the person again.
-}
type Result_
    = Quiet
    | Changed Detail
    | Lost
    | ReadAgain


{-| The settings and the page of a person hold one each, and each gives a seed of its own.
-}
init : String -> Model
init seed =
    { form = Form.init form, version = 0, elsewhere = False, keys = KlarApi.keys (seed ++ "-hours") }


{-| The hours of another person: nothing in the form yet; the keys of the writes go on.
-}
again : Model -> Model
again model =
    { model | form = Form.init form, version = 0, elsewhere = False }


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
        | form = Form.fillRows (Form.fields form).hours HourRows.put detail.hours model.form |> Form.markClean
        , version = detail.version
        , elsewhere = False
    }


{-| What the form says about a save that was refused. The record was changed elsewhere (409): nothing when
the page has `told` it in an alert with a way on ("Save again ..."), since no field is wrong; else the
words of the server, without a field.
-}
refused : Bool -> Locale.Locale -> Problem -> Submission.Error
refused told l failure =
    if Remote.kind failure /= Remote.conflict then
        KlarApi.submissionError failure

    else if told then
        Submission.Rejected []

    else
        Submission.Rejected [ { field = "", message = Api.message l failure } ]


{-| The record as it is stored now, when a save was refused because somebody else changed it.
-}
stored : Decoder a -> Result Problem b -> Maybe a
stored decoder result =
    case result of
        Err failure ->
            if Remote.kind failure == Remote.conflict then
                Remote.extension "current" decoder failure

            else
                Nothing

        Ok _ ->
            Nothing


update : Context -> Maybe Detail -> Msg -> Model -> ( Model, Cmd Msg, Result_ )
update ctx saved msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Quiet ))

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                next =
                    { model | form = attempt.state }
            in
            case attempt.request of
                Just request ->
                    let
                        ( keys, cmd ) =
                            Api.write (People.saveHours ctx.user.email model.version (List.map HourRows.hourOf request.values.hours)) (Saved request.ticket) model.keys
                    in
                    ( { next | keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], Quiet )

                Nothing ->
                    ( next, Cmd.map FormMsg attempt.cmd, Quiet )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Copy.saved l) result |> Result.mapError (refused True l)) form model.form

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok detail ->
                    ( { next | version = detail.version, elsewhere = False }, Cmd.map FormMsg cmd, Changed detail )

                Err failure ->
                    if Remote.kind failure == Remote.conflict then
                        ( { next | elsewhere = True }, Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "hours-elsewhere" Told ], ReadAgain )

                    else
                        ( next
                        , Cmd.map FormMsg cmd
                        , if KlarApi.sessionEnded failure then
                            Lost

                          else
                            Quiet
                        )

        ShowSaved ->
            let
                next =
                    saved |> Maybe.map (\detail -> load detail { model | form = Form.init form }) |> Maybe.withDefault model
            in
            ( next
            , Form.rowFields (Form.fields form).hours next.form |> List.head |> Maybe.map (.day >> Form.focus >> Cmd.map FormMsg) |> Maybe.withDefault Cmd.none
            , Quiet
            )

        Told ->
            ( model, Cmd.none, Quiet )


{-| The answer to a save of hours whose page was left before it came.
-}
left : Locale -> Msg -> List Out
left l msg =
    case msg of
        Saved _ reply ->
            KlarApi.settle reply (KlarApi.keys "") |> Tuple.second |> Left.answered l (\_ -> Copy.saved l)

        _ ->
            []


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx

        f =
            Form.fields form

        v =
            Form.bind l FormMsg form model.form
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
