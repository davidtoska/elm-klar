module Page.PayRounds exposing (Fields, Model, Msg, Values, form, init, isDirty, overlays, update, view)

{-| The Rounds tab of Pay (S22): the pay rounds with their status, a dialog that opens a new
one, and the round of the address (`Page.PayRound`), so `Pages` has one entry for both.
-}

import Api
import Api.Round as Round exposing (Rounds)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Leave as L
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.CardList as CardList
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Page.PayRound as PayRound
import Route
import Ui
import Ui.Discard as Discard
import Ui.Pay as Frame
import Ui.Round


type alias Fields =
    { name : Form.Field String, day : Form.Field (Maybe Date), budget : Form.Field (Maybe Float) }


type alias Values =
    { name : String, day : Date, budget : Float }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "round" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (words "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.date "Effective from" |> Spec.label (words "Gjelder fra" "Effective from") |> Spec.required |> Spec.serverKey "effectiveDate")
        |> Spec.with (Spec.number "Budget in percent" |> Spec.label (words "Ramme i prosent" "Budget in percent") |> Spec.range 0 20 |> Spec.required |> Spec.serverKey "budgetPercent")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type Model
    = List ListModel
    | Sheet PayRound.Model


type alias ListModel =
    { rounds : Remote Rounds, modal : Modal.State, discard : Discard.State, form : Form.State (), keys : KlarApi.Keys, newKeys : KlarApi.Keys }


type Msg
    = SheetMsg PayRound.Msg
    | Got (Result Remote.Problem Rounds)
    | Retry
    | Open
    | DiscardMsg Discard.Msg
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Int)


init : Context -> Maybe Int -> String -> ( Model, Cmd Msg )
init ctx id query =
    case id of
        Just round ->
            PayRound.init ctx round query |> Tuple.mapBoth Sheet (Cmd.map SheetMsg)

        Nothing ->
            ( List { rounds = Remote.Loading, modal = Modal.init "new-round-dialog", discard = Discard.init "new-round-discard", form = Form.init form, keys = Context.keys ctx "pay-rounds", newKeys = Context.keys ctx "pay-rounds" }, load ctx )


load : Context -> Cmd Msg
load ctx =
    Api.get (Ui.lang ctx) "/api/pay/rounds" Round.roundsDecoder Got


isDirty : Model -> Bool
isDirty model =
    case model of
        Sheet inner ->
            PayRound.isDirty inner

        List _ ->
            False


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case ( msg, model ) of
        ( SheetMsg inner, Sheet sheet ) ->
            let
                ( next, cmd, outs ) =
                    PayRound.update ctx inner sheet
            in
            ( Sheet next, Cmd.map SheetMsg cmd, outs )

        ( _, List list ) ->
            let
                ( next, cmd, outs ) =
                    updateList ctx msg list
            in
            ( List next, cmd, outs )

        _ ->
            ( model, Cmd.none, [] )


updateList : Context -> Msg -> ListModel -> ( ListModel, Cmd Msg, List Out )
updateList ctx msg model =
    let
        expired result =
            if Ui.expired result then
                [ SessionEnded ]

            else
                []
    in
    case msg of
        Got result ->
            ( { model | rounds = Remote.settle model.rounds result }, Cmd.none, expired result )

        Retry ->
            ( { model | rounds = Remote.Loading }, load ctx, [] )

        Open ->
            let
                ( modal, cmd ) =
                    Modal.open "new-round" model.modal

                -- a round made in a dialog opened again is another one
                ( keys, newKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | modal = modal, keys = keys, newKeys = newKeys, form = Form.init form }, Cmd.map ModalMsg cmd, [] )

        DiscardMsg inner ->
            let
                next =
                    Discard.update { toModal = ModalMsg, toDiscard = DiscardMsg } (Discard.ofForm model.form) inner model.modal model.discard
            in
            ( { model | modal = next.modal, discard = next.discard }, next.cmd, [] )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        Save ->
            let
                attempt =
                    Form.submit (Ui.lang ctx) form model.form
            in
            case ( Submission.status (Form.submission model.form) == FormLayout.Submitting, attempt.request ) of
                ( False, Just request ) ->
                    let
                        payload =
                            E.object
                                [ ( "name", E.string (String.trim request.values.name) )
                                , ( "effectiveDate", E.string (Date.toIso request.values.day) )
                                , ( "budgetPercent", E.float request.values.budget )
                                ]

                        ( newKeys, cmd ) =
                            Api.write (Ui.lang ctx) { method = "POST", url = "/api/pay/rounds", body = Just payload } (D.field "id" D.int) (Saved request.ticket) model.newKeys
                    in
                    ( { model | form = attempt.state, newKeys = newKeys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

                ( False, Nothing ) ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

                _ ->
                    ( model, Cmd.none, [] )

        Saved ticket reply ->
            let
                ( newKeys, result ) =
                    KlarApi.settle reply model.newKeys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> L.savedWord (Ui.lang ctx)) |> Result.mapError KlarApi.submissionError) form model.form
            in
            ( { model | form = state, newKeys = newKeys }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , result |> Result.map (\id -> Nav.pushUrl ctx.key (Route.href (Route.PayRound (Just id)))) |> Result.withDefault Cmd.none
                ]
            , expired result
            )

        SheetMsg _ ->
            ( model, Cmd.none, [] )


view : Context -> Model -> Html Msg
view ctx model =
    case model of
        Sheet inner ->
            Html.map SheetMsg (PayRound.view ctx inner)

        List list ->
            let
                t =
                    Ui.pick ctx
            in
            Frame.frame ctx
                Frame.Rounds
                (if Remote.toMaybe list.rounds |> Maybe.map .canCreate |> Maybe.withDefault False then
                    [ Button.view [ Button.primary, Button.id "new-round", Button.icon Icon.plus, Button.onClick Open, Button.settings ctx.settings ] (t "Nytt lønnsoppgjør" "New pay round") ]

                 else
                    []
                )
                [ CardList.view
                    [ CardList.id "pay-rounds"
                    , CardList.href (\r -> Link.internal (Route.href (Route.PayRound (Just r.id))))
                    , CardList.onRetry Retry
                    , CardList.settings ctx.settings
                    ]
                    { label = t "Lønnsoppgjør" "Pay rounds"
                    , items = Remote.map .items list.rounds
                    , ids = Ids.int
                    , id = .id
                    , title = .name
                    , fields =
                        [ CardList.field (t "Status" "Status") (\r -> Ui.Round.status ctx r.status |> (\( tone, label ) -> Badge.view [ Badge.tone tone, Badge.settings ctx.settings ] label))
                        , CardList.field (t "Gjelder fra" "Effective from") (\r -> Html.text (L.date (Ui.lang ctx) r.effectiveDate))
                        , CardList.field (t "Ramme" "Budget") (\r -> Html.text (Ui.Round.budgetText ctx r.budgetBp))
                        , CardList.field (t "Ny lønn" "New salary") (\r -> Html.text (Format.int (Ui.lang ctx) r.changed ++ t " av " " of " ++ Format.int (Ui.lang ctx) r.people))
                        ]
                    }
                ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model of
        Sheet inner ->
            List.map (Overlay.map SheetMsg) (PayRound.overlays ctx inner)

        List list ->
            [ dialog ctx list, Discard.view ctx DiscardMsg list.discard ]


dialog : Context -> ListModel -> Overlay Msg
dialog ctx model =
    let
        t =
            Ui.pick ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    Modal.view ModalMsg
        [ Modal.small, Modal.busy saving, Modal.onRequestClose (DiscardMsg Discard.request), Modal.settings ctx.settings ]
        model.modal
        (t "Nytt lønnsoppgjør" "New pay round")
        [ FormLayout.view [ FormLayout.id "round", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
            [ Form.summary v
            , Form.textInput v fields.name [ TextInput.settings ctx.settings ]
            , Form.datePicker v fields.day [ DatePicker.settings ctx.settings ]
            , Form.numberInput v fields.budget [ NumberInput.suffixText "%", NumberInput.step 0.5, NumberInput.hint (t "Av summen av lønningene, i hver valuta." "Of the sum of the salaries, in each currency."), NumberInput.settings ctx.settings ]
            , Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.onClick (DiscardMsg Discard.request), Button.settings ctx.settings ] (t "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "round-create", Button.loading saving, Button.settings ctx.settings ] (t "Åpne lønnsoppgjøret" "Open the round")
                ]
            ]
        ]
