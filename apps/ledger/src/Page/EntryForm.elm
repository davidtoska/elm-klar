module Page.EntryForm exposing (Model, Msg, init, update, view)

{-| A new journal entry: header, a repeating group of lines, a balance indicator, a currency
and a rate. The server's 422 answers name `lines.2.debit`; they are put on the row they name.
-}

import Api
import Api.Accounts
import Api.Journal
import Api.Json
import Copy.Legacy exposing (Key(..), t)
import Dict
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type alias LineFields =
    { account : Form.Field (Maybe Int)
    , debit : Form.Field (Maybe Float)
    , credit : Form.Field (Maybe Float)
    , memo : Form.Field String
    }


type alias LineValues =
    { account : Int
    , debit : Maybe Float
    , credit : Maybe Float
    , memo : Maybe String
    }


line : Form.Form () LineFields LineValues
line =
    Spec.define "line" LineFields LineValues
        |> Spec.with (Spec.choice Ids.int "Account" |> Spec.required)
        |> Spec.with (Spec.number "Debit" |> Spec.range 0 100000000)
        |> Spec.with (Spec.number "Credit" |> Spec.range 0 100000000)
        |> Spec.with (Spec.text "Line memo" |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.build


type alias Fields =
    { date : Form.Field (Maybe Date.Date)
    , memo : Form.Field String
    , currency : Form.Field (Maybe String)
    , rate : Form.Field (Maybe Float)
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { date : Date.Date
    , memo : String
    , currency : String
    , rate : Maybe Float
    , lines : List LineValues
    }


form : Form.Form () Fields Values
form =
    Spec.define "entry" Fields Values
        |> Spec.with (Spec.date "Date" |> Spec.required)
        |> Spec.with (Spec.text "Memo" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.required)
        |> Spec.with (Spec.number "Rate" |> Spec.serverKey "ratePpm")
        |> Spec.with (Spec.rows { label = "Lines", item = "Line" } line |> Spec.atLeast 2)
        |> Spec.shownWhen (\f state -> Form.get f.currency state /= Just "NOK") .rate
        |> Spec.requiredWhen (\f state -> Form.get f.currency state /= Just "NOK") .rate
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { accounts : Remote (List (Select.Option Int))
    , form : Form.State ()
    , keys : Api.Keys
    }


type Msg
    = GotAccounts (Result Api.Failure (List Api.Accounts.Account))
    | ReloadAccounts
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Journal.Entry)


init : String -> Settings -> ( Model, Cmd Msg )
init seed settings =
    ( { accounts = Remote.NotAsked |> Remote.refresh
      , form =
            Form.init form
                |> Form.set fields.currency (Just "NOK")
                |> (case Settings.today settings of
                        Just today ->
                            Form.set fields.date (Just today)

                        Nothing ->
                            identity
                   )
                |> Form.markClean
      , keys = Api.initKeys seed
      }
    , loadAccounts
    )


loadAccounts : Cmd Msg
loadAccounts =
    Ui.get "/api/accounts?postable=true&active=true&pageSize=200&sort=code" (Api.Json.listDecoder Api.Accounts.accountDecoder) GotAccounts


minor : Maybe Float -> Int
minor amount =
    amount |> Maybe.map (\x -> round (x * 100)) |> Maybe.withDefault 0


encode : Values -> Encode.Value
encode values =
    Encode.object
        [ ( "date", Encode.string (Date.toIso values.date) )
        , ( "memo", Encode.string values.memo )
        , ( "currency", Encode.string values.currency )
        , ( "ratePpm"
          , Encode.int
                (if values.currency == "NOK" then
                    1000000

                 else
                    values.rate |> Maybe.map (\r -> round (r * 1000000)) |> Maybe.withDefault 0
                )
          )
        , ( "lines"
          , Encode.list
                (\l ->
                    Encode.object
                        [ ( "accountId", Encode.int l.account )
                        , ( "debit", Encode.int (minor l.debit) )
                        , ( "credit", Encode.int (minor l.credit) )
                        , ( "memo", Encode.string (Maybe.withDefault "" l.memo) )
                        ]
                )
                values.lines
          )
        ]


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotAccounts result ->
            let
                ( accounts, effect ) =
                    Ui.settle model.accounts (Result.map (List.map (\a -> Select.option a.id (a.code ++ " " ++ a.name) |> Select.withKeywords [ a.code, a.name ])) result)
            in
            ( { model | accounts = accounts }, Cmd.none, effect )

        ReloadAccounts ->
            ( { model | accounts = Remote.refresh model.accounts }, loadAccounts, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale settings) form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.requestIn (Settings.locale settings)
                        { method = "POST"
                        , path = "/api/journal"
                        , key = key
                        , body = Just (encode r.values)
                        , decoder = Api.Journal.entryDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            ( { model | form = attempt.state, keys = keys }
            , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
            , NoEffect
            )

        Saved ticket result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok entry ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Ok (t settings TextSaved)) form model.form
                    in
                    ( { model | form = Form.markClean state, keys = keys }
                    , Cmd.map FormMsg cmd
                    , GoTo (Route.href (Route.JournalDetail entry.id))
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, Unauthorized )

                    else if failure.status == 422 then
                        let
                            ( lineKeys, others ) =
                                failure.fields |> Dict.toList |> List.partition (\( k, _ ) -> String.startsWith "lines." k)

                            ( state, cmd ) =
                                Form.finish ticket
                                    (Err (Submission.Rejected (List.map (\( k, m ) -> { field = k, message = m }) others)))
                                    form
                                    model.form

                            ( rejected, rejectedCmd ) =
                                Form.rejected (List.filterMap (lineProblem state) lineKeys) form state
                        in
                        ( { model | form = rejected, keys = keys }
                        , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map FormMsg rejectedCmd ]
                        , NoEffect
                        )

                    else
                        let
                            ( state, cmd ) =
                                Form.finish ticket (Err (Api.submissionError failure)) form model.form
                        in
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, NoEffect )


{-| `lines.2.debit` is the debit of the third row.
-}
lineProblem : Form.State () -> ( String, String ) -> Maybe (Form.Problem ())
lineProblem state ( key, message ) =
    case String.split "." key of
        [ _, index, name ] ->
            String.toInt index
                |> Maybe.andThen
                    (\i ->
                        let
                            problem pick =
                                Form.problemInRow fields.lines i pick message state
                        in
                        case name of
                            "accountId" ->
                                problem .account

                            "credit" ->
                                problem .credit

                            "memo" ->
                                problem .memo

                            _ ->
                                problem .debit
                    )

        _ ->
            Nothing



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = t settings NewEntry
            , subtitle = t settings NewEntryIntro
            , back = Just ( Route.href Route.Journal, t settings PageJournal )
            , actions = []
            , badges = []
            }
        , Card.view [ Card.title (t settings NewEntry), Card.headingLevel 2 ]
            [ Ui.formFrame settings
                { id = "entry-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Save
                , saveLabel = t settings PostEntry
                , cancel = Just (Route.href Route.Journal)
                , labels =
                    [ ( Form.domId fields.date, t settings ColDate )
                    , ( Form.domId fields.memo, t settings ColMemo )
                    , ( Form.domId fields.currency, t settings ColCurrency )
                    , ( Form.domId fields.rate, t settings ColRate )
                    , ( Form.domId fields.lines, t settings ColLines )
                    ]
                , body = \bound f -> body settings model bound f
                }
            ]
        ]


body : Settings -> Model -> Form.View Msg -> Fields -> List (Html Msg)
body settings model bound f =
    let
        rows =
            Form.rowFields f.lines model.form
    in
    [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
        [ Form.datePicker bound f.date [ DatePicker.label (t settings ColDate), DatePicker.settings settings ]
        , Form.textInput bound f.memo [ TextInput.label (t settings ColMemo), TextInput.autofocus, TextInput.settings settings ]
        , Form.select bound
            f.currency
            (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies))
            [ Select.label (t settings ColCurrency), Select.settings settings ]
        , Form.numberInput bound
            f.rate
            [ NumberInput.label (t settings ColRate)
            , NumberInput.hint (t settings RateHint)
            , NumberInput.decimals 6
            , NumberInput.min 0
            , NumberInput.settings settings
            ]
        ]
    , Text.heading (t settings ColLines)
    , Layout.stack [ Layout.gap 3 ]
        (List.indexedMap (viewLine settings model bound f) rows)
    , Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
        [ Form.addRow bound f.lines [ Button.secondary, Button.icon Icon.plus, Button.settings settings ] (t settings AddLine)
        , Layout.spacer
        , balance settings model rows
        ]
    ]


viewLine : Settings -> Model -> Form.View Msg -> Fields -> Int -> LineFields -> Html Msg
viewLine settings model bound f index row =
    Layout.row [ Layout.gap 3, Layout.alignStart, Layout.wrap ]
        [ Layout.stack [ Layout.width 280, Layout.grow ]
            [ Form.select bound
                row.account
                model.accounts
                [ Select.label (t settings ColAccount)
                , Select.onRetry ReloadAccounts
                , Select.searchPlaceholder (t settings SearchPlaceholder)
                , Select.settings settings
                ]
            ]
        , Layout.stack [ Layout.width 150 ]
            [ Form.numberInput bound row.debit [ NumberInput.label (t settings ColDebit), NumberInput.decimals 2, NumberInput.alignRight, NumberInput.min 0, NumberInput.settings settings ] ]
        , Layout.stack [ Layout.width 150 ]
            [ Form.numberInput bound row.credit [ NumberInput.label (t settings ColCredit), NumberInput.decimals 2, NumberInput.alignRight, NumberInput.min 0, NumberInput.settings settings ] ]
        , Layout.stack [ Layout.width 220, Layout.grow ]
            [ Form.textInput bound row.memo [ TextInput.label (t settings ColMemo), TextInput.settings settings ] ]
        , Layout.stack [ Layout.alignEnd ]
            [ Text.caption " "
            , Form.removeRow bound f.lines index [ Button.settings settings ]
            ]
        ]


{-| The sums of the lines as they are typed; the server checks again.
-}
balance : Settings -> Model -> List LineFields -> Html Msg
balance settings model rows =
    let
        currencyCode =
            Form.get fields.currency model.form |> Maybe.withDefault "NOK"

        currency =
            Money.currency currencyCode |> Maybe.withDefault Money.nok

        total pick =
            rows |> List.map (\row -> minor (Form.get (pick row) model.form)) |> List.sum

        debit =
            total .debit

        credit =
            total .credit

        show amount =
            Money.fromMinor currency amount |> Maybe.map (Ui.money settings) |> Maybe.withDefault (String.fromInt amount)

        balanced =
            debit == credit && debit > 0
    in
    Alert.view
        [ Alert.tone
            (if balanced then
                Theme.Success

             else
                Theme.Warning
            )
        , Alert.polite
        , Alert.id "entry-balance"
        , Alert.settings settings
        ]
        (t settings BalanceDebit
            ++ " "
            ++ show debit
            ++ " - "
            ++ t settings BalanceCredit
            ++ " "
            ++ show credit
            ++ " - "
            ++ (if balanced then
                    t settings BalanceOk

                else
                    t settings BalanceDifference ++ " " ++ show (abs (debit - credit))
               )
        )
