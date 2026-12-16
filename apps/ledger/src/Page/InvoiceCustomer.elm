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
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Locale as Locale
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
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.required |> Spec.initial (Just "NOK"))
        |> Spec.with (Spec.number "Payment days" |> Spec.required |> Spec.whole |> Spec.range 0 120 |> Spec.serverKey "paymentDays" |> Spec.initial (Just 30) |> Spec.label W.paymentDays)
        |> Spec.with (Spec.choice Ids.string "Language" |> Spec.required |> Spec.initial (Just "nb") |> Spec.label W.language)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { dialog : Modal.State
    , form : Form.State ()
    , keys : Api.Keys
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
    | Saved Submission.Ticket (Result Api.Failure Api.Customers.Customer)


init : String -> Model
init seed =
    { dialog = Modal.init "new-customer-dialog", form = Form.init form |> Form.markClean, keys = Api.initKeys (seed ++ "-customer") }


{-| Open for a name, returning focus to the element `opener`.
-}
open : String -> String -> Model -> ( Model, Cmd Msg )
open opener name model =
    let
        ( dialog, cmd ) =
            Modal.open opener model.dialog
    in
    ( { model | dialog = dialog, form = Form.init form |> Form.set fields.name name |> Form.markClean }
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

                    ( key, keys ) =
                        Api.takeKey model.keys

                    send r =
                        Api.requestIn locale
                            { method = "POST"
                            , path = "/api/customers"
                            , key = key
                            , body = Just (body r.values)
                            , decoder = Api.Customers.customerDecoder
                            , toMsg = Saved r.ticket
                            }
                in
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , Stay
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> W.save locale) |> Result.mapError Api.submissionError)
                        form
                        model.form

                keys =
                    Api.settleKey result model.keys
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
                    , if failure.status == 401 then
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
            , labels =
                [ ( Form.domId fields.name, W.name locale )
                , ( Form.domId fields.country, W.country locale )
                , ( Form.domId fields.paymentDays, W.paymentDays locale )
                , ( Form.domId fields.language, W.language locale )
                ]
            , body = fieldViews settings
            }
        ]


fieldViews : Settings -> Form.View Msg -> Fields -> List (Html Msg)
fieldViews settings bound f =
    let
        locale =
            Settings.locale settings
    in
    [ Form.textInput bound f.name [ TextInput.label (W.name locale), TextInput.autofocus, TextInput.settings settings ]
    , Form.textInput bound f.country [ TextInput.label (W.country locale), TextInput.hint (W.countryHint locale), TextInput.maxLength 2, TextInput.settings settings ]
    , Form.select bound f.currency (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies)) [ Select.label (Lists.currency locale), Select.settings settings ]
    , Form.numberInput bound f.paymentDays [ NumberInput.label (W.paymentDays locale), NumberInput.decimals 0, NumberInput.min 0, NumberInput.settings settings ]
    , Form.select bound
        f.language
        (Remote.Loaded [ Select.option "nb" (Locale.pick locale { nb = "Norsk", en = "Norwegian" }), Select.option "en" (Locale.pick locale { nb = "Engelsk", en = "English" }) ])
        [ Select.label (W.language locale), Select.settings settings ]
    ]
