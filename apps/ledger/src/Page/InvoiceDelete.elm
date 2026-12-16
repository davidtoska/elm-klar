module Page.InvoiceDelete exposing (Model, Msg, button, init, overlay, update)

{-| "Delete draft" on the invoice page: a button, a `ConfirmDialog` and the DELETE request. A
sales user may delete only their own drafts; the server answers 403 `notYours` otherwise and the
dialog shows it. Split out of `Page.Invoice`, which is near the size bar.
-}

import Api
import Copy.InvoiceDelete as D
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Icon as Icon
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route
import Ui exposing (Effect(..))


type alias Model =
    { confirm : ConfirmDialog.State
    , keys : Api.Keys
    }


type Msg
    = Ask
    | Cancel
    | Confirm
    | DialogMsg ConfirmDialog.Msg
    | Deleted (Result Api.Failure ())


init : String -> Model
init seed =
    { confirm = ConfirmDialog.init "invoice-delete-dialog", keys = Api.initKeys (seed ++ "-delete") }


update : Settings -> Int -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings id msg model =
    case msg of
        Ask ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "invoice-delete" (ConfirmDialog.clearFailure model.confirm)
            in
            ( { model | confirm = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        Cancel ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.confirm
                in
                ( { model | confirm = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        Confirm ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( key, keys ) =
                        Api.takeKey model.keys
                in
                ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }
                , Api.requestIn (Settings.locale settings)
                    { method = "DELETE"
                    , path = "/api/invoices/" ++ String.fromInt id
                    , key = key
                    , body = Nothing
                    , decoder = Decode.succeed ()
                    , toMsg = Deleted
                    }
                , NoEffect
                )

        Deleted result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok () ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.confirm
                    in
                    ( { model | confirm = dialog, keys = keys }, Cmd.map DialogMsg cmd, GoTo (Route.href Route.Invoices) )

                Err failure ->
                    ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm, keys = keys }
                    , Cmd.none
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )


button : Settings -> Model -> Html Msg
button settings model =
    Button.view
        [ Button.ghost
        , Button.danger
        , Button.icon Icon.trash
        , Button.id "invoice-delete"
        , Button.loading (ConfirmDialog.isBusy model.confirm)
        , Button.onClick Ask
        , Button.settings settings
        ]
        (D.deleteDraft (Settings.locale settings))


overlay : Settings -> Model -> Overlay Msg
overlay settings model =
    let
        locale =
            Settings.locale settings
    in
    ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (D.body locale)
        , ConfirmDialog.confirmLabel (D.confirm locale)
        , ConfirmDialog.cancelLabel (D.cancel locale)
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel Cancel
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (D.title locale)
