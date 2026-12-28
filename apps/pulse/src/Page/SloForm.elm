module Page.SloForm exposing (Event(..), Model, Msg, init, open, update, view)

{-| The modal that creates or changes an SLO, shared by the list (screen 28) and the detail. The page that
holds it passes the messages through and acts on the `Event` it answers with.
-}

import Api
import Api.Catalogue as Catalogue
import Api.Slos as Slos exposing (Slo)
import Context exposing (Context)
import Copy.Slos as Copy
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Teams


type alias Fields =
    { name : Form.Field String
    , service : Form.Field (Maybe String)
    , sli : Form.Field (Maybe String)
    , target : Form.Field (Maybe Float)
    , latencyMs : Form.Field (Maybe Float)
    , windowDays : Form.Field (Maybe Int)
    }


type alias Values =
    { name : String
    , service : String
    , sli : String
    , target : Float
    , latencyMs : Maybe Float
    , windowDays : Int
    }


form : Form.Form () Fields Values
form =
    Spec.define "slo" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (named "Name" "Navn") |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.string "Service" |> Spec.label (named "Service" "Tjeneste") |> Spec.required |> Spec.serverKey "serviceKey")
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.label (named "Kind" "Type") |> Spec.required |> Spec.initial (Just "availability") |> Spec.serverKey "sli")
        |> Spec.with (Spec.number "Target" |> Spec.label (named "Target (%)" "Mål (%)") |> Spec.required |> Spec.range 90 99.999 |> Spec.initial (Just 99.9) |> Spec.serverKey "targetPpm")
        |> Spec.with (Spec.number "Threshold" |> Spec.label (named "Latency threshold (ms)" "Grense for responstid (ms)") |> Spec.whole |> Spec.range 10 60000 |> Spec.serverKey "latencyMs")
        |> Spec.with (Spec.choice Ids.int "Window" |> Spec.label (named "Window" "Vindu") |> Spec.required |> Spec.initial (Just 28) |> Spec.serverKey "windowDays")
        |> Spec.shownWhen isLatency .latencyMs
        |> Spec.requiredWhen isLatency .latencyMs
        |> Spec.build


isLatency : Fields -> Form.State () -> Bool
isLatency handles state =
    Form.get handles.sli state == Just "latency"


named : String -> String -> Locale -> String
named en nb locale =
    Locale.pick locale { en = en, nb = nb }


fields : Fields
fields =
    Form.fields form


type alias Model =
    { dialog : Modal.State
    , form : Form.State ()
    , editing : Maybe Slo
    , services : Remote (List ( String, String ))
    , keys : KlarApi.Keys
    }


type Msg
    = DialogMsg Modal.Msg
    | FormMsg Form.Msg
    | Close
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Slo)
    | GotServices (Result Remote.Problem (List ( String, String )))


{-| What the page that holds the form should do about an answer.
-}
type Event
    = NoEvent
    | Done String
    | Conflicted
    | SessionOver


init : String -> Model
init seed =
    { dialog = Modal.init "slo-dialog"
    , form = Form.init form
    , editing = Nothing
    , services = Remote.NotAsked
    , keys = KlarApi.keys seed
    }


{-| Open the form empty (`Nothing`) or on an SLO.
-}
open : Context -> Maybe Slo -> Model -> ( Model, Cmd Msg )
open ctx editing model =
    let
        ( dialog, cmd ) =
            Modal.open
                (case editing of
                    Just slo ->
                        "edit-slo-" ++ String.fromInt slo.id

                    Nothing ->
                        "new-slo"
                )
                model.dialog

        blank =
            Form.init form

        state =
            case editing of
                Just slo ->
                    blank
                        |> Form.set fields.name slo.name
                        |> Form.set fields.service (Just slo.serviceKey)
                        |> Form.set fields.sli (Just slo.sli)
                        |> Form.set fields.target (Just (toFloat slo.targetPpm / 10000))
                        |> Form.set fields.latencyMs (Maybe.map toFloat slo.latencyMs)
                        |> Form.set fields.windowDays (Just slo.windowDays)
                        |> Form.markClean

                Nothing ->
                    blank
    in
    ( { model | dialog = dialog, form = state, keys = KlarApi.keys (ctx.keySeed ++ "-form"), editing = editing, services = Remote.refresh model.services }
    , Cmd.batch [ Cmd.map DialogMsg cmd, loadServices ctx ]
    )


loadServices : Context -> Cmd Msg
loadServices ctx =
    Api.get (Settings.locale ctx.settings)
        "/services?pageSize=200&sort=name&dir=asc"
        (KlarApi.pageDecoder Catalogue.serviceRowDecoder
            -- an SLO is the service's team's: only the services the person may write for
            |> D.map (.rows >> List.filter (.team >> .id >> Teams.owns ctx) >> List.map (\r -> ( r.key, r.name ++ " (" ++ r.key ++ ")" )))
        )
        GotServices


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Event )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEvent )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEvent )

        Close ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEvent )

        GotServices result ->
            case Api.settle model.services result of
                ( services, ended ) ->
                    ( { model | services = services }
                    , Cmd.none
                    , if ended then
                        SessionOver

                      else
                        NoEvent
                    )

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                ( keys, cmd ) =
                    case ( attempt.request, model.editing ) of
                        ( Just request, Just old ) ->
                            Slos.update l old (draft request.values) (Saved request.ticket) model.keys

                        ( Just request, Nothing ) ->
                            Slos.create l (draft request.values) (Saved request.ticket) model.keys

                        ( Nothing, _ ) ->
                            ( model.keys, Cmd.none )
            in
            ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], NoEvent )

        Saved ticket reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> saved l ticket result { model | keys = keys })


saved : Locale -> Submission.Ticket -> Result Remote.Problem Slo -> Model -> ( Model, Cmd Msg, Event )
saved l ticket result model =
    case result of
        Ok slo ->
            let
                text =
                    if model.editing == Nothing then
                        Copy.created l slo.name

                    else
                        Copy.saved l slo.name

                ( state, cmd ) =
                    Form.finish ticket (Ok text) form model.form

                ( dialog, dialogCmd ) =
                    Modal.close model.dialog
            in
            ( { model | form = state, dialog = dialog }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg dialogCmd ], Done text )

        Err failure ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (KlarApi.submissionError failure)) form model.form
            in
            ( { model | form = state }
            , Cmd.map FormMsg cmd
            , if KlarApi.sessionEnded failure then
                SessionOver

              else if Remote.kind failure == Remote.conflict then
                Conflicted

              else
                NoEvent
            )


draft : Values -> Slos.Draft
draft v =
    { name = v.name
    , serviceKey = v.service
    , sli = v.sli
    , latencyMs =
        if v.sli == "latency" then
            Maybe.map round v.latencyMs

        else
            Nothing
    , targetPpm = round (v.target * 10000)
    , windowDays = v.windowDays
    }


view : Context -> Model -> Overlay Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        sliOptions =
            [ Select.option "availability" (Copy.availability l), Select.option "latency" (Copy.latency l) ]

        windows =
            List.map (\d -> Select.option d (Copy.windowDays l d)) [ 7, 28, 30 ]

        services =
            Remote.map
                (\pairs ->
                    (case model.editing of
                        Just slo ->
                            if List.any (\( key, _ ) -> key == slo.serviceKey) pairs then
                                pairs

                            else
                                ( slo.serviceKey, slo.serviceName ) :: pairs

                        Nothing ->
                            pairs
                    )
                        |> List.map (\( key, label ) -> Select.option key label)
                )
                model.services
    in
    Modal.view DialogMsg
        [ Modal.large, Modal.onRequestClose Close, Modal.settings ctx.settings ]
        model.dialog
        (if model.editing == Nothing then
            Copy.newSlo l

         else
            Copy.editSlo l
        )
        [ FormLayout.view [ FormLayout.id "slo-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
            [ Form.summary v
            , FormLayout.grid 2
                [ FormLayout.fullRow (Form.textInput v fields.name [])
                , Form.select v fields.service services []
                , Form.select v fields.sli (Remote.Loaded sliOptions) []
                , Form.numberInput v fields.target [ NumberInput.step 0.01, NumberInput.suffixText "%" ]
                , Form.numberInput v fields.latencyMs [ NumberInput.step 10, NumberInput.suffixText "ms" ]
                , Form.select v fields.windowDays (Remote.Loaded windows) []
                ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.onClick Close, Button.settings ctx.settings ] (Copy.cancel l)
                , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "slo-save", Button.settings ctx.settings ]
                    (if model.editing == Nothing then
                        Copy.createSlo l

                     else
                        Copy.saveSlo l
                    )
                ]
            ]
        ]
