module Page.ReconcileDialog exposing (Mode(..), Model, Msg, Outcome(..), init, open, overlay, update)

{-| The three dialogs of the workbench that take work beyond accepting a suggestion: `c` creates an
entry for the line (account, VAT code, memo), `s` splits it over several accounts and invoices
(rows that have to add up to the line, the difference shown), `f` finds an invoice by a search
that starts with the line's amount. Each one ends in one `match` request with its parts.
-}

import Api
import Api.Invoices as Invoices
import Api.Json
import Api.Reconcile as R exposing (Line, Part(..))
import Copy
import Copy.ReconcileParts as T
import Dict
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ledger.SplitParts as Split
import Page.JournalLines as Lines
import Ui
import Url


type Mode
    = Creating
    | Splitting
    | Finding


type alias Model =
    { modal : Modal.State
    , mode : Mode
    , line : Maybe Line
    , meta : Remote Lines.Meta
    , account : Select.State String
    , vat : Select.State String
    , memo : String
    , rows : List Split.Row
    , query : String
    , results : Remote (List Invoices.InvoiceRow)
    , failure : Maybe Api.Failure
    , busy : Bool
    , keys : Api.Keys
    }


type Outcome
    = Stay
    | Matched Int R.Detail
    | SignedOut


type Msg
    = NoOp
    | ModalMsg Modal.Msg
    | Close
    | GotMeta (Result Api.Failure Lines.Meta)
    | AccountMsg (Select.Msg String)
    | VatMsg (Select.Msg String)
    | MemoInput String
    | RowAmount Int String
    | RowTarget Int String
    | RowVat Int String
    | AddRow
    | RemoveRow Int
    | Query String
    | Searched String (Result Api.Failure ( List Invoices.InvoiceRow, Int ))
    | Pick Invoices.InvoiceRow
    | Submit
    | Done Int (Result Api.Failure R.Detail)


init : String -> Model
init seed =
    { modal = Modal.init "reconcile-dialog"
    , mode = Creating
    , line = Nothing
    , meta = Remote.NotAsked
    , account = Select.init "reconcile-account"
    , vat = Select.init "reconcile-vat"
    , memo = ""
    , rows = []
    , query = ""
    , results = Remote.NotAsked
    , failure = Nothing
    , busy = False
    , keys = Api.initKeys (seed ++ "-parts")
    }


emptyRow : Split.Row
emptyRow =
    { amount = "", target = "", vat = "" }


{-| Open a dialog for a line, returning focus to the element `opener`.
-}
open : Locale -> String -> Mode -> Line -> Model -> ( Model, Cmd Msg )
open locale opener mode line model =
    let
        amount =
            Split.amountText locale (Money.toMinor line.amount)

        ( modal, cmd ) =
            Modal.open opener model.modal

        fresh =
            { model
                | modal = modal
                , mode = mode
                , line = Just line
                , account = Select.init "reconcile-account"
                , vat = Select.init "reconcile-vat"
                , memo = line.description
                , rows = [ emptyRow, emptyRow ]
                , query = amount
                , results = Remote.NotAsked
                , failure = Nothing
                , busy = False
            }

        loadMeta =
            case model.meta of
                Remote.Loaded _ ->
                    Cmd.none

                _ ->
                    Ui.get "/api/meta" Lines.metaDecoder GotMeta
    in
    ( fresh
    , Cmd.batch
        [ Cmd.map ModalMsg cmd
        , loadMeta
        , if mode == Finding then
            search amount

          else
            Cmd.none
        ]
    )


{-| What is left of a split, as money for a person; nothing when the rows add up.
-}
leftText : Locale -> Int -> Maybe String
leftText locale minor =
    if minor == 0 then
        Nothing

    else
        Money.fromMinor Money.nok minor |> Maybe.map (Money.toString locale)


search : String -> Cmd Msg
search query =
    Ui.get
        ("/api/invoices?status=issued&kind=invoice&pageSize=8&sort=dueDate&dir=asc&q=" ++ Url.percentEncode query)
        (Api.Json.itemsDecoder Invoices.invoiceRowDecoder)
        (Searched query)


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Outcome )
update settings msg model =
    let
        locale =
            Settings.locale settings

        same m =
            ( m, Cmd.none, Stay )
    in
    case msg of
        NoOp ->
            same model

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay )

        Close ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal
            in
            ( { model | modal = modal, line = Nothing }, Cmd.map ModalMsg cmd, Stay )

        GotMeta (Ok meta) ->
            same { model | meta = Remote.Loaded meta }

        GotMeta (Err failure) ->
            ( { model | meta = Remote.Failed (Api.toProblem failure) }, Cmd.none, unauthorized failure )

        AccountMsg inner ->
            let
                ( account, cmd ) =
                    Select.update inner model.account
            in
            ( { model | account = account }, Cmd.map AccountMsg cmd, Stay )

        VatMsg inner ->
            let
                ( vat, cmd ) =
                    Select.update inner model.vat
            in
            ( { model | vat = vat }, Cmd.map VatMsg cmd, Stay )

        MemoInput text ->
            same { model | memo = text }

        RowAmount i text ->
            same { model | rows = editRow i (\r -> { r | amount = text }) model.rows }

        RowTarget i text ->
            same { model | rows = editRow i (\r -> { r | target = text }) model.rows }

        RowVat i text ->
            same { model | rows = editRow i (\r -> { r | vat = text }) model.rows }

        AddRow ->
            ( { model | rows = model.rows ++ [ emptyRow ] }, focusRow (List.length model.rows), Stay )

        RemoveRow i ->
            -- the button that was pressed may be gone: the row that took its place, else the last one
            ( { model | rows = List.take i model.rows ++ List.drop (i + 1) model.rows }, focusRow (min i (List.length model.rows - 2)), Stay )

        Query text ->
            ( { model | query = text, results = Remote.refresh model.results }, search text, Stay )

        Searched text result ->
            if text /= model.query && not (String.isEmpty model.query && String.isEmpty text) then
                same model

            else
                case result of
                    Ok ( items, _ ) ->
                        same { model | results = Remote.Loaded items }

                    Err failure ->
                        ( { model | results = Remote.Failed (Api.toProblem failure) }, Cmd.none, unauthorized failure )

        Pick invoice ->
            case model.line of
                Just line ->
                    send locale (pickParts line invoice) model

                Nothing ->
                    same model

        Submit ->
            case model.line of
                Nothing ->
                    same model

                Just line ->
                    let
                        minor =
                            Money.toMinor line.amount

                        sign =
                            if minor < 0 then
                                -1

                            else
                                1
                    in
                    case model.mode of
                        Creating ->
                            case Select.value model.account of
                                Just code ->
                                    send locale
                                        [ ToAccount { code = code, vat = Select.value model.vat |> Maybe.withDefault "", memo = model.memo, rule = 0 } (sign * abs minor) ]
                                        model

                                Nothing ->
                                    same { model | failure = Just (local (T.chooseAccount locale)) }

                        Splitting ->
                            if Split.difference minor model.rows /= 0 then
                                same { model | failure = Just (local (T.differenceText locale (leftText locale (Split.difference minor model.rows)))) }

                            else
                                case Split.toParts minor model.rows of
                                    Ok parts ->
                                        send locale parts model

                                    Err _ ->
                                        same { model | failure = Just (local (T.noRows locale)) }

                        Finding ->
                            same model

        Done id result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok detail ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.modal
                    in
                    ( { model | modal = modal, keys = keys, busy = False, failure = Nothing, line = Nothing }
                    , Cmd.map ModalMsg cmd
                    , Matched id detail
                    )

                Err failure ->
                    ( { model | keys = keys, busy = False, failure = Just (partMessage failure) }, Cmd.none, unauthorized failure )


unauthorized : Api.Failure -> Outcome
unauthorized failure =
    if failure.status == 401 then
        SignedOut

    else
        Stay


local : String -> Api.Failure
local message =
    { status = 0, code = "local", message = message, fields = Dict.empty, body = Encode.null }


{-| The first message of a refused part, else the message of the answer.
-}
partMessage : Api.Failure -> Api.Failure
partMessage failure =
    case Dict.toList failure.fields |> List.filter (\( k, _ ) -> String.startsWith "parts" k) |> List.head of
        Just ( _, message ) ->
            { failure | message = message }

        Nothing ->
            failure


amountId : Int -> String
amountId index =
    "reconcile-row-amount-" ++ String.fromInt index


focusRow : Int -> Cmd Msg
focusRow index =
    Klar.focus (amountId index) NoOp


editRow : Int -> (Split.Row -> Split.Row) -> List Split.Row -> List Split.Row
editRow index change rows =
    List.indexedMap
        (\i r ->
            if i == index then
                change r

            else
                r
        )
        rows


send : Locale.Locale -> List Part -> Model -> ( Model, Cmd Msg, Outcome )
send locale parts model =
    case ( model.line, model.busy ) of
        ( Just line, False ) ->
            let
                ( key, keys ) =
                    Api.takeKey model.keys
            in
            ( { model | busy = True, keys = keys, failure = Nothing }
            , Api.requestIn locale
                { method = "POST"
                , path = "/api/bank/transactions/" ++ String.fromInt line.id ++ "/match"
                , key = key
                , body = Just (R.encodeMatch line.version parts)
                , decoder = R.detailDecoder
                , toMsg = Done line.id
                }
            , Stay
            )

        _ ->
            ( model, Cmd.none, Stay )


{-| Settling an invoice from a line: the whole outstanding amount when the line has it, the line
when it is less, and the rest of a larger line as a customer advance. A foreign-currency invoice
takes the line as it is (the server settles it at the implied rate).
-}
pickParts : Line -> Invoices.InvoiceRow -> List Part
pickParts line invoice =
    let
        minor =
            Money.toMinor line.amount

        outstanding =
            Money.toMinor invoice.outstanding
    in
    if invoice.currency /= line.currency || minor <= outstanding then
        [ Pay invoice.id minor ]

    else
        [ Pay invoice.id outstanding, Advance invoice.customerId (minor - outstanding) ]



-- VIEW


overlay : Settings -> Model -> Overlay Msg
overlay settings model =
    let
        locale =
            Settings.locale settings

        title =
            case model.mode of
                Creating ->
                    T.createTitle locale

                Splitting ->
                    T.splitTitle locale

                Finding ->
                    T.findTitle locale

        submit =
            if model.mode == Finding then
                []

            else
                [ Button.view [ Button.primary, Button.id "reconcile-dialog-submit", Button.loading model.busy, Button.onClick Submit, Button.settings settings ]
                    (if model.mode == Creating then
                        T.create locale

                     else
                        T.split locale
                    )
                ]
    in
    Modal.view ModalMsg
        [ Modal.large
        , Modal.onRequestClose Close
        , Modal.footer
            (Button.view [ Button.secondary, Button.id "reconcile-dialog-cancel", Button.onClick Close, Button.settings settings ] (T.cancel locale)
                :: submit
            )
        , Modal.settings settings
        ]
        model.modal
        title
        [ body settings model ]


body : Settings -> Model -> Html Msg
body settings model =
    let
        failure =
            case model.failure of
                Just f ->
                    [ Alert.view [ Alert.tone Theme.Danger, Alert.id "reconcile-dialog-failure", Alert.settings settings ] f.message ]

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 3 ]
        (failure
            ++ (case model.mode of
                    Creating ->
                        createBody settings model

                    Splitting ->
                        splitBody settings model

                    Finding ->
                        findBody settings model
               )
        )


accountOptions : Settings -> Model -> List (Select.Option String)
accountOptions settings model =
    let
        locale =
            Settings.locale settings
    in
    Remote.toMaybe model.meta
        |> Maybe.map
            (\meta ->
                Dict.values meta.byCode
                    |> List.filter (\a -> a.postable && a.active)
                    |> List.sortBy .code
                    |> List.map (\a -> Select.option a.code (a.code ++ " " ++ Lines.accountLabel locale a))
            )
        |> Maybe.withDefault []


createBody : Settings -> Model -> List (Html Msg)
createBody settings model =
    let
        locale =
            Settings.locale settings

        vatOptions =
            Remote.toMaybe model.meta
                |> Maybe.map (\meta -> meta.vatCodes |> List.filter .active |> List.map (\v -> Select.option v.code v.code))
                |> Maybe.withDefault []
    in
    [ Select.view AccountMsg
        [ Select.label (T.account locale)
        , Select.options (accountOptions settings model)
        , Select.required
        , Select.searchPlaceholder (T.chooseAccount locale)
        , Select.settings settings
        ]
        model.account
    , Select.view VatMsg
        [ Select.label (T.vat locale)
        , Select.options vatOptions
        , Select.clearable
        , Select.settings settings
        ]
        model.vat
    , TextInput.view
        [ TextInput.label (T.memo locale)
        , TextInput.value model.memo
        , TextInput.onInput MemoInput
        , TextInput.maxLength 200
        , TextInput.settings settings
        ]
    ]


splitBody : Settings -> Model -> List (Html Msg)
splitBody settings model =
    let
        locale =
            Settings.locale settings

        minor =
            model.line |> Maybe.map (.amount >> Money.toMinor) |> Maybe.withDefault 0

        left =
            Split.difference minor model.rows

        rowView i r =
            Layout.row [ Layout.gap 2, Layout.alignEnd ]
                [ TextInput.view
                    [ TextInput.label (T.amount locale ++ " " ++ String.fromInt (i + 1))
                    , TextInput.id (amountId i)
                    , TextInput.value r.amount
                    , TextInput.onInput (RowAmount i)
                    , TextInput.inputMode "decimal"
                    , TextInput.settings settings
                    ]
                , TextInput.view
                    [ TextInput.label (T.target locale ++ " " ++ String.fromInt (i + 1))
                    , TextInput.id ("reconcile-row-target-" ++ String.fromInt i)
                    , TextInput.value r.target
                    , TextInput.onInput (RowTarget i)
                    , TextInput.settings settings
                    ]
                , TextInput.view
                    [ TextInput.label (T.vat locale ++ " " ++ String.fromInt (i + 1))
                    , TextInput.id ("reconcile-row-vat-" ++ String.fromInt i)
                    , TextInput.value r.vat
                    , TextInput.onInput (RowVat i)
                    , TextInput.settings settings
                    ]
                , Button.view
                    [ Button.ghost, Button.id ("reconcile-row-remove-" ++ String.fromInt i), Button.ariaDisabled (List.length model.rows < 2), Button.onClick (RemoveRow i), Button.settings settings ]
                    (T.removeRow locale)
                ]
    in
    [ Text.paragraph (T.splitHelp locale) ]
        ++ List.indexedMap rowView model.rows
        ++ [ Layout.row [ Layout.gap 3 ]
                [ Button.view [ Button.secondary, Button.id "reconcile-add-row", Button.onClick AddRow, Button.settings settings ] (T.addRow locale) ]
           , Alert.view
                [ Alert.tone
                    (if left == 0 then
                        Theme.Success

                     else
                        Theme.Warning
                    )
                , Alert.id "reconcile-split-difference"
                , Alert.settings settings
                ]
                (T.differenceText locale (leftText locale left))
           ]


findBody : Settings -> Model -> List (Html Msg)
findBody settings model =
    let
        locale =
            Settings.locale settings
    in
    [ TextInput.view
        [ TextInput.label (T.find locale)
        , TextInput.id "reconcile-find-query"
        , TextInput.value model.query
        , TextInput.onInput Query
        , TextInput.hint (T.findHint locale)
        , TextInput.search
        , TextInput.autofocus
        , TextInput.settings settings
        ]
    , Layout.stack [ Layout.gap 2 ]
        (case model.results of
            Remote.Loaded [] ->
                [ Text.paragraph (T.findNone locale) ]

            Remote.Loaded items ->
                List.map (foundRow settings) items

            Remote.Failed _ ->
                [ Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] (T.searchFailed locale) ]

            _ ->
                [ Text.caption (Copy.loading locale) ]
        )
    ]


foundRow : Settings -> Invoices.InvoiceRow -> Html Msg
foundRow settings inv =
    let
        locale =
            Settings.locale settings
    in
    Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter ]
        [ Text.paragraph (inv.number ++ " - " ++ inv.customerName)
        , Text.caption (Ui.money settings inv.outstanding ++ " - " ++ Ui.date settings inv.dueDate)
        , Button.view
            [ Button.primary, Button.id ("reconcile-pick-" ++ String.fromInt inv.id), Button.onClick (Pick inv), Button.settings settings ]
            (T.settle locale)
        ]
