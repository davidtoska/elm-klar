module ViewAs exposing (Model, Msg, Target, closedNote, init, open, overlays, update)

{-| The "View as" dialog, shared by the Member page and the tenant overview: a reason (10
characters or more), 15, 30 or 60 minutes, and read-only or with changes (only for staff who hold
`impersonate.write`). A refusal of the server, such as `supportAccessDisabled`, is shown in the
dialog. A start that worked is reported to the page (the tenant id), which tells Main to drop every
page model and load the session again.
-}

import Api
import Api.Impersonation as Impersonation
import Context exposing (Context)
import Copy.Support as Texts
import Html exposing (Html)
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme


type alias Target =
    { tenantId : Int
    , memberId : Int
    , memberName : String
    }


type alias Model =
    { dialog : ConfirmDialog.State
    , target : Maybe Target
    , reason : String
    , minutes : String
    , mode : String
    , keys : Api.Keys
    }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | ReasonChanged String
    | MinutesChosen String
    | ModeChosen String
    | Confirm
    | Cancel
    | Started (Result Api.Failure Int)


init : String -> Model
init id =
    { dialog = ConfirmDialog.init id
    , target = Nothing
    , reason = ""
    , minutes = "30"
    , mode = "read"
    , keys = Api.initKeys
    }


{-| Open the dialog for a member from the button with this id.
-}
open : Context -> String -> Target -> Model -> ( Model, Cmd Msg )
open context opener target model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.open opener model.dialog
    in
    ( { model
        | dialog = dialog
        , target = Just target
        , reason = ""
        , minutes = "30"
        , mode = "read"
        , keys = Api.initKeys
      }
    , Cmd.map DialogMsg cmd
    )


{-| The model after the update, a command, and the tenant id when the session started.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Int )
update context msg model =
    case msg of
        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Nothing )

        ReasonChanged text ->
            ( { model | reason = text }, Cmd.none, Nothing )

        MinutesChosen value ->
            ( { model | minutes = value }, Cmd.none, Nothing )

        ModeChosen value ->
            ( { model | mode = value }, Cmd.none, Nothing )

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, Nothing )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.dialog
                in
                ( { model | dialog = dialog, target = Nothing }, Cmd.map DialogMsg cmd, Nothing )

        Confirm ->
            case model.target of
                Just target ->
                    if ConfirmDialog.isBusy model.dialog || String.length (String.trim model.reason) < 10 then
                        ( model, Cmd.none, Nothing )

                    else
                        let
                            ( key, keys ) =
                                Api.takeKey context.keySeed model.keys
                        in
                        ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                        , Api.request
                            { locale = Settings.locale context.settings
                            , method = "POST"
                            , path = "/api/impersonations"
                            , key = key
                            , body =
                                Just
                                    (Impersonation.startBody
                                        { tenantId = target.tenantId
                                        , memberId = target.memberId
                                        , reason = model.reason
                                        , minutes = String.toInt model.minutes |> Maybe.withDefault 30
                                        , mode = model.mode
                                        }
                                    )
                            , decoder = Impersonation.startedDecoder
                            , toMsg = Started
                            }
                        , Nothing
                        )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Started result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok _ ->
                    ( { settled | target = Nothing }
                    , Cmd.none
                    , Maybe.map .tenantId model.target
                    )

                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) settled.dialog }, Cmd.none, Nothing )


{-| Why the "View as" button of the page is disabled, for the staff who have it.
-}
closedNote : Context -> Bool -> List (Html msg)
closedNote context open_ =
    if open_ || context.user.kind /= "staff" || not (Context.can context "impersonate.start") then
        []

    else
        [ Layout.stack [ Layout.id "view-as-closed" ] [ Text.caption (Texts.accessClosed (Settings.locale context.settings)) ] ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    case model.target of
        Nothing ->
            []

        Just target ->
            let
                locale =
                    Settings.locale context.settings

                writeAllowed =
                    Context.can context "impersonate.write"

                modeOptions =
                    (Radio.option "read" (Texts.modeName locale "read")
                        |> Radio.withDescription (Texts.modeReadHint locale)
                    )
                        :: (if writeAllowed then
                                [ Radio.option "write" (Texts.modeName locale "write")
                                    |> Radio.withDescription (Texts.modeWriteHint locale)
                                ]

                            else
                                []
                           )
            in
            [ ConfirmDialog.view DialogMsg
                [ ConfirmDialog.message (Texts.viewAsMessage locale)
                , ConfirmDialog.confirmLabel (Texts.startLabel locale)
                , ConfirmDialog.tone Theme.Info
                , ConfirmDialog.onConfirm Confirm
                , ConfirmDialog.onCancel Cancel
                , ConfirmDialog.confirmDisabled (String.length (String.trim model.reason) < 10)
                , ConfirmDialog.body
                    [ Layout.stack [ Layout.gap 3 ]
                        [ TextArea.view
                            [ TextArea.label (Texts.reasonLabel locale)
                            , TextArea.hint (Texts.reasonHint locale)
                            , TextArea.required
                            , TextArea.id "view-as-reason"
                            , TextArea.rows 3
                            , TextArea.value model.reason
                            , TextArea.onInput ReasonChanged
                            , TextArea.settings context.settings
                            ]
                        , Radio.view
                            [ Radio.label (Texts.durationLabel locale)
                            , Radio.id "view-as-minutes"
                            , Radio.horizontal
                            , Radio.options (List.map (\n -> Radio.option (String.fromInt n) (Texts.minutesOption locale n)) [ 15, 30, 60 ])
                            , Radio.selected (Just model.minutes)
                            , Radio.onChange MinutesChosen
                            ]
                        , Radio.view
                            [ Radio.label (Texts.modeLabel locale)
                            , Radio.id "view-as-mode"
                            , Radio.options modeOptions
                            , Radio.selected (Just model.mode)
                            , Radio.onChange ModeChosen
                            ]
                        ]
                    ]
                , ConfirmDialog.settings context.settings
                ]
                model.dialog
                (Texts.viewAsTitle locale target.memberName)
            ]
