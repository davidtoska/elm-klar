module Billing.Trial exposing (Model, Msg, init, open, overlay, update)

{-| Extend trial (staff, `subscription.manage`): days 1 to 30 and a typed reason. The server allows
two extensions; the third is 409 `trialLimit`, shown on the dialog.
-}

import Api
import Context exposing (Context, Out(..))
import Copy.Change as Texts
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Transport


type alias Model =
    { modal : Modal.State
    , tenant : Int
    , days : NumberInput.State
    , reason : String
    , daysError : Maybe String
    , reasonError : Maybe String
    , busy : Bool
    , keys : KlarApi.Keys
    , done : Bool
    }


type Msg
    = ModalMsg Modal.Msg
    | DaysMsg NumberInput.Msg
    | ReasonInput String
    | Send
    | Done (KlarApi.Reply ())
    | Close


init : Model
init =
    { modal = Modal.init "extend-trial-dialog"
    , tenant = 0
    , days = NumberInput.init "extend-trial-days"
    , reason = ""
    , daysError = Nothing
    , reasonError = Nothing
    , busy = False
    , keys = KlarApi.keys ""
    , done = False
    }


{-| The opener's id is `billing-extend-trial`.
-}
open : Context -> Int -> Model -> ( Model, Cmd Msg )
open context tenant model =
    let
        ( modal, cmd ) =
            Modal.open "billing-extend-trial" model.modal
    in
    ( { model
        | modal = modal
        , tenant = tenant
        , days = NumberInput.setValue (Just 7) model.days
        , reason = ""
        , daysError = Nothing
        , reasonError = Nothing
        , busy = False
        , keys = KlarApi.keys ""
      }
    , Cmd.map ModalMsg cmd
    )


{-| `done` is set when the trial was extended: the page reads the subscription again and clears it.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] ))

        Close ->
            Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] ))

        DaysMsg inner ->
            NumberInput.update inner model.days |> (\( days, cmd ) -> ( { model | days = days }, Cmd.map DaysMsg cmd, [] ))

        ReasonInput text ->
            ( { model | reason = text }, Cmd.none, [] )

        Send ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, request ) =
                        Context.write context
                            { method = "POST"
                            , url = "/api/tenants/" ++ String.fromInt model.tenant ++ "/subscription/extend-trial"
                            , body =
                                Just
                                    (Encode.object
                                        [ ( "days", Encode.int (NumberInput.value model.days |> Maybe.map round |> Maybe.withDefault 0) )
                                        , ( "reason", Encode.string model.reason )
                                        ]
                                    )
                            }
                            (Decode.succeed ())
                            model.keys
                in
                ( { model | busy = True, keys = keys, daysError = Nothing, reasonError = Nothing }
                , Transport.send locale request Done
                , []
                )

        Done reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok () ->
                    Modal.close settled.modal |> (\( modal, cmd ) -> ( { settled | modal = modal, done = True }, Cmd.map ModalMsg cmd, [ Notify Theme.Success (Texts.extendDone locale) ] ))

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else if KlarApi.code failure == "trialLimit" then
                        ( { settled | daysError = Just (Texts.trialLimit locale) }, Cmd.none, [] )

                    else if Remote.kind failure == Remote.validation then
                        ( { settled | daysError = Api.fieldMessage "days" failure, reasonError = Api.fieldMessage "reason" failure }, Cmd.none, Context.refused locale [ ( "days", "extend-trial-days" ), ( "reason", "extend-trial-reason" ) ] failure )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger (Api.message locale failure) ] )


overlay : Context -> Model -> Overlay Msg
overlay context model =
    let
        locale =
            Settings.locale context.settings
    in
    Modal.view ModalMsg
        [ Modal.small
        , Modal.onRequestClose Close
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "extend-trial-close", Button.onClick Close, Button.settings context.settings ] (Texts.closeLabel locale)
            , Button.view [ Button.primary, Button.id "extend-trial-send", Button.loading model.busy, Button.onClick Send, Button.settings context.settings ] (Texts.sendExtend locale)
            ]
        , Modal.settings context.settings
        ]
        model.modal
        (Texts.extendTitle locale)
        [ Layout.stack [ Layout.gap 3 ]
            [ NumberInput.view DaysMsg
                [ NumberInput.label (Texts.dayCount locale)
                , NumberInput.min 1
                , NumberInput.max 30
                , NumberInput.decimals 0
                , NumberInput.errorMaybe model.daysError
                , NumberInput.settings context.settings
                ]
                model.days
            , TextArea.view
                [ TextArea.id "extend-trial-reason"
                , TextArea.label (Texts.reasonLabel locale)
                , TextArea.value model.reason
                , TextArea.onInput ReasonInput
                , TextArea.rows 3
                , TextArea.errorMaybe model.reasonError
                , TextArea.settings context.settings
                ]
            ]
        ]
