module Page.ExtendTrials exposing (Model, Msg, init, open, overlay, update)

{-| The bulk "Extend trial…" of the Tenants list (S20): days and a reason for the chosen tenants. The
server skips the ones that are not in trial or at the limit and says how many; the list reads its
rows again when `done` is set.
-}

import Api
import Api.Tenants as Tenants
import Context exposing (Context, Out(..))
import Copy.Change as Texts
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
    | Done (KlarApi.Reply { extended : Int, skipped : Int })
    | Close


init : Model
init =
    { modal = Modal.init "extend-trials-dialog"
    , days = NumberInput.init "extend-trials-days"
    , reason = ""
    , daysError = Nothing
    , reasonError = Nothing
    , busy = False
    , keys = KlarApi.keys ""
    , done = False
    }


{-| The opener's id is `tenants-bulk-extend`.
-}
open : Model -> ( Model, Cmd Msg )
open model =
    let
        ( modal, cmd ) =
            Modal.open "tenants-bulk-extend" model.modal
    in
    ( { model | modal = modal, days = NumberInput.setValue (Just 7) model.days, reason = "", daysError = Nothing, reasonError = Nothing, busy = False, keys = KlarApi.keys "" }
    , Cmd.map ModalMsg cmd
    )


update : Context -> Maybe Tenants.BulkTarget -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context target msg model =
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
            case ( target, model.busy ) of
                ( Just chosen, False ) ->
                    let
                        ( keys, request ) =
                            Context.write context
                                { method = "POST"
                                , url = "/api/tenants/extend-trials"
                                , body =
                                    Just
                                        (Tenants.extendBody
                                            { days = NumberInput.value model.days |> Maybe.map round |> Maybe.withDefault 0, reason = model.reason }
                                            chosen
                                        )
                                }
                                Tenants.extendDecoder
                                model.keys
                    in
                    ( { model | busy = True, keys = keys, daysError = Nothing, reasonError = Nothing }
                    , Transport.send locale request Done
                    , []
                    )

                _ ->
                    ( model, Cmd.none, [] )

        Done reply ->
            let
                ( keys, answer ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case answer of
                Ok result ->
                    Modal.close settled.modal
                        |> (\( modal, cmd ) ->
                                ( { settled | modal = modal, done = True }
                                , Cmd.map ModalMsg cmd
                                , [ Notify Theme.Success (Texts.bulkExtended locale result.extended result.skipped) ]
                                )
                           )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else if Remote.kind failure == Remote.validation then
                        ( { settled | daysError = Api.fieldMessage "days" failure, reasonError = Api.fieldMessage "reason" failure }, Cmd.none, Context.refused locale [ ( "days", "extend-trials-days" ), ( "reason", "extend-trials-reason" ) ] failure )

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
            [ Button.view [ Button.secondary, Button.id "extend-trials-close", Button.onClick Close, Button.settings context.settings ] (Texts.closeLabel locale)
            , Button.view [ Button.primary, Button.id "extend-trials-send", Button.loading model.busy, Button.onClick Send, Button.settings context.settings ] (Texts.sendExtend locale)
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
                [ TextArea.id "extend-trials-reason"
                , TextArea.label (Texts.reasonLabel locale)
                , TextArea.value model.reason
                , TextArea.onInput ReasonInput
                , TextArea.rows 3
                , TextArea.errorMaybe model.reasonError
                , TextArea.settings context.settings
                ]
            ]
        ]
