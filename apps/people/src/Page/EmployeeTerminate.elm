module Page.EmployeeTerminate exposing (Model, Msg, Out(..), init, open, overlays, update)

{-| The terminate dialog of the record: last day, reason and, for a person with direct
reports, the successor who takes them over. What the server will cancel is listed before
the press: every scheduled change after the last day. The server's answer for the
successor (`successorRequired`) lands on the successor field.
-}

import Api
import Api.Employee exposing (Records)
import Context exposing (Context)
import Copy.Employee as C
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextInput as TextInput
import Ui
import Ui.Discard as Discard


type alias Fields =
    { lastDay : Form.Field (Maybe Date)
    , reason : Form.Field (Maybe String)
    , successor : Form.Field (Maybe String)
    , note : Form.Field String
    }


type alias Values =
    { lastDay : Date
    , reason : String
    , successor : Maybe String
    , note : Maybe String
    }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "terminate" Fields Values
        |> Spec.with (Spec.date "Last day" |> Spec.label (words "Siste arbeidsdag" "Last day") |> Spec.required |> Spec.serverKey "lastDay")
        |> Spec.with (Spec.choice Ids.string "Reason" |> Spec.label (words "Årsak" "Reason") |> Spec.required |> Spec.serverKey "reason")
        |> Spec.with (Spec.choice Ids.string "Successor" |> Spec.label (words "Ny leder for de direkte medarbeiderne" "Successor for the direct reports") |> Spec.serverKey "successorId")
        |> Spec.with (Spec.text "Note" |> Spec.label (words "Merknad" "Note") |> Spec.serverKey "note")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| `formKeys` are the keys of the open dialog, anew at each opening: a last day that was undone can be set
again, and only "try again" in the dialog is the same write. `keys` is what they are taken from.
-}
type alias Model =
    { id : Int
    , modal : Modal.State
    , discard : Discard.State
    , form : Form.State ()
    , managers : Remote (List (Select.Option String))
    , keys : KlarApi.Keys
    , formKeys : KlarApi.Keys
    }


type Msg
    = ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (KlarApi.Reply ())
    | GotOptions String (Result Remote.Problem (List Api.Employee.EmployeeOption))
    | DiscardMsg Discard.Msg


type Out
    = Stay
    | Terminated
    | Expired


init : Context -> Int -> Model
init ctx id =
    { id = id
    , modal = Modal.init "terminate-dialog"
    , discard = Discard.init "terminate-discard"
    , form = Form.init form
    , managers = Remote.NotAsked
    , keys = Context.keys ctx "terminate"
    , formKeys = Context.keys ctx "terminate"
    }


open : String -> Model -> ( Model, Cmd Msg )
open opener model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal

        ( keys, formKeys ) =
            KlarApi.newKeys model.keys
    in
    ( { model | modal = modal, form = Form.init form, keys = keys, formKeys = formKeys }, Cmd.map ModalMsg cmd )


reasons : Locale -> List (Select.Option String)
reasons l =
    [ Select.option "resignation" (words "Oppsigelse fra den ansatte" "Resignation" l)
    , Select.option "dismissal" (words "Oppsigelse fra arbeidsgiver" "Dismissal" l)
    , Select.option "retirement" (words "Pensjon" "Retirement" l)
    , Select.option "contractEnd" (words "Kontrakten utløper" "Contract end" l)
    , Select.option "other" (words "Annet" "Other" l)
    ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    case msg of
        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay )

        DiscardMsg inner ->
            let
                next =
                    Discard.update { toModal = ModalMsg, toDiscard = DiscardMsg } (Discard.ofForm model.form) inner model.modal model.discard
            in
            ( { model | modal = next.modal, discard = next.discard }, next.cmd, Stay )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                text =
                    Form.query fields.successor state

                search =
                    if text /= Form.query fields.successor model.form && String.length text >= 2 then
                        Api.get (Ui.lang ctx) ("/api/employee-options?q=" ++ text) Api.Employee.employeeOptionsDecoder (GotOptions text)

                    else
                        Cmd.none
            in
            ( { model | form = state }, Cmd.batch [ Cmd.map FormMsg cmd, search ], Stay )

        GotOptions text result ->
            if text /= Form.query fields.successor model.form then
                ( model, Cmd.none, Stay )

            else
                ( { model | managers = Remote.settle model.managers (Result.map (List.map (\o -> Select.option (String.fromInt o.id) (o.name ++ " · " ++ o.number))) result) }
                , Cmd.none
                , if Ui.expired result then
                    Expired

                  else
                    Stay
                )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, Stay )

            else
                let
                    attempt =
                        Form.submit (Ui.lang ctx) form model.form
                in
                case attempt.request of
                    Just request ->
                        let
                            ( formKeys, cmd ) =
                                Api.write (Ui.lang ctx)
                                    { method = "POST", url = "/api/employees/" ++ String.fromInt model.id ++ "/termination", body = Just (body request.values) }
                                    (D.succeed ())
                                    (Replied request.ticket)
                                    model.formKeys
                        in
                        ( { model | form = attempt.state, formKeys = formKeys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], Stay )

                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

        Replied ticket reply ->
            let
                ( formKeys, result ) =
                    KlarApi.settle reply model.formKeys

                outcome =
                    result |> Result.map (\_ -> words "Siste dag er satt." "The last day is set." (Ui.lang ctx)) |> Result.mapError KlarApi.submissionError

                ( state, cmd ) =
                    Form.finish ticket outcome form model.form
            in
            case result of
                Ok _ ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.modal
                    in
                    ( { model | form = Form.markClean state, formKeys = formKeys, modal = modal }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg mcmd ], Terminated )

                Err _ ->
                    ( { model | form = state, formKeys = formKeys }
                    , Cmd.map FormMsg cmd
                    , if Ui.expired result then
                        Expired

                      else
                        Stay
                    )


body : Values -> E.Value
body v =
    E.object
        ([ ( "lastDay", E.string (Date.toIso v.lastDay) ), ( "reason", E.string v.reason ) ]
            ++ (v.successor |> Maybe.andThen String.toInt |> Maybe.map (\n -> [ ( "successorId", E.int n ) ]) |> Maybe.withDefault [])
            ++ (v.note
                    |> Maybe.map String.trim
                    |> Maybe.andThen
                        (\n ->
                            if n == "" then
                                Nothing

                            else
                                Just [ ( "note", E.string n ) ]
                        )
                    |> Maybe.withDefault []
               )
        )


overlays : Context -> Remote Records -> Model -> List (Overlay Msg)
overlays ctx records model =
    let
        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        scheduled =
            case Remote.toMaybe records of
                Just r ->
                    (r.job |> Maybe.withDefault [] |> List.filter (\x -> x.state == "scheduled") |> List.map (\x -> Ui.day ctx x.effectiveFrom ++ ": " ++ x.title))
                        ++ (r.pay |> Maybe.withDefault [] |> List.filter (\x -> x.state == "scheduled") |> List.map (\x -> Ui.day ctx x.effectiveFrom ++ ": " ++ Ui.t ctx C.payChangeShort))

                Nothing ->
                    []
    in
    [ Modal.view ModalMsg
        [ Modal.medium
        , Modal.busy saving
        , Modal.onRequestClose (DiscardMsg Discard.request)
        , Modal.settings ctx.settings
        ]
        model.modal
        (Ui.t ctx C.endEmployment)
        [ FormLayout.view [ FormLayout.id "terminate", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
            [ Form.summary v
            , FormLayout.grid 2
                [ Form.datePicker v fields.lastDay [ DatePicker.settings ctx.settings ]
                , Form.select v fields.reason (Remote.Loaded (reasons (Ui.lang ctx))) [ Select.settings ctx.settings ]
                ]
            , Form.select v fields.successor model.managers [ Select.serverSearch, Select.settings ctx.settings ]
            , Form.textInput v fields.note [ TextInput.settings ctx.settings ]
            , Layout.stack [ Layout.gap 1 ]
                (Text.muted (Ui.t ctx C.willBeCancelled)
                    :: (if List.isEmpty scheduled then
                            [ Text.muted (Ui.t ctx C.none) ]

                        else
                            List.map Text.muted scheduled
                       )
                )
            , Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.id "terminate-cancel", Button.onClick (DiscardMsg Discard.request), Button.settings ctx.settings ] (Ui.t ctx C.cancelEdit)
                , Button.view [ Button.danger, Button.submit, Button.icon Icon.check, Button.id "terminate-save", Button.loading saving, Button.settings ctx.settings ] (Ui.t ctx C.endEmployment)
                ]
            ]
        ]
    , Discard.view ctx DiscardMsg model.discard
    ]
