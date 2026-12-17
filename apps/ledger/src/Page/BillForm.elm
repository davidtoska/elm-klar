module Page.BillForm exposing
    ( Mode(..)
    , Model
    , Msg
    , Values
    , body
    , fill
    , form
    , init
    , isDirty
    , sample
    , update
    , view
    )

{-| The bill form (screen 35, new and edit): the supplier, the supplier's own invoice number,
dates, and one or more lines (expense account, input VAT code, amount excluding VAT). A duplicate
supplier invoice number lands on its field (422 from the server). Saving makes a draft; Submit is
on the bill's page.
-}

import Api
import Api.Bills exposing (Bill)
import Copy
import Copy.Bills as B
import Copy.Customers as Words
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type Mode
    = New
    | Edit


type alias LineFields =
    { description : Form.Field String
    , account : Form.Field (Maybe Int)
    , vatCode : Form.Field (Maybe String)
    , amount : Form.Field (Maybe Float)
    }


type alias LineValues =
    { description : String
    , account : Int
    , vatCode : Maybe String
    , amount : Float
    }


type alias Fields =
    { supplier : Form.Field (Maybe Int)
    , supplierRef : Form.Field String
    , billDate : Form.Field (Maybe Date.Date)
    , dueDate : Form.Field (Maybe Date.Date)
    , memo : Form.Field String
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { supplier : Int
    , supplierRef : String
    , billDate : Date.Date
    , dueDate : Date.Date
    , memo : Maybe String
    , lines : List LineValues
    }


lineForm : Form.Form () LineFields LineValues
lineForm =
    Spec.define "line" LineFields LineValues
        |> Spec.with (Spec.text "Description" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.with (Spec.choice Ids.int "Account" |> Spec.required |> Spec.serverKey "account")
        |> Spec.with (Spec.choice Ids.string "VAT code" |> Spec.serverKey "vatCode")
        |> Spec.with (Spec.number "Amount" |> Spec.required |> Spec.range 0.01 100000000 |> Spec.serverKey "net")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "bill" Fields Values
        |> Spec.with (Spec.choice Ids.int "Supplier" |> Spec.required |> Spec.serverKey "supplierId")
        |> Spec.with (Spec.text "Supplier invoice number" |> Spec.required |> Spec.serverKey "supplierRef" |> Spec.rules [ Validate.maxLength 40 ])
        |> Spec.with (Spec.date "Bill date" |> Spec.required |> Spec.serverKey "billDate")
        |> Spec.with (Spec.date "Due date" |> Spec.required |> Spec.serverKey "dueDate")
        |> Spec.with (Spec.text "Note" |> Spec.rules [ Validate.maxLength 500 ])
        |> Spec.with (Spec.rows { label = "Lines", item = "Line" } lineForm |> Spec.atLeast 1 |> Spec.atMost 50)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| A record that loads into the form and reads back unchanged, for the round-trip test.
-}
sample : Maybe Values
sample =
    Maybe.map2
        (\billed due ->
            { supplier = 4
            , supplierRef = "F-77"
            , billDate = billed
            , dueDate = due
            , memo = Just "Paper"
            , lines =
                [ { description = "Copier paper", account = 12, vatCode = Just "1", amount = 1250.5 }
                , { description = "Delivery", account = 13, vatCode = Nothing, amount = 99 }
                ]
            }
        )
        (Date.fromParts 2026 12 5)
        (Date.fromParts 2027 1 4)


fill : Values -> Form.State () -> Form.State ()
fill v state =
    let
        fillLine l row =
            Form.set row.description l.description
                >> Form.set row.account (Just l.account)
                >> Form.set row.vatCode l.vatCode
                >> Form.set row.amount (Just l.amount)
    in
    state
        |> Form.set fields.supplier (Just v.supplier)
        |> Form.set fields.supplierRef v.supplierRef
        |> Form.set fields.billDate (Just v.billDate)
        |> Form.set fields.dueDate (Just v.dueDate)
        |> Form.set fields.memo (Maybe.withDefault "" v.memo)
        |> Form.fillRows fields.lines fillLine v.lines


body : Int -> Values -> Encode.Value
body revision v =
    let
        line l =
            Encode.object
                [ ( "description", Encode.string l.description )
                , ( "accountId", Encode.int l.account )
                , ( "vatCode", Encode.string (Maybe.withDefault "" l.vatCode) )
                , ( "net", Encode.int (round (l.amount * 100)) )
                ]
    in
    Encode.object
        [ ( "supplierId", Encode.int v.supplier )
        , ( "supplierRef", Encode.string v.supplierRef )
        , ( "billDate", Encode.string (Date.toIso v.billDate) )
        , ( "dueDate", Encode.string (Date.toIso v.dueDate) )
        , ( "memo", Encode.string (Maybe.withDefault "" v.memo) )
        , ( "version", Encode.int revision )
        , ( "lines", Encode.list line v.lines )
        ]


type alias Option =
    { id : Int, label : String }


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , bill : Remote Bill
    , form : Form.State ()
    , base : Maybe Bill
    , keys : Api.Keys
    , suppliers : Remote (List Option)
    , meta : Remote Api.Bills.Meta
    }


type Msg
    = GotBill (Result Api.Failure Bill)
    | GotSuppliers (Result Api.Failure (List Option))
    | GotMeta (Result Api.Failure Api.Bills.Meta)
    | Reload
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Bill)


init : String -> Settings -> Mode -> Maybe Int -> ( Model, Cmd Msg )
init seed settings mode id =
    let
        start =
            case Settings.today settings of
                Just d ->
                    Form.init form
                        |> Form.set fields.billDate (Just d)
                        |> Form.set fields.dueDate (Just (Date.addDays 30 d))
                        |> Form.markClean

                Nothing ->
                    Form.init form
    in
    ( { mode = mode
      , id = id
      , bill = Remote.NotAsked |> Remote.refresh
      , form = start
      , base = Nothing
      , keys = Api.initKeys (seed ++ "-billform")
      , suppliers = Remote.NotAsked |> Remote.refresh
      , meta = Remote.NotAsked |> Remote.refresh
      }
    , Cmd.batch
        [ case id of
            Just billId ->
                load billId

            Nothing ->
                Cmd.none
        , Ui.get "/api/suppliers?pageSize=200&active=true&sort=name" (Decode.field "items" (Decode.list optionDecoder)) GotSuppliers
        , Ui.get "/api/meta" Api.Bills.metaDecoder GotMeta
        ]
    )


optionDecoder : Decode.Decoder Option
optionDecoder =
    Decode.map3 (\id number name -> { id = id, label = number ++ " " ++ name })
        (Decode.field "id" Decode.int)
        (Decode.field "number" Decode.string)
        (Decode.field "name" Decode.string)


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/bills/" ++ String.fromInt id) Api.Bills.billDecoder GotBill


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


valuesOf : Bill -> Maybe Values
valuesOf b =
    Maybe.map2
        (\billed due ->
            { supplier = b.supplierId
            , supplierRef = b.supplierRef
            , billDate = billed
            , dueDate = due
            , memo =
                if String.isEmpty b.memo then
                    Nothing

                else
                    Just b.memo
            , lines =
                List.map
                    (\l ->
                        { description = l.description
                        , account = l.accountId
                        , vatCode =
                            if String.isEmpty l.vatCode then
                                Nothing

                            else
                                Just l.vatCode
                        , amount = toFloat (Money.toMinor l.net) / 100
                        }
                    )
                    b.lines
            }
        )
        (Date.fromIso b.billDate)
        (Date.fromIso b.dueDate)


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotBill result ->
            let
                ( bill, effect ) =
                    Ui.settle model.bill result
            in
            case result of
                Ok loaded ->
                    ( { model
                        | bill = bill
                        , base = Just loaded
                        , form =
                            case valuesOf loaded of
                                Just v ->
                                    Form.markClean (fill v (Form.init form))

                                Nothing ->
                                    model.form
                      }
                    , Cmd.none
                    , effect
                    )

                Err _ ->
                    ( { model | bill = bill }, Cmd.none, effect )

        GotSuppliers result ->
            let
                ( suppliers, effect ) =
                    Ui.settle model.suppliers result
            in
            ( { model | suppliers = suppliers }, Cmd.none, effect )

        GotMeta result ->
            let
                ( meta, effect ) =
                    Ui.settle model.meta result
            in
            ( { model | meta = meta }, Cmd.none, effect )

        Reload ->
            case model.id of
                Just id ->
                    ( { model | bill = Remote.refresh model.bill }, load id, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, NoEffect )

            else
                let
                    attempt =
                        Form.submit (Settings.locale settings) form model.form

                    ( key, keys ) =
                        Api.takeKey model.keys

                    send r =
                        Api.requestIn (Settings.locale settings)
                            { method =
                                if model.mode == New then
                                    "POST"

                                else
                                    "PUT"
                            , path =
                                case model.id of
                                    Just id ->
                                        "/api/bills/" ++ String.fromInt id

                                    Nothing ->
                                        "/api/bills"
                            , key = key
                            , body = Just (body (model.base |> Maybe.map .revision |> Maybe.withDefault 0) r.values)
                            , decoder = Api.Bills.billDecoder
                            , toMsg = Saved r.ticket
                            }
                in
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Words.saved (Settings.locale settings)) |> Result.mapError Api.submissionError)
                        form
                        model.form

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok saved ->
                    ( { model | form = Form.markClean state, keys = keys, base = Just saved }
                    , Cmd.map FormMsg cmd
                    , GoTo (Route.href (Route.BillDetail saved.id))
                    )

                Err failure ->
                    ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, Ui.unauthorized failure )


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        title =
            if model.mode == New then
                B.newBill locale

            else
                B.editBill locale

        cancel =
            case model.id of
                Just id ->
                    Route.href (Route.BillDetail id)

                Nothing ->
                    Route.href Route.Bills

        frame _ =
            [ Ui.formFrame settings
                { id = "bill-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Save
                , saveLabel = B.saveDraft locale
                , cancel = Just cancel
                , labels =
                    [ ( Form.domId fields.supplier, B.supplier locale )
                    , ( Form.domId fields.supplierRef, B.supplierRef locale )
                    , ( Form.domId fields.billDate, B.billDate locale )
                    , ( Form.domId fields.dueDate, B.dueDate locale )
                    , ( Form.domId fields.memo, B.memo locale )
                    ]
                , body = sections settings model
                }
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = title, subtitle = "", back = Just ( cancel, B.bills locale ), actions = [], badges = [] }
        , Card.view [ Card.title title, Card.headingLevel 2, Card.id "bill-body" ]
            (if model.mode == New then
                frame ()

             else
                RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                    model.bill
                    frame
            )
        ]


sections : Settings -> Model -> Form.View Msg -> Fields -> List (Html Msg)
sections settings model bound f =
    let
        locale =
            Settings.locale settings

        meta =
            Remote.toMaybe model.meta

        accountOptions =
            meta
                |> Maybe.map (\m -> List.map (\a -> Select.option a.id (a.code ++ " " ++ Locale.pick locale { nb = a.nameNb, en = a.name })) m.accounts)
                |> Maybe.withDefault []

        vatOptions =
            meta
                |> Maybe.map (\m -> List.map (\v -> Select.option v.code (v.code ++ " " ++ Locale.pick locale { nb = v.nameNb, en = v.name })) m.vatCodes)
                |> Maybe.withDefault []

        line index r =
            Layout.stack [ Layout.gap 2 ]
                [ FormLayout.grid 4
                    [ Form.textInput bound r.description [ TextInput.label (B.description locale), TextInput.settings settings ]
                    , Form.select bound r.account (Remote.Loaded accountOptions) [ Select.label (B.account locale), Select.settings settings ]
                    , Form.select bound r.vatCode (Remote.Loaded vatOptions) [ Select.label (B.vatCode locale), Select.clearable, Select.settings settings ]
                    , Form.numberInput bound r.amount [ NumberInput.label (B.amount locale), NumberInput.decimals 2, NumberInput.min 0, NumberInput.settings settings ]
                    ]
                , Form.removeRow bound f.lines index []
                ]
    in
    [ FormLayout.section (B.bill locale)
        ""
        [ FormLayout.grid 2
            [ Form.select bound
                f.supplier
                (Remote.map (List.map (\o -> Select.option o.id o.label)) model.suppliers)
                [ Select.label (B.supplier locale), Select.settings settings ]
            , Form.textInput bound f.supplierRef [ TextInput.label (B.supplierRef locale), TextInput.settings settings ]
            , Form.datePicker bound f.billDate [ DatePicker.label (B.billDate locale), DatePicker.settings settings ]
            , Form.datePicker bound f.dueDate [ DatePicker.label (B.dueDate locale), DatePicker.settings settings ]
            , Form.textInput bound f.memo [ TextInput.label (B.memo locale), TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (B.lines locale)
        ""
        (List.indexedMap line (Form.rowFields f.lines model.form)
            ++ [ Form.addRow bound f.lines [ Button.secondary ] (B.addLine locale) ]
        )
    ]
