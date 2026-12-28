module Page.FeeItems exposing (Model, Msg, init, overlays, update, view)

{-| The price list (S30): every fee in NOK and in EUR. A price changes what the next invoice starts from;
an invoice keeps its own lines.
-}

import Api
import Api.Fees as Data exposing (FeeItem)
import Context exposing (Context)
import Copy.Fees as Words
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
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
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Page.ListKit as ListKit
import Ui exposing (Effect(..))


type alias Fields =
    { name : Form.Field String, amount : Form.Field (Maybe Money), active : Form.Field Bool }


type alias Values =
    { name : String, amount : Money, active : Bool }


type alias Model =
    { items : Remote (List FeeItem)
    , table : Table.State Int
    , modal : Modal.State
    , editing : Maybe FeeItem
    , theirs : Maybe FeeItem
    , form : Form.State ()
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem (List FeeItem))
    | Reload
    | TableMsg Table.Msg
    | Edit FeeItem
    | Close
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply ())
    | LoadAgain
    | Focused


{-| The currency is the item's, so the form is a function of it.
-}
spec : Money.Currency -> Form.Form () Fields Values
spec currency =
    let
        limit =
            Money.fromMinor currency 10000000 |> Maybe.withDefault (Money.zero currency)
    in
    Spec.define "fee" Fields Values
        |> Spec.with (Spec.text "name" |> Spec.label (say "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.money currency "amount" |> Spec.label (say "Pris" "Price") |> Spec.maxMoney limit |> Spec.required |> Spec.serverKey "amountMinor")
        |> Spec.with (Spec.toggle "active" |> Spec.label (say "I bruk" "In use") |> Spec.serverKey "active")
        |> Spec.build


fields : Fields
fields =
    Form.fields (spec Money.nok)


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


currencyOf : Model -> Money.Currency
currencyOf model =
    model.editing |> Maybe.map .currency |> Maybe.withDefault Money.nok


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { items = Remote.Loading
      , table = Table.init "fee-items"
      , modal = Modal.init "fee-dialog"
      , editing = Nothing
      , theirs = Nothing
      , form = Form.init (spec Money.nok)
      , keys = KlarApi.keys nonce
      }
    , load context
    )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/fee-items" Data.feeItemsDecoder Got


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


{-| The form on an item as it is now.
-}
edit : FeeItem -> Model -> Model
edit item model =
    { model
        | editing = Just item
        , theirs = Nothing
        , form =
            Form.init (spec item.currency)
                |> Form.set fields.name item.name
                |> Form.set fields.amount (Just item.amount)
                |> Form.set fields.active item.active
                |> Form.markClean
    }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            Ui.settle model.items result |> (\( items, effect ) -> ( { model | items = items }, Cmd.none, effect ))

        Reload ->
            ( { model | items = Remote.refresh model.items }, load context, NoEffect )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect ))

        Edit item ->
            let
                ( modal, cmd ) =
                    Modal.open ("fee-edit-" ++ String.fromInt item.id) (Modal.setInitialFocus [ Form.domId fields.amount ] model.modal)
            in
            ( edit item { model | modal = modal }, Cmd.map ModalMsg cmd, NoEffect )

        LoadAgain ->
            ( model.theirs |> Maybe.map (\item -> edit item model) |> Maybe.withDefault model
            , Klar.focus (Form.domId fields.amount) Focused
            , NoEffect
            )

        Focused ->
            ( model, Cmd.none, NoEffect )

        Close ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, NoEffect ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, NoEffect ))

        FormMsg inner ->
            Form.update (spec (currencyOf model)) inner model.form |> (\( form, cmd ) -> ( { model | form = form }, Cmd.map FormMsg cmd, NoEffect ))

        Save ->
            case ( saving model, model.editing ) of
                ( False, Just item ) ->
                    let
                        attempt =
                            Form.submit (Settings.locale context.settings) (spec item.currency) model.form

                        ( keys, sending ) =
                            Api.whenValid attempt.request
                                (\r ->
                                    { language = Context.language context.settings
                                    , method = "PUT"
                                    , path = "/api/fee-items/" ++ String.fromInt item.id
                                    , body =
                                        Just
                                            (Encode.object
                                                [ ( "version", Encode.int item.version )
                                                , ( "name", Encode.string r.values.name )
                                                , ( "amountMinor", Money.encodeMinor r.values.amount )
                                                , ( "active", Encode.bool r.values.active )
                                                ]
                                            )
                                    , decoder = Decode.succeed ()
                                    , toMsg = Saved r.ticket
                                    }
                                )
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sending ]
                    , NoEffect
                    )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( form, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) (spec (currencyOf model)) model.form

                settled =
                    { model | form = form, keys = keys }
            in
            case result of
                Ok () ->
                    let
                        ( modal, closing ) =
                            Modal.close model.modal
                    in
                    ( { settled | modal = modal, items = Remote.refresh model.items }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closing, load context ]
                    , Notice (say "Prisen er lagret" "Price saved" (Settings.locale context.settings)) (model.editing |> Maybe.map .name |> Maybe.withDefault "")
                    )

                Err failure ->
                    let
                        late =
                            Remote.kind failure == Remote.conflict
                    in
                    ( { settled
                        | theirs = model.editing |> Maybe.andThen (\item -> Api.current (Data.feeItemNow item) failure)
                        , items =
                            if late then
                                Remote.refresh model.items

                            else
                                model.items
                      }
                    , Cmd.batch
                        [ Cmd.map FormMsg cmd
                        , if late then
                            load context

                          else
                            Cmd.none
                        ]
                    , Ui.ended result
                    )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            say nb en locale
    in
    ListKit.frame
        { title = tx "Prisliste" "Price list"
        , intro = tx "Prisene en ny faktura starter fra. Fakturaer som finnes, endres ikke." "The prices a new invoice starts from. Existing invoices do not change."
        , actions = []
        }
        (Layout.stack [] <|
            RemoteView.view [ RemoteView.settings settings, RemoteView.onRetry Reload ]
                model.items
                (\items ->
                    [ Table.view TableMsg
                        [ Table.ariaLabel (tx "Prisliste" "Price list")
                        , Table.settings settings
                        , Table.rowId Ids.int .id
                        , Table.remote (Remote.Loaded items)
                        , Table.pageSizes [ 25, 50 ]
                        , Table.columns
                            ([ Table.text (Table.columnId "code") (tx "Kode" "Code") .code [ Table.width 100 ]
                             , Table.text (Table.columnId "name") (tx "Navn" "Name") .name [ Table.minWidth 200 ]
                             , Table.text (Table.columnId "kind") (tx "Type" "Kind") (.kind >> Words.feeKind locale) [ Table.width 140 ]
                             , Table.text (Table.columnId "per") (tx "Betales" "Charged") (.per >> Words.per locale) [ Table.width 120 ]
                             , Table.money (Table.columnId "amount") (tx "Pris" "Price") .amount [ Table.width 150 ]
                             , Table.badge (Table.columnId "active")
                                "Status"
                                (\i ->
                                    if i.active then
                                        ( Theme.Success, tx "I bruk" "In use" )

                                    else
                                        ( Theme.Neutral, tx "Ikke i bruk" "Not in use" )
                                )
                                [ Table.width 120 ]
                             ]
                                ++ (if Context.can context "fees.write" then
                                        [ Table.custom (Table.columnId "edit")
                                            (tx "Handlinger" "Actions")
                                            (\i ->
                                                Button.view
                                                    [ Button.small
                                                    , Button.secondary
                                                    , Button.id ("fee-edit-" ++ String.fromInt i.id)
                                                    , Button.title (tx "Endre " "Edit " ++ i.name ++ ", " ++ Money.currencyCode i.currency)
                                                    , Button.onClick (Edit i)
                                                    , Button.settings settings
                                                    ]
                                                    (tx "Endre" "Edit")
                                            )
                                            [ Table.width 110 ]
                                        ]

                                    else
                                        []
                                   )
                            )
                        ]
                        model.table
                    ]
                )
        )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            say nb en locale

        bound =
            Form.bind locale FormMsg (spec (currencyOf model)) model.form
    in
    [ Modal.view ModalMsg
        [ Modal.onRequestClose Close, Modal.busy (saving model), Modal.settings settings ]
        model.modal
        (tx "Endre prisen" "Edit price")
        [ FormLayout.view [ FormLayout.id "fee-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
            [ if model.theirs == Nothing then
                Html.text ""

              else
                Ui.loadAgain settings { name = "fee", onLoad = LoadAgain }
            , Form.summary bound
            , Form.textInput bound fields.name [ TextInput.settings settings ]
            , Form.moneyInput bound fields.amount [ MoneyInput.settings settings ]
            , Form.switch bound fields.active [ Switch.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.onClick Close, Button.id "fee-cancel", Button.settings settings ] (tx "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "fee-save", Button.loading (saving model), Button.settings settings ] (tx "Lagre" "Save")
                ]
            ]
        ]
    ]
