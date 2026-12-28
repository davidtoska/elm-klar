module Page.PaymentRun exposing (Model, Msg, init, overlays, update, view)

{-| One payment run (`/bills/pay/3`, S36): the bills it pays, the file for the bank, how far the bank
is, and taking the run back while nothing of it is paid.
-}

import Api.PaymentRuns exposing (Item, Run)
import Context exposing (Context)
import Copy
import Copy.Bills as B
import Copy.Lists as Lists
import Copy.PaymentRuns as P
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , run : Remote Run
    , table : Table.State Int
    , confirm : ConfirmDialog.State
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Run)
    | Reload
    | TableMsg Table.Msg
    | Ask
    | Confirm
    | Keep
    | ConfirmMsg ConfirmDialog.Msg
    | Cancelled (KlarApi.Reply Run)


init : String -> Int -> ( Model, Cmd Msg )
init seed id =
    ( { id = id
      , run = Remote.Loading
      , table = Table.init "payment-run-bills"
      , confirm = ConfirmDialog.init "payment-run-cancel-dialog"
      , keys = KlarApi.keys (seed ++ "-payrun-cancel")
      }
    , load id
    )


path : Int -> String
path id =
    "/api/payment-runs/" ++ String.fromInt id


load : Int -> Cmd Msg
load id =
    Ui.get (path id) Api.PaymentRuns.runDecoder Got


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        Got result ->
            Ui.settle model.run result |> (\( run, effect ) -> ( { model | run = run }, Cmd.none, effect ))

        Reload ->
            ( { model | run = Remote.refresh model.run }, load model.id, NoEffect )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect ))

        Ask ->
            ConfirmDialog.open "payment-run-cancel" (ConfirmDialog.clearFailure model.confirm) |> dialog model

        Keep ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                ConfirmDialog.close model.confirm |> dialog model

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> dialog model

        Confirm ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( keys, send ) =
                        Ui.write (Settings.locale settings)
                            { method = "POST", url = path model.id ++ "/cancel", body = Nothing }
                            Api.PaymentRuns.runDecoder
                            Cancelled
                            model.keys
                in
                ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, send, NoEffect )

        Cancelled reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok run ->
                    ConfirmDialog.close model.confirm |> dialog { settled | run = Remote.Loaded run }

                Err failure ->
                    ( { settled | confirm = ConfirmDialog.setFailed failure model.confirm }, Cmd.none, Ui.unauthorized failure )


dialog : Model -> ( ConfirmDialog.State, Cmd ConfirmDialog.Msg ) -> ( Model, Cmd Msg, Effect )
dialog model ( state, cmd ) =
    ( { model | confirm = state }, Cmd.map ConfirmMsg cmd, NoEffect )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.run
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader settings
            { title = loaded |> Maybe.map .number |> Maybe.withDefault (P.run locale)
            , subtitle = ""
            , back = Just ( Route.href Route.PaymentRuns, P.title locale )
            , actions = loaded |> Maybe.map (actions context) |> Maybe.withDefault []
            , badges = loaded |> Maybe.map (\r -> [ Badge.view [ Badge.tone (tone r.state), Badge.settings settings ] (P.state locale r.state r.paidCount (List.length r.items)) ]) |> Maybe.withDefault []
            }
            :: RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.run
                (viewRun settings model.table)
        )


actions : Context -> Run -> List (Html Msg)
actions context run =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    if run.state == "cancelled" then
        []

    else
        [ if run.state == "waiting" && Context.can context "payment.register" then
            Button.view
                [ Button.id "payment-run-cancel"
                , Button.secondary
                , Button.icon Icon.close
                , Button.onClick Ask
                , Button.disabled (run.paidCount > 0)
                , Button.settings settings
                ]
                (P.cancelRun locale)

          else
            Html.text ""
        , Button.view
            [ Button.id "payment-run-file"
            , Button.primary
            , Button.icon Icon.download
            , Button.href (Link.serverFile { url = path run.id ++ "/remittance.csv", fileName = String.toLower run.number ++ ".csv" })
            , Button.settings settings
            ]
            (P.download locale)
        ]


viewRun : Settings -> Table.State Int -> Run -> List (Html Msg)
viewRun settings table run =
    let
        locale =
            Settings.locale settings
    in
    [ if run.state == "waiting" then
        Alert.view [ Alert.tone Theme.Info, Alert.id "payment-run-waiting", Alert.settings settings ]
            (P.waitingText locale
                ++ (if run.paidCount > 0 then
                        " " ++ P.cannotCancel locale

                    else
                        ""
                   )
            )

      else
        Html.text ""
    , Card.view [ Card.title (P.run locale), Card.headingLevel 2, Card.id "payment-run-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (P.payDate locale) (Ui.date settings run.payDate)
            , DescriptionList.text (P.payFrom locale) (P.bankName locale run ++ " " ++ run.bankAccountNo)
            , DescriptionList.text (P.total locale) (Ui.money settings run.total)
            , DescriptionList.text (P.createdBy locale) run.createdBy
            ]
        ]
    , Card.view [ Card.title (P.bills locale), Card.headingLevel 2, Card.id "payment-run-items" ]
        [ Table.view TableMsg
            [ Table.ariaLabel (P.bills locale)
            , Table.settings settings
            , Table.columns (columns settings run)
            , Table.rowId Ids.int .billId
            , Table.remote (Remote.Loaded run.items)
            ]
            table
        ]
    ]


columns : Settings -> Run -> List (Table.Column Item Msg)
columns settings run =
    let
        locale =
            Settings.locale settings

        -- A bill of a cancelled run waits for nothing here: it is free for another run.
        stateOf item =
            if run.state == "cancelled" && item.state == "waiting" then
                "out"

            else
                item.state
    in
    [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 125, Table.cell (\i -> ListKit.link settings (Route.BillDetail i.billId) i.number) ]
    , Table.text (Table.columnId "supplier") (B.supplier locale) .supplierName [ Table.minWidth 190 ]
    , Table.money (Table.columnId "amount") (P.amount locale) .amount []
    , Table.badge (Table.columnId "state") (Lists.status locale) (\i -> ( tone (stateOf i), P.itemState locale (stateOf i) )) [ Table.width 150 ]
    , Table.text (Table.columnId "account") (P.toAccount locale) .account [ Table.width 150 ]
    , Table.text (Table.columnId "kid") (B.kid locale) .kid [ Table.width 150 ]
    , Table.text (Table.columnId "ref") (B.supplierRef locale) .supplierRef [ Table.width 130 ]
    ]


tone : String -> Theme.Tone
tone state =
    case state of
        "paid" ->
            Theme.Success

        "waiting" ->
            Theme.Info

        _ ->
            Theme.Neutral


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (P.cancelText locale)
        , ConfirmDialog.confirmLabel (P.cancelRun locale)
        , ConfirmDialog.cancelLabel (P.keepRun locale)
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel Keep
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (P.cancelRun locale ++ "?")
    ]
