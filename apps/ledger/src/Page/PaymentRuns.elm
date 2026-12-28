module Page.PaymentRuns exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| Pay bills (`/bills/pay`, S36): the approved bills that are in no run, ticked by whoever may
register payments and put in a run with a day and an account; and the runs made before. The dialog
says when the account does not cover the run together with the earlier ones.
-}

import Api.PaymentRuns exposing (Payable, PayableBill, Payer, Run)
import Context exposing (Context)
import Copy.Bills as B
import Copy.Lists as Lists
import Copy.PaymentRuns as P
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Money as Money exposing (Money)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.StatementKit as Kit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { payable : Remote Payable
    , runs : Remote (List Run)
    , bills : Table.State Int
    , runTable : Table.State Int
    , dialog : Modal.State
    , form : Form.State ()
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = GotPayable (Result Remote.Problem Payable)
    | GotRuns (Result Remote.Problem (List Run))
    | Reload
    | BillsMsg Table.Msg
    | RunsMsg Table.Msg
    | Ask
    | Close
    | DialogMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Run)


type alias Fields =
    { date : Form.Field (Maybe Date.Date)
    , account : Form.Field (Maybe String)
    }


type alias Values =
    { date : Date.Date
    , account : String
    }


runForm : Form.Form () Fields Values
runForm =
    Spec.define "payment-run" Fields Values
        |> Spec.with (Spec.date "Payment date" |> Spec.required |> Spec.serverKey "payDate" |> Spec.label P.payDate)
        |> Spec.with (Spec.choice Ids.string "Pay from" |> Spec.required |> Spec.serverKey "bankAccountId" |> Spec.label P.payFrom)
        |> Spec.build


fields : Fields
fields =
    Form.fields runForm


init : String -> ( Model, Cmd Msg )
init seed =
    ( { payable = Remote.Loading
      , runs = Remote.Loading
      , bills = Table.init "payable-bills"
      , runTable = Table.init "payment-runs"
      , dialog = Modal.init "payment-run-dialog"
      , form = Form.init runForm
      , keys = KlarApi.keys (seed ++ "-payrun")
      , openings = KlarApi.keys (seed ++ "-payrun")
      }
    , load
    )


{-| The page is opened, or its address changed: the search of the bills is in it.
-}
enter : String -> Model -> Model
enter query model =
    { model | bills = ListKit.searchFrom query model.bills }


load : Cmd Msg
load =
    Cmd.batch
        [ Ui.get "/api/payment-runs/payable" Api.PaymentRuns.payableDecoder GotPayable
        , Ui.get "/api/payment-runs" Api.PaymentRuns.runsDecoder GotRuns
        ]


isDirty : Model -> Bool
isDirty model =
    Modal.isOpen model.dialog && Form.isDirty model.form


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotPayable result ->
            Ui.settle model.payable result |> (\( payable, effect ) -> ( { model | payable = payable }, Cmd.none, effect ))

        GotRuns result ->
            Ui.settle model.runs result |> (\( runs, effect ) -> ( { model | runs = runs }, Cmd.none, effect ))

        Reload ->
            ( { model | payable = Remote.refresh model.payable, runs = Remote.refresh model.runs }, load, NoEffect )

        BillsMsg inner ->
            Table.update inner model.bills
                |> (\( table, cmd ) ->
                        ( { model | bills = table }
                        , Cmd.map BillsMsg cmd
                        , ListKit.searchTo (\search -> Route.href Route.PaymentRuns ++ Kit.query [ ( "search", search ) ]) model.bills table
                        )
                   )

        RunsMsg inner ->
            Table.update inner model.runTable |> (\( table, cmd ) -> ( { model | runTable = table }, Cmd.map RunsMsg cmd, NoEffect ))

        Ask ->
            let
                ( openings, keys ) =
                    KlarApi.newKeys model.openings

                ( dialog, cmd ) =
                    Modal.open "payment-run-ask" model.dialog
            in
            ( { model | dialog = dialog, form = startForm model, keys = keys, openings = openings }, Cmd.map DialogMsg cmd, NoEffect )

        Close ->
            Modal.close model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect ))

        DialogMsg inner ->
            Modal.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect ))

        FormMsg inner ->
            Form.update runForm inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect ))

        Save ->
            save settings model

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> P.created (Settings.locale settings)) |> Result.mapError KlarApi.submissionError)
                        runForm
                        model.form

                settled =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok run ->
                    ( { settled | form = Form.markClean state }, Cmd.map FormMsg cmd, GoTo (Route.href (Route.PaymentRun run.id)) )

                Err failure ->
                    ( settled, Cmd.map FormMsg cmd, Ui.unauthorized failure )


{-| The day is the server's today, and the account the first one.
-}
startForm : Model -> Form.State ()
startForm model =
    case Remote.toMaybe model.payable of
        Just payable ->
            Form.init runForm
                |> Form.set fields.date (Date.fromIso payable.today)
                |> Form.set fields.account (payable.accounts |> List.head |> Maybe.map (.id >> String.fromInt))
                |> Form.markClean

        Nothing ->
            Form.init runForm


save : Settings -> Model -> ( Model, Cmd Msg, Effect )
save settings model =
    let
        locale =
            Settings.locale settings

        attempt =
            Form.submit locale runForm model.form

        send r =
            Ui.write locale
                { method = "POST"
                , url = "/api/payment-runs"
                , body =
                    Just
                        (Encode.object
                            [ ( "payDate", Encode.string (Date.toIso r.values.date) )
                            , ( "bankAccountId", Encode.int (String.toInt r.values.account |> Maybe.withDefault 0) )
                            , ( "billIds", Encode.list (.id >> Encode.int) (chosen model) )
                            ]
                        )
                }
                Api.PaymentRuns.runDecoder
                (Saved r.ticket)
                model.keys

        ( keys, sent ) =
            Maybe.map send attempt.request |> Maybe.withDefault ( model.keys, Cmd.none )
    in
    ( { model | form = attempt.state, keys = keys }
    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sent ]
    , NoEffect
    )


{-| The ticked bills that can still be paid.
-}
chosen : Model -> List PayableBill
chosen model =
    let
        ticked =
            Table.selectedIds Ids.int model.bills
    in
    Remote.toMaybe model.payable
        |> Maybe.map (.bills >> List.filter (\b -> b.problem == "" && List.member b.id ticked))
        |> Maybe.withDefault []


total : List PayableBill -> Money
total bills =
    bills |> List.map (.outstanding >> Money.toMinor) |> List.sum |> Money.fromMinor Money.nok |> Maybe.withDefault (Money.zero Money.nok)



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = P.title locale
            , subtitle = P.intro locale
            , back = Just ( Route.href Route.Bills, B.bills locale )
            , actions = []
            , badges = []
            }
        , Card.view [ Card.title (P.waitingBills locale), Card.headingLevel 2, Card.id "payable-card" ]
            [ billsTable context model ]
        , Card.view [ Card.title (P.runs locale), Card.headingLevel 2, Card.id "payment-runs-card" ]
            [ runsTable settings model ]
        ]


billsTable : Context -> Model -> Html Msg
billsTable context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Table.view BillsMsg
        ([ Table.ariaLabel (P.waitingBills locale)
         , Table.settings settings
         , Table.columns
            [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 130, Table.cell (\b -> ListKit.link settings (Route.BillDetail b.id) b.number) ]
            , Table.text (Table.columnId "supplier") (B.supplier locale) .supplierName [ Table.minWidth 220 ]
            , Table.text (Table.columnId "account")
                (P.toAccount locale)
                (\b ->
                    if b.problem == "noAccount" then
                        P.noAccount locale

                    else
                        b.account
                )
                [ Table.minWidth 190 ]
            , Table.maybeDate (Table.columnId "dueDate") (B.dueDate locale) (.dueDate >> Date.fromIso) [ Table.width 140 ]
            , Table.money (Table.columnId "outstanding") (B.outstanding locale) .outstanding []
            ]
         , Table.rowId Ids.int .id
         , Table.rowLabel .number
         , Table.remote (Remote.map .bills model.payable)
         , Table.onRetry Reload
         , Table.searchable
         , Table.searchPlaceholder (Lists.search locale)
         , Table.rowTone
            (\b ->
                if b.overdue then
                    Just Theme.Warning

                else
                    Nothing
            )
         , Table.emptyState [ EmptyState.title (P.nothing locale), EmptyState.description (P.nothingText locale) ]
         ]
            ++ (if Context.can context "payment.register" then
                    [ Table.selectable
                    , Table.maxSelection 200
                    , Table.rowDisabled (\b -> b.problem /= "")
                    , Table.bulkActions
                        [ Button.view [ Button.small, Button.icon Icon.creditCard, Button.id "payment-run-ask", Button.onClick Ask, Button.settings settings ] (P.create locale) ]
                    ]

                else
                    []
               )
        )
        model.bills


runsTable : Settings -> Model -> Html Msg
runsTable settings model =
    let
        locale =
            Settings.locale settings
    in
    Table.view RunsMsg
        [ Table.ariaLabel (P.runs locale)
        , Table.settings settings
        , Table.columns
            [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 130, Table.cell (\r -> ListKit.link settings (Route.PaymentRun r.id) r.number) ]
            , Table.maybeDate (Table.columnId "payDate") (P.payDate locale) (.payDate >> Date.fromIso) [ Table.width 150 ]
            , Table.text (Table.columnId "bank") (P.payFrom locale) (P.bankName locale) [ Table.minWidth 180 ]
            , Table.int (Table.columnId "bills") (P.bills locale) (.items >> List.length) []
            , Table.money (Table.columnId "total") (P.total locale) .total []
            , Table.badge (Table.columnId "state") (Lists.status locale) (\r -> ( tone r.state, P.state locale r.state r.paidCount (List.length r.items) )) [ Table.minWidth 190 ]
            ]
        , Table.rowId Ids.int .id
        , Table.remote model.runs
        , Table.onRetry Reload
        , Table.emptyState [ EmptyState.title (P.noRuns locale) ]
        ]
        model.runTable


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
    [ Modal.view DialogMsg
        [ Modal.medium, Modal.onRequestClose Close, Modal.settings settings ]
        model.dialog
        (P.create (Settings.locale settings))
        (case Remote.toMaybe model.payable of
            Just payable ->
                [ viewForm settings payable.accounts model ]

            Nothing ->
                []
        )
    ]


viewForm : Settings -> List Payer -> Model -> Html Msg
viewForm settings accounts model =
    let
        locale =
            Settings.locale settings

        bills =
            chosen model

        sum =
            total bills

        payer =
            accounts |> List.filter (\a -> Form.get fields.account model.form == Just (String.fromInt a.id)) |> List.head

        short a =
            Money.toMinor a.balance - Money.toMinor a.scheduled < Money.toMinor sum

        name a =
            P.bankName locale { bankName = a.name, bankNameNb = a.nameNb }
    in
    Layout.stack [ Layout.gap 4 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (P.bills locale) (P.billCount locale (List.length bills))
            , DescriptionList.text (P.total locale) (Ui.money settings sum)
            ]
        , case payer of
            Just a ->
                Alert.view
                    [ Alert.id "payment-run-cover"
                    , Alert.tone
                        (if short a then
                            Theme.Warning

                         else
                            Theme.Info
                        )
                    , Alert.title
                        (if short a then
                            P.tooMuch locale

                         else
                            name a
                        )
                    , Alert.settings settings
                    ]
                    (P.left locale (Ui.money settings a.balance) (Ui.money settings a.scheduled))

            Nothing ->
                Html.text ""
        , Ui.formFrame settings
            { id = "payment-run-form"
            , form = runForm
            , state = model.form
            , toMsg = FormMsg
            , onSave = Save
            , saveLabel = P.create locale
            , cancel = Nothing
            , body =
                \bound f ->
                    [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                        [ Form.datePicker bound f.date [ DatePicker.settings settings ]
                        , Form.select bound
                            f.account
                            (Remote.Loaded (List.map (\a -> Select.option (String.fromInt a.id) (name a)) accounts))
                            [ Select.settings settings ]
                        ]
                    ]
            }
        ]
