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
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Theme as Theme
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
    , kid : Form.Field String
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { supplier : Int
    , supplierRef : String
    , billDate : Date.Date
    , dueDate : Date.Date
    , memo : Maybe String
    , kid : Maybe String
    , lines : List LineValues
    }


lineForm : Form.Form () LineFields LineValues
lineForm =
    Spec.define "line" LineFields LineValues
        |> Spec.with (Spec.text "Description" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ] |> Spec.label B.description)
        |> Spec.with (Spec.choice Ids.int "Account" |> Spec.required |> Spec.serverKey "account" |> Spec.label B.account)
        |> Spec.with (Spec.choice Ids.string "VAT code" |> Spec.serverKey "vatCode" |> Spec.label B.vatCode)
        |> Spec.with (Spec.number "Amount" |> Spec.required |> Spec.range 0.01 100000000 |> Spec.serverKey "net" |> Spec.label B.amount)
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "bill" Fields Values
        |> Spec.with (Spec.choice Ids.int "Supplier" |> Spec.required |> Spec.serverKey "supplierId" |> Spec.label B.supplier)
        |> Spec.with (Spec.text "Supplier invoice number" |> Spec.required |> Spec.serverKey "supplierRef" |> Spec.rules [ Validate.maxLength 40 ] |> Spec.label B.supplierRef)
        |> Spec.with (Spec.date "Bill date" |> Spec.required |> Spec.serverKey "billDate" |> Spec.label B.billDate)
        |> Spec.with (Spec.date "Due date" |> Spec.required |> Spec.serverKey "dueDate" |> Spec.label B.dueDate)
        |> Spec.with (Spec.text "Note" |> Spec.rules [ Validate.maxLength 500 ] |> Spec.label B.memo)
        |> Spec.with (Spec.text "KID" |> Spec.serverKey "kid" |> Spec.rules [ Validate.maxLength 25 ] |> Spec.label B.kid)
        |> Spec.with (Spec.rows { label = "Lines", item = B.line } lineForm |> Spec.atLeast 1 |> Spec.atMost 100 |> Spec.label B.lines)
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
            , kid = Just "12344"
            , lines =
                [ { description = "Copier paper", account = 12, vatCode = Just "1", amount = 1250.5 }
                , { description = "Delivery", account = 13, vatCode = Nothing, amount = 99 }
                ]
            }
        )
        (Date.fromParts 2026 12 5)
        (Date.fromParts 2027 1 4)


fillLine : LineValues -> LineFields -> Form.State () -> Form.State ()
fillLine l row =
    Form.set row.description l.description
        >> Form.set row.account (Just l.account)
        >> Form.set row.vatCode l.vatCode
        >> Form.set row.amount (Just l.amount)


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.supplier (Just v.supplier)
        |> Form.set fields.supplierRef v.supplierRef
        |> Form.set fields.billDate (Just v.billDate)
        |> Form.set fields.dueDate (Just v.dueDate)
        |> Form.set fields.memo (Maybe.withDefault "" v.memo)
        |> Form.set fields.kid (Maybe.withDefault "" v.kid)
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
        , ( "kid", Encode.string (Maybe.withDefault "" v.kid) )
        , ( "version", Encode.int revision )
        , ( "lines", Encode.list line v.lines )
        ]


type alias Option =
    { id : Int, label : String, account : Maybe Int, vat : Maybe String, paymentDays : Int }


type ConflictField
    = CRef
    | CDue
    | CMemo
    | CKid
    | CLines


conflictIds : Ids ConflictField
conflictIds =
    Ids.list
        (\id ->
            case id of
                CRef ->
                    "supplierRef"

                CDue ->
                    "dueDate"

                CMemo ->
                    "memo"

                CKid ->
                    "kid"

                CLines ->
                    "lines"
        )
        [ CRef, CDue, CMemo, CKid, CLines ]


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , bill : Remote Bill
    , form : Form.State ()
    , base : Maybe Bill
    , keys : Api.Keys
    , suppliers : Remote (List Option)
    , meta : Remote Api.Bills.Meta
    , latest : Remote Bill
    , conflict : ConflictResolver.State
    , dueEdited : Bool
    }


type Msg
    = GotBill (Result Api.Failure Bill)
    | GotSuppliers (Result Api.Failure (List Option))
    | GotMeta (Result Api.Failure Api.Bills.Meta)
    | Reload
    | FormMsg Form.Msg
    | GotLatest (Result Api.Failure Bill)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( ConflictField, Maybe String ))
    | ReloadLatest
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
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "bill-conflict"
      , dueEdited = mode == Edit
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
    Decode.map6 (\id number name account vat days -> { id = id, label = number ++ " " ++ name, account = account, vat = vat, paymentDays = days })
        (Decode.field "id" Decode.int)
        (Decode.field "number" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "defaultAccountId" (Decode.nullable Decode.int))
        (Decode.field "defaultVatCode" Decode.string
            |> Decode.map
                (\code ->
                    if String.isEmpty code then
                        Nothing

                    else
                        Just code
                )
        )
        (Decode.field "paymentDays" Decode.int)


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/bills/" ++ String.fromInt id) Api.Bills.billDecoder GotBill


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


chosenSupplier : Model -> Form.State () -> Maybe Option
chosenSupplier model state =
    Form.get fields.supplier state
        |> Maybe.andThen (\id -> Remote.withDefault [] model.suppliers |> List.filter (\o -> o.id == id) |> List.head)


{-| The due date follows the bill date by the supplier's payment days (30 while none is chosen) until
the person has set it, as on an invoice.
-}
followTerms : Model -> Form.State () -> ( Form.State (), Bool )
followTerms model state =
    let
        changed field =
            Form.get field state /= Form.get field model.form

        follows =
            Form.get fields.supplier state /= Form.get fields.supplier model.form || changed fields.billDate

        edited =
            model.dueEdited || (changed fields.dueDate && not follows)

        days =
            chosenSupplier model state |> Maybe.map .paymentDays |> Maybe.withDefault 30
    in
    ( case ( follows && not edited, Form.get fields.billDate state ) of
        ( True, Just billed ) ->
            Form.set fields.dueDate (Just (Date.addDays days billed)) state

        _ ->
            state
    , edited
    )


{-| A new supplier choice fills the empty account and VAT code of each line from the supplier's defaults.
-}
prefill : Model -> Form.State () -> Form.State ()
prefill model state =
    if model.mode /= New || Form.get fields.supplier state == Form.get fields.supplier model.form then
        state

    else
        case chosenSupplier model state of
            Just option ->
                List.foldl
                    (\row ->
                        (if Form.get row.account state == Nothing then
                            Form.set row.account option.account

                         else
                            identity
                        )
                            >> (if Form.get row.vatCode state == Nothing then
                                    Form.set row.vatCode option.vat

                                else
                                    identity
                               )
                    )
                    state
                    (Form.rowFields fields.lines state)

            Nothing ->
                state


valuesOf : Bill -> Maybe Values
valuesOf b =
    Maybe.map2
        (\billed due ->
            { supplier = b.supplierId
            , supplierRef = b.supplierRef
            , billDate = billed
            , dueDate = due
            , memo = filled b.memo
            , kid = filled b.kid
            , lines = List.map lineOf b.lines
            }
        )
        (Date.fromIso b.billDate)
        (Date.fromIso b.dueDate)


filled : String -> Maybe String
filled text =
    if String.isEmpty text then
        Nothing

    else
        Just text


lineOf : Api.Bills.Line -> LineValues
lineOf l =
    { description = l.description
    , account = l.accountId
    , vatCode = filled l.vatCode
    , amount = toFloat (Money.toMinor l.net) / 100
    }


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

                ( filledIn, dueEdited ) =
                    followTerms model (prefill model state)
            in
            ( { model | form = filledIn, dueEdited = dueEdited }, Cmd.map FormMsg cmd, NoEffect )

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
                    if failure.status == 409 then
                        case Api.current Api.Bills.billDecoder failure of
                            Just theirs ->
                                ( { model | form = state, keys = keys, latest = Remote.settle (Remote.refresh model.latest) (Ok theirs) }, Cmd.map FormMsg cmd, NoEffect )

                            Nothing ->
                                ( { model | form = state, keys = keys, latest = Remote.refresh model.latest }
                                , Cmd.batch [ Cmd.map FormMsg cmd, latestCmd model.id ]
                                , NoEffect
                                )

                    else
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, Ui.unauthorized failure )

        GotLatest result ->
            let
                ( latest, effect ) =
                    Ui.settle model.latest result
            in
            ( { model | latest = latest }, Cmd.none, effect )

        ReloadLatest ->
            ( { model | latest = Remote.refresh model.latest }, latestCmd model.id, NoEffect )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, NoEffect )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | form = List.foldl (applyChoice (accountCode model) theirs) model.form choices
                        , base = Just theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                    , Cmd.none
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )


latestCmd : Maybe Int -> Cmd Msg
latestCmd id =
    case id of
        Just billId ->
            Ui.get ("/api/bills/" ++ String.fromInt billId) Api.Bills.billDecoder GotLatest

        Nothing ->
            Cmd.none


{-| The lines are one choice: mine stay as they are typed, theirs replace them all.
-}
applyChoice : (Int -> String) -> Bill -> ( ConflictField, Maybe String ) -> Form.State () -> Form.State ()
applyChoice codeOf theirs ( field, value ) state =
    case field of
        CRef ->
            Form.set fields.supplierRef (Maybe.withDefault "" value) state

        CDue ->
            Form.set fields.dueDate (Maybe.andThen Date.fromIso value) state

        CMemo ->
            Form.set fields.memo (Maybe.withDefault "" value) state

        CKid ->
            Form.set fields.kid (Maybe.withDefault "" value) state

        CLines ->
            if value == Just (linesText codeOf (List.map lineOf theirs.lines)) then
                Form.fillRows fields.lines fillLine (List.map lineOf theirs.lines) state

            else
                state


{-| The lines as the resolver shows and compares them.
-}
linesText : (Int -> String) -> List LineValues -> String
linesText codeOf lines =
    lines
        |> List.map (\l -> l.description ++ " (" ++ codeOf l.account ++ ", " ++ Maybe.withDefault "-" l.vatCode ++ ") " ++ String.fromFloat l.amount)
        |> String.join "; "


accountCode : Model -> Int -> String
accountCode model id =
    Remote.toMaybe model.meta
        |> Maybe.andThen (.accounts >> List.filter (\a -> a.id == id) >> List.head)
        |> Maybe.map .code
        |> Maybe.withDefault (String.fromInt id)


typedLines : Form.State () -> List LineValues
typedLines state =
    Form.rowFields fields.lines state
        |> List.map
            (\r ->
                { description = Form.get r.description state
                , account = Form.get r.account state |> Maybe.withDefault 0
                , vatCode = Form.get r.vatCode state
                , amount = Form.get r.amount state |> Maybe.withDefault 0
                }
            )


conflictFields : Settings -> Model -> Bill -> List (ConflictResolver.Field ConflictField)
conflictFields settings model theirs =
    let
        locale =
            Settings.locale settings

        one id label mine base their =
            ConflictResolver.field id label { base = Maybe.map base model.base, yours = mine, theirs = Just (their theirs) }

        text =
            linesText (accountCode model)
    in
    [ one CRef (B.supplierRef locale) (Just (Form.get fields.supplierRef model.form)) .supplierRef .supplierRef
    , one CDue (B.dueDate locale) (Form.get fields.dueDate model.form |> Maybe.map Date.toIso) .dueDate .dueDate
    , one CMemo (B.memo locale) (Just (Form.get fields.memo model.form)) .memo .memo
    , one CKid (B.kid locale) (Just (Form.get fields.kid model.form)) .kid .kid
    , one CLines (B.lines locale) (Just (text (typedLines model.form))) (.lines >> List.map lineOf >> text) (.lines >> List.map lineOf >> text)
    ]


viewConflict : Settings -> Model -> Html Msg
viewConflict settings model =
    let
        locale =
            Settings.locale settings
    in
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.id "bill-conflict-alert", Alert.title (B.conflict locale), Alert.settings settings ] (Words.conflictText locale)
                , ConflictResolver.view ConflictMsg
                    [ ConflictResolver.onApply Merged, ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = B.conflict locale
                    , ids = conflictIds
                    , fields = Remote.map (conflictFields settings model) model.latest
                    }
                    model.conflict
                ]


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
                , body = sections settings model
                }
            , viewConflict settings model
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
                    [ Form.textInput bound r.description [ TextInput.settings settings ]
                    , Form.select bound r.account (Remote.Loaded accountOptions) [ Select.settings settings ]
                    , Form.select bound r.vatCode (Remote.Loaded vatOptions) [ Select.clearable, Select.settings settings ]
                    , Form.numberInput bound r.amount [ NumberInput.decimals 2, NumberInput.min 0, NumberInput.settings settings ]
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
                [ Select.settings settings ]
            , Form.textInput bound f.supplierRef [ TextInput.settings settings ]
            , Form.datePicker bound f.billDate [ DatePicker.settings settings ]
            , Form.datePicker bound f.dueDate [ DatePicker.settings settings ]
            , Form.textInput bound f.kid [ TextInput.hint (B.kidHint locale), TextInput.settings settings ]
            , Form.textInput bound f.memo [ TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (B.lines locale)
        ""
        (List.indexedMap line (Form.rowFields f.lines model.form)
            ++ [ Form.addRow bound f.lines [ Button.secondary ] (B.addLine locale) ]
        )
    ]
