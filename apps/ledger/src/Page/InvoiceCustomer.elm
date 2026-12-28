module Page.InvoiceCustomer exposing (Model, Msg, Outcome(..), init, open, overlay, update)

{-| The new-customer dialog of the invoice editor: the customer `Select` offers `Create "text"`,
the editor opens this `Modal` with the text as the name, and the customer made is handed back to
the editor, which chooses it. Only the fields a customer cannot be made without.
-}

import Api
import Api.Customers
import Copy.InvoiceCustomer as W
import Copy.Lists as Lists
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Ui


type alias Fields =
    { name : Form.Field String
    , country : Form.Field String
    , currency : Form.Field (Maybe String)
    , paymentDays : Form.Field (Maybe Float)
    , language : Form.Field (Maybe String)
    }


type alias Values =
    { name : String
    , country : String
    , currency : String
    , paymentDays : Float
    , language : String
    }


form : Form.Form () Fields Values
form =
    Spec.define "new-customer" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 100 ] |> Spec.label W.name)
        |> Spec.with (Spec.text "Country" |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 2 ] |> Spec.initial "NO" |> Spec.label W.country)
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.required |> Spec.initial (Just "NOK") |> Spec.label Lists.currency)
        |> Spec.with (Spec.number "Payment days" |> Spec.range 0 120 |> Spec.serverKey "paymentDays" |> Spec.initial (Just 30) |> Spec.label W.paymentDays |> Spec.required |> Ui.wholeNumber)
        |> Spec.with (Spec.choice Ids.string "Language" |> Spec.required |> Spec.initial (Just "nb") |> Spec.label W.language)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { dialog : Modal.State
    , form : Form.State ()
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Outcome
    = Stay
    | Created Api.Customers.Customer
    | SignedOut


type Msg
    = DialogMsg Modal.Msg
    | Close
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Api.Customers.Customer)


init : String -> Model
init seed =
    { dialog = Modal.init "new-customer-dialog"
    , form = Form.init form |> Form.markClean
    , keys = KlarApi.keys (seed ++ "-customer")
    , openings = KlarApi.keys (seed ++ "-customer")
    }


{-| Open for a name with the company's payment terms, returning focus to the element `opener`.
-}
open : String -> String -> Int -> Model -> ( Model, Cmd Msg )
open opener name terms model =
    let
        ( openings, keys ) =
            KlarApi.newKeys model.openings

        ( dialog, cmd ) =
            Modal.open opener model.dialog
    in
    ( { model | dialog = dialog, keys = keys, openings = openings, form = Form.init form |> Form.set fields.name name |> Form.set fields.paymentDays (Just (toFloat terms)) |> Form.markClean }
    , Cmd.map DialogMsg cmd
    )


{-| The customer made, when this step made one.
-}
update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Outcome )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay )

        Close ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Stay )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, Stay )

            else
                let
                    attempt =
                        Form.submit locale form model.form

                    send r =
                        Ui.write locale
                            { method = "POST", url = "/api/customers", body = Just (body r.values) }
                            Api.Customers.customerDecoder
                            (Saved r.ticket)
                            model.keys

                    ( keys, sent ) =
                        Maybe.map send attempt.request |> Maybe.withDefault ( model.keys, Cmd.none )
                in
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sent ]
                , Stay
                )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> W.save locale) |> Result.mapError KlarApi.submissionError)
                        form
                        model.form
            in
            case result of
                Ok customer ->
                    let
                        ( dialog, closeCmd ) =
                            Modal.close model.dialog
                    in
                    ( { model | dialog = dialog, form = Form.markClean state, keys = keys }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg closeCmd ]
                    , Created customer
                    )

                Err failure ->
                    ( { model | form = state, keys = keys }
                    , Cmd.map FormMsg cmd
                    , if KlarApi.sessionEnded failure then
                        SignedOut

                      else
                        Stay
                    )


body : Values -> Encode.Value
body v =
    Encode.object
        [ ( "name", Encode.string v.name )
        , ( "email", Encode.string "" )
        , ( "country", Encode.string (String.toUpper v.country) )
        , ( "currency", Encode.string v.currency )
        , ( "paymentDays", Encode.int (round v.paymentDays) )
        , ( "active", Encode.bool True )
        , ( "language", Encode.string v.language )
        , ( "creditLimit", Encode.int 0 )
        ]


overlay : Settings -> Model -> Overlay Msg
overlay settings model =
    let
        locale =
            Settings.locale settings
    in
    Modal.view DialogMsg
        [ Modal.medium, Modal.onRequestClose Close, Modal.settings settings ]
        model.dialog
        (W.title locale)
        [ Ui.formFrame settings
            { id = "new-customer-form"
            , form = form
            , state = model.form
            , toMsg = FormMsg
            , onSave = Save
            , saveLabel = W.save locale
            , cancel = Nothing
            , body = fieldViews settings
            }
        ]


fieldViews : Settings -> Form.View Msg -> Fields -> List (Html Msg)
fieldViews settings bound f =
    let
        locale =
            Settings.locale settings
    in
    [ Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
    , Form.textInput bound f.country [ TextInput.hint (W.countryHint locale), TextInput.maxLength 2, TextInput.settings settings ]
    , Form.select bound f.currency (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies)) [ Select.settings settings ]
    , Form.numberInput bound f.paymentDays [ NumberInput.min 0, NumberInput.settings settings ]
    , Form.select bound
        f.language
        (Remote.Loaded [ Select.option "nb" (W.norwegian locale), Select.option "en" (W.english locale) ])
        [ Select.settings settings ]
    ]
