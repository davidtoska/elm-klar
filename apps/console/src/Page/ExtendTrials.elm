module Page.ExtendTrials exposing (Model, Msg, init, open, overlay, update)

{-| The bulk "Extend trial…" of the Tenants list (S20): days and a reason for the chosen tenants. The
server skips the ones that are not in trial or at the limit and says how many; the list reads its
rows again when `done` is set.
-}

import Api
import Api.Tenants as Tenants
import Context exposing (Context, Out(..))
import Copy.Change as Texts
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.Theme as Theme


type alias Model =
    { modal : Modal.State
    , days : NumberInput.State
    , reason : String
    , daysError : Maybe String
    , reasonError : Maybe String
    , busy : Bool
    , sent : Int
    , done : Bool
    }


type Msg
    = ModalMsg Modal.Msg
    | DaysMsg NumberInput.Msg
    | ReasonInput String
    | Send
    | Done (Result Api.Failure { extended : Int, skipped : Int })
    | Close


init : Model
init =
    { modal = Modal.init "extend-trials-dialog"
    , days = NumberInput.init "extend-trials-days"
    , reason = ""
    , daysError = Nothing
    , reasonError = Nothing
    , busy = False
    , sent = 0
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
    ( { model | modal = modal, days = NumberInput.setValue (Just 7) model.days, reason = "", daysError = Nothing, reasonError = Nothing, busy = False }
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
                    ( { model | busy = True, sent = model.sent + 1, daysError = Nothing, reasonError = Nothing }
                    , Api.request
                        { locale = locale
                        , method = "POST"
                        , path = "/api/tenants/extend-trials"
                        , key = "console-" ++ context.keySeed ++ "-extend-trials-" ++ String.fromInt model.sent
                        , body =
                            Just
                                (Tenants.extendBody
                                    { days = NumberInput.value model.days |> Maybe.map round |> Maybe.withDefault 0, reason = model.reason }
                                    chosen
                                )
                        , decoder = Tenants.extendDecoder
                        , toMsg = Done
                        }
                    , []
                    )

                _ ->
                    ( model, Cmd.none, [] )

        Done (Ok result) ->
            Modal.close model.modal
                |> (\( modal, cmd ) ->
                        ( { model | modal = modal, busy = False, done = True }
                        , Cmd.map ModalMsg cmd
                        , [ Notify Theme.Success (Texts.bulkExtended locale result.extended result.skipped) ]
                        )
                   )

        Done (Err failure) ->
            if failure.status == 401 then
                ( { model | busy = False }, Cmd.none, [ SessionEnded ] )

            else if failure.status == 422 then
                ( { model | busy = False, daysError = Api.fieldMessage "days" failure, reasonError = Api.fieldMessage "reason" failure }, Cmd.none, Context.refused [ ( "days", "extend-trials-days" ), ( "reason", "extend-trials-reason" ) ] failure )

            else
                ( { model | busy = False }, Cmd.none, [ Notify Theme.Danger failure.message ] )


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
