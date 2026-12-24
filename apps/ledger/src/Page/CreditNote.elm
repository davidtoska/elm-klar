module Page.CreditNote exposing (Fields, Model, Msg, Step(..), Values, body, fields, form, init, isDirty, loadLines, update, view)

{-| A new credit note (S30) in three steps: how many units of each line to take back (all that
remains to begin with), the reason and the date, and a review with the invoice before and after.
-}

import Api
import Api.Invoices exposing (Invoice, InvoiceLine)
import Copy.Credits as C
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Compare as Compare
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type Step
    = Lines
    | Reason
    | Review


{-| `line` and `left` are never drawn: they say which invoice line a row is and what remains of it.
-}
type alias RowFields =
    { line : Form.Field (Maybe Float)
    , left : Form.Field (Maybe Float)
    , quantity : Form.Field (Maybe Float)
    }


type alias RowValues =
    { line : Float
    , left : Float
    , quantity : Float
    }


type alias Fields =
    { lines : Form.Field (Form.Rows RowFields)
    , reason : Form.Field String
    , date : Form.Field (Maybe Date)
    }


type alias Values =
    { lines : List RowValues
    , reason : String
    , date : Date
    }


rowForm : Form.Form () RowFields RowValues
rowForm =
    Spec.define "line" RowFields RowValues
        |> Spec.with (Spec.number "Line id" |> Spec.required)
        |> Spec.with (Spec.number "Remaining" |> Spec.required)
        |> Spec.with (Spec.number "Quantity" |> Spec.whole |> Spec.required |> Spec.label C.quantity)
        |> Spec.checkFields
            (\locale f state ->
                case ( Form.get f.quantity state, Form.get f.left state ) of
                    ( Just quantity, Just left ) ->
                        if quantity < 0 then
                            [ Form.problem f.quantity (C.notNegative locale) ]

                        else if quantity > left then
                            [ Form.problem f.quantity (C.atMost locale (round left)) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


{-| The declaration in a language.

-- KLAR GAP: `Spec.step` and the `item` of `Spec.rows` take a plain String, not a `Locale -> String`,
so the declaration cannot be the constant it is elsewhere.

-}
form : Locale -> Form.Form Step Fields Values
form locale =
    Spec.define "credit" Fields Values
        |> Spec.step Lines (C.stepLines locale)
        |> Spec.with (Spec.rows { label = "Lines", item = C.line locale } rowForm |> Spec.label C.lines)
        |> Spec.step Reason (C.stepReason locale)
        |> Spec.with (Spec.text "Reason" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ] |> Spec.label C.reason)
        |> Spec.with (Spec.date "Date" |> Spec.required |> Spec.label C.date)
        |> Spec.step Review (C.stepReview locale)
        |> Spec.build


fields : Fields
fields =
    Form.fields (form Locale.en)


type alias Model =
    { id : Int
    , invoice : Remote Invoice
    , form : Form.State Step
    , none : Bool
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure Invoice)
    | Reload
    | FormMsg Form.Msg
    | Back
    | Next
    | Created Submission.Ticket (Result Api.Failure Invoice)


init : String -> Settings -> Int -> ( Model, Cmd Msg )
init seed settings id =
    ( { id = id
      , invoice = Remote.NotAsked |> Remote.refresh
      , form = Form.init (form (Settings.locale settings)) |> Form.set fields.date (Settings.today settings) |> Form.markClean
      , none = False
      , keys = Api.initKeys (seed ++ "-credit")
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/invoices/" ++ String.fromInt id) Api.Invoices.invoiceDecoder Got


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


remaining : InvoiceLine -> Int
remaining l =
    l.quantity - l.creditedQuantity


openLines : Invoice -> List InvoiceLine
openLines invoice =
    List.filter (\l -> remaining l > 0) invoice.lines


{-| Every line that has something left, with all of it in the quantity.
-}
loadLines : Invoice -> Form.State Step -> Form.State Step
loadLines invoice state =
    Form.fillRows fields.lines
        (\l row ->
            Form.set row.line (Just (toFloat l.id))
                >> Form.set row.left (Just (toFloat (remaining l)))
                >> Form.set row.quantity (Just (toFloat (remaining l)))
        )
        (openLines invoice)
        state
        |> Form.markClean


body : Values -> Encode.Value
body v =
    Encode.object
        [ ( "date", Encode.string (Date.toIso v.date) )
        , ( "reason", Encode.string v.reason )
        , ( "lines", Encode.list (\r -> Encode.object [ ( "lineId", Encode.int (round r.line) ), ( "quantity", Encode.int (round r.quantity) ) ]) v.lines )
        ]


picked : Form.State Step -> List Int
picked state =
    Form.rowFields fields.lines state
        |> List.map (\row -> Form.get row.quantity state |> Maybe.withDefault 0 |> round)


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        Got result ->
            let
                ( invoice, effect ) =
                    Ui.settle model.invoice result
            in
            ( { model
                | invoice = invoice
                , form =
                    case ( isDirty model, result ) of
                        ( False, Ok i ) ->
                            loadLines i model.form

                        _ ->
                            model.form
              }
            , Cmd.none
            , effect
            )

        Reload ->
            ( { model | invoice = Remote.refresh model.invoice }, load model.id, NoEffect )

        FormMsg inner ->
            Form.update (form locale) inner model.form
                |> (\( state, cmd ) -> ( { model | form = state, none = False }, Cmd.map FormMsg cmd, NoEffect ))

        Back ->
            Form.back (form locale) model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect ))

        Next ->
            case Form.currentStep (form locale) model.form of
                Just Review ->
                    submit locale model

                current ->
                    if current == Just Lines && List.all (\n -> n == 0) (picked model.form) then
                        ( { model | none = True }, Cmd.none, NoEffect )

                    else
                        let
                            next =
                                Form.advance (form locale) model.form
                        in
                        ( { model | form = next.state, none = False }, Cmd.map FormMsg next.cmd, NoEffect )

        Created ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> C.created locale) |> Result.mapError Api.submissionError) (form locale) model.form

                settled =
                    { model | form = state, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok note ->
                    ( { settled | form = Form.markClean state }, Cmd.map FormMsg cmd, GoTo (Route.href (Route.InvoiceDetail note.row.id)) )

                Err failure ->
                    ( settled, Cmd.map FormMsg cmd, Ui.unauthorized failure )


submit : Locale -> Model -> ( Model, Cmd Msg, Effect )
submit locale model =
    let
        attempt =
            Form.submit locale (form locale) model.form
    in
    case attempt.request of
        Just r ->
            let
                ( key, keys ) =
                    Api.takeKey model.keys
            in
            ( { model | form = attempt.state, keys = keys }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Api.requestIn locale
                    { method = "POST"
                    , path = "/api/invoices/" ++ String.fromInt model.id ++ "/credit-note"
                    , key = key
                    , body = Just (body r.values)
                    , decoder = Api.Invoices.invoiceDecoder
                    , toMsg = Created r.ticket
                    }
                ]
            , NoEffect
            )

        Nothing ->
            ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, NoEffect )



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        invoice =
            Remote.toMaybe model.invoice

        back =
            Route.href (Route.InvoiceDetail model.id)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = C.title locale
            , subtitle = invoice |> Maybe.map (\i -> i.row.number ++ " - " ++ i.row.customerName) |> Maybe.withDefault ""
            , back = Just ( back, invoice |> Maybe.map (.row >> .number) |> Maybe.withDefault (C.toInvoice locale) )
            , actions = []
            , badges = []
            }
        , Card.view [ Card.id "credit-note" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.settings settings ]
                model.invoice
                (\i ->
                    if i.row.kind /= "invoice" || List.member i.row.status [ "draft", "written_off" ] || List.isEmpty (openLines i) then
                        [ Layout.stack [ Layout.gap 3 ]
                            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (C.nothingLeft locale)
                            , Link.view [ Link.settings settings ] (Link.internal back) (C.toInvoice locale)
                            ]
                        ]

                    else
                        [ viewForm settings i model ]
                )
            )
        ]


viewForm : Settings -> Invoice -> Model -> Html Msg
viewForm settings invoice model =
    let
        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg (form locale) model.form

        current =
            Form.currentStep (form locale) model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    Layout.stack [ Layout.gap 4 ]
        [ Form.stepper bound [ Stepper.ariaLabel (C.title locale), Stepper.settings settings ]
        , FormLayout.view
            [ FormLayout.id "credit-form"
            , FormLayout.onSubmit Next
            , FormLayout.saving saving
            , FormLayout.ariaLabel (C.title locale)
            , FormLayout.settings settings
            ]
            [ Form.summary bound
            , Form.stepBody bound
                [ case current of
                    Just Lines ->
                        viewLines settings bound invoice model

                    Just Reason ->
                        Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                            [ Form.textInput bound fields.reason [ TextInput.hint (C.reasonHint locale), TextInput.settings settings ]
                            , Form.datePicker bound fields.date [ DatePicker.settings settings ]
                            ]

                    _ ->
                        viewReview settings invoice model
                ]
            , Submission.view [ FormLayout.onRetry Next, FormLayout.settings settings ] (Form.submission model.form)
            , FormLayout.actions
                [ Layout.spacer
                , if current == Just Lines then
                    Html.text ""

                  else
                    Button.view [ Button.id "credit-back", Button.secondary, Button.onClick Back, Button.settings settings ] (C.back locale)
                , Button.view
                    [ Button.id "credit-next", Button.primary, Button.submit, Button.loading saving, Button.settings settings ]
                    (if current == Just Review then
                        C.create locale

                     else
                        C.next locale
                    )
                ]
            ]
        ]


viewLines : Settings -> Form.View Msg -> Invoice -> Model -> Html Msg
viewLines settings bound invoice model =
    let
        locale =
            Settings.locale settings

        line l row =
            Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                [ Layout.stack [ Layout.gap 1 ]
                    [ Text.strong l.description
                    , Text.muted (C.remaining locale (remaining l) l.quantity ++ " - " ++ Ui.money settings l.unitPrice)
                    ]
                , Form.numberInput bound row.quantity [ NumberInput.min 0, NumberInput.settings settings ]
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        (Text.paragraph (C.linesIntro locale)
            :: (if model.none then
                    Alert.view [ Alert.id "credit-none", Alert.tone Theme.Danger, Alert.settings settings ] (C.chooseOne locale)

                else
                    Html.text ""
               )
            :: List.map2 line (openLines invoice) (Form.rowFields fields.lines model.form)
        )


{-| The part of an amount a credit note of some units takes: the last units take the exact rest, as the
server does it.
-}
part : InvoiceLine -> Int -> (InvoiceLine -> Money) -> (InvoiceLine -> Money) -> Int
part l units amount credited =
    if units == remaining l then
        Money.toMinor (amount l) - Money.toMinor (credited l)

    else
        round (toFloat (Money.toMinor (amount l) * units) / toFloat l.quantity)


type alias Side =
    { id : Int, name : String, gross : Money, credited : Money, fees : Money, paid : Money, outstanding : Money }


viewReview : Settings -> Invoice -> Model -> Html Msg
viewReview settings invoice model =
    let
        locale =
            Settings.locale settings

        chosen =
            List.map2 Tuple.pair (openLines invoice) (picked model.form)

        sum amount credited =
            chosen |> List.map (\( l, n ) -> part l n amount credited) |> List.sum

        net =
            sum .net .creditedNet

        vat =
            sum .vat .creditedVat

        row =
            invoice.row

        plus amount minor =
            Money.fromMinor (Money.currencyOf amount) (Money.toMinor amount + minor) |> Maybe.withDefault amount

        money label get =
            Compare.text label (get >> Ui.money settings)

        before =
            { id = 0, name = C.before locale, gross = row.gross, credited = row.credited, fees = row.fees, paid = row.paid, outstanding = row.outstanding }

        after =
            { before | id = 1, name = C.after locale, credited = plus row.credited (net + vat), outstanding = plus row.outstanding -(net + vat) }

        zero =
            Money.zero (Money.currencyOf row.gross)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 4, Layout.wrap ]
            [ Text.paragraph (C.creditNet locale ++ ": " ++ Ui.money settings (plus zero net))
            , Text.paragraph (C.creditVat locale ++ ": " ++ Ui.money settings (plus zero vat))
            , Text.paragraph (C.outstandingAfter locale ++ ": " ++ Ui.money settings after.outstanding)
            ]
        , Compare.view [ Compare.id "credit-compare", Compare.settings settings ]
            { ariaLabel = C.compare locale
            , ids = Ids.int
            , id = .id
            , header = \side -> Html.text side.name
            , fields =
                [ money (C.gross locale) .gross
                , money (C.credited locale) .credited
                , money (C.fees locale) .fees
                , money (C.paid locale) .paid
                , money (C.outstanding locale) .outstanding
                ]
            }
            [ before, after ]
        , if Money.toMinor after.outstanding < 0 then
            Alert.view [ Alert.id "credit-owed", Alert.tone Theme.Warning, Alert.settings settings ]
                (C.owedAfter locale (Ui.money settings (plus zero -(Money.toMinor after.outstanding))))

          else
            Html.text ""
        ]
