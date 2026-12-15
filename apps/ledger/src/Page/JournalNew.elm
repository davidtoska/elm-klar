module Page.JournalNew exposing (Model, Msg, init, isDirty, listen, subscriptions, update, view)

{-| A new journal entry (screen 8): a header (date, memo, currency, rate) and the lines in a
`DataGrid`. The grid never adds rows, so the page keeps eight and adds four when the last is
used. Account codes are text on purpose: accountants type and paste codes, and the page checks
each against the chart and lists the problems above the grid with a button that focuses the cell.
A line with a VAT code is entered gross; the server posts the net and the tax. The server's 422
answers (`lines.2.accountId`) are put on the cells they name.
-}

import Api
import Api.Journal
import Copy
import Copy.Journal as Words
import Copy.JournalNew as Text_
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events
import Json.Decode as Decode exposing (Decoder)
import Klar
import Klar.Button as Button
import Klar.Card as Card
import Klar.DataGrid as Grid
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Kbd as Kbd
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money exposing (Currency)
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Ledger.Balance as Balance
import Page.JournalHeader as Header exposing (fields, form)
import Page.JournalLines as Lines exposing (Meta, Row)
import Page.JournalSums as Sums
import Route
import Ui exposing (Effect(..))



-- MODEL


type alias Model =
    { form : Form.State ()
    , grid : Grid.State Int
    , rows : List Row
    , nextId : Int
    , meta : Remote Meta
    , copy : Maybe Api.Journal.Entry
    , copied : String
    , touched : Bool
    , posted : Maybe ( Int, String )
    , sent : List Row
    , keys : Api.Keys
    , example : Popover.State
    , shortcuts : Shortcut.State
    }


type Msg
    = GotMeta (Result Api.Failure Meta)
    | ReloadMeta
    | GotRate String String (Result Api.Failure Int)
    | GotCopy (Result Api.Failure Api.Journal.Entry)
    | FormMsg Form.Msg
    | GridMsg Grid.Msg
    | AddLines
    | RemoveLine
    | BalanceLast
    | Save Bool
    | SaveNow Bool
    | Saved Submission.Ticket Bool (List Row) (Result Api.Failure Api.Journal.Entry)
    | FocusCell Int String
    | PopoverMsg Popover.Msg
    | ShortcutMsg Shortcut.Msg
    | NoOp


firstRows : Int -> List Row
firstRows start =
    List.range start (start + 7) |> List.map Lines.emptyRow


{-| `query` may say `copy=12`: the entry to start from.
-}
init : String -> Settings -> String -> ( Model, Cmd Msg )
init seed settings query =
    let
        copyId =
            query
                |> String.split "&"
                |> List.filter (String.startsWith "copy=")
                |> List.head
                |> Maybe.andThen (String.dropLeft 5 >> String.toInt)
    in
    ( { form =
            Form.init form
                |> Form.set fields.currency (Just "NOK")
                |> (case Settings.today settings of
                        Just today ->
                            Form.set fields.date (Just today)

                        Nothing ->
                            identity
                   )
                |> Form.markClean
      , grid = Grid.init "entry-grid"
      , rows = firstRows 1
      , nextId = 9
      , meta = Remote.NotAsked |> Remote.refresh
      , copy = Nothing
      , copied = ""
      , touched = False
      , posted = Nothing
      , sent = []
      , keys = Api.initKeys seed
      , example = Popover.init "paste-example"
      , shortcuts = Shortcut.init
      }
    , Cmd.batch
        [ loadMeta
        , case copyId of
            Just id ->
                Ui.get ("/api/journal/" ++ String.fromInt id) Api.Journal.entryDecoder GotCopy

            Nothing ->
                Cmd.none
        ]
    )


loadMeta : Cmd Msg
loadMeta =
    Ui.get "/api/meta" Lines.metaDecoder GotMeta


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form || model.touched


currencyOf : Model -> Currency
currencyOf model =
    Form.get fields.currency model.form
        |> Maybe.andThen Money.currency
        |> Maybe.withDefault Money.nok


ratePpm : Model -> Int
ratePpm model =
    if Form.get fields.currency model.form == Just "NOK" then
        1000000

    else
        Form.get fields.rate model.form |> Maybe.map (\r -> round (r * 1000000)) |> Maybe.withDefault 0



-- THE GRID


gridAttributes : Settings -> Model -> List (Grid.Attribute Int Row Msg)
gridAttributes settings model =
    let
        locale =
            Settings.locale settings

        currency =
            currencyOf model

        code =
            Money.currencyCode currency

        nameOf row =
            Remote.toMaybe model.meta
                |> Maybe.andThen (\meta -> Dict.get (String.trim row.account) meta.byCode)
                |> Maybe.map (Lines.accountLabel locale)
                |> Maybe.withDefault ""

        vatOptions =
            Remote.toMaybe model.meta
                |> Maybe.map (\meta -> meta.vatCodes |> List.filter .active |> List.map (\v -> Select.option v.code v.code))
                |> Maybe.withDefault []
    in
    [ Grid.ariaLabel (Text_.gridLabel locale)
    , Grid.settings settings
    , Grid.rowId Ids.int .id
    , Grid.remote (Remote.Loaded model.rows)
    , Grid.columns
        [ Grid.text Lines.accountCol { header = Lines.columnLabel locale "account", get = .account, set = \v r -> { r | account = v } }
        , Grid.computed Lines.nameCol { header = Text_.accountName locale, get = nameOf }
        , Grid.text Lines.memoCol { header = Lines.columnLabel locale "memo", get = .memo, set = \v r -> { r | memo = v } }
        , Grid.money currency Lines.debitCol { header = Lines.columnLabel locale "debit" ++ " (" ++ code ++ ")", get = .debit, set = \v r -> { r | debit = v } }
            |> Grid.range 0 100000000
        , Grid.money currency Lines.creditCol { header = Lines.columnLabel locale "credit" ++ " (" ++ code ++ ")", get = .credit, set = \v r -> { r | credit = v } }
            |> Grid.range 0 100000000
        , Grid.choice Ids.string Lines.vatCol { header = Lines.columnLabel locale "vat", options = vatOptions, get = .vat, set = \v r -> { r | vat = v } }
        ]
    ]


{-| The rows with what was typed written in (`changes`).
-}
effective : Settings -> Model -> List Row
effective settings model =
    let
        changes =
            Grid.changes (gridAttributes settings model) model.grid
                |> List.map (\c -> ( c.id, c.after ))
                |> Dict.fromList
    in
    List.map (\r -> Dict.get r.id changes |> Maybe.withDefault r) model.rows


addRows : Int -> Model -> Model
addRows count model =
    { model
        | rows = model.rows ++ (List.range model.nextId (model.nextId + count - 1) |> List.map Lines.emptyRow)
        , nextId = model.nextId + count
    }


{-| After every change of the grid: four more rows when the last is used, and whether anything
is typed (for the leave guard).
-}
settleGrid : Settings -> Model -> Model
settleGrid settings model =
    let
        grown =
            if List.drop (List.length model.rows - 1) (effective settings model) |> List.any Lines.isUsed then
                addRows 4 model

            else
                model
    in
    { grown | touched = not (List.isEmpty (Grid.changes (gridAttributes settings grown) grown.grid)) }


problemsOf : Settings -> Model -> List Lines.Problem
problemsOf settings model =
    Lines.problems (Settings.locale settings)
        (Remote.toMaybe model.meta)
        (effective settings model)
        (Grid.problems (gridAttributes settings model) model.grid
            |> List.map (\p -> ( p.id, Grid.columnName p.column, p.problem ))
        )


{-| Why Save is not available now, or `Nothing`.
-}
blocker : Settings -> Model -> Maybe String
blocker settings model =
    let
        locale =
            Settings.locale settings

        rows =
            effective settings model |> Lines.used |> List.map Tuple.second
    in
    case model.meta of
        Remote.Loaded _ ->
            if List.length rows < 2 then
                Just (Text_.needTwoLines locale)

            else if not (List.isEmpty (problemsOf settings model)) then
                Just (Text_.fixProblems locale)

            else
                case Balance.totals (currencyOf model) (Lines.amounts rows) of
                    Err _ ->
                        Just (Text_.tooLarge locale)

                    Ok t ->
                        if Balance.balanced t then
                            Nothing

                        else if Money.isZero t.difference then
                            Just (Text_.enterAmounts locale)

                        else
                            Just (Text_.differBy locale (Ui.amount settings (Money.abs t.difference)))

        _ ->
            Just (Text_.loadingChart locale)


{-| When the chart and the entry to copy have both arrived, fill the page from the entry.
-}
applyCopy : Model -> ( Model, Cmd Msg )
applyCopy model =
    case ( model.copy, Remote.toMaybe model.meta ) of
        ( Just entry, Just meta ) ->
            let
                copied =
                    Lines.rowsFromEntry meta 1 entry.lines

                filled =
                    { model
                        | form =
                            model.form
                                |> Form.set fields.currency (Just entry.currency)
                                |> Form.set fields.memo entry.memo
                                |> Form.markClean
                        , grid = Grid.init "entry-grid"
                        , rows = copied
                        , nextId = List.length copied + 1
                        , copy = Nothing
                        , copied = entry.number
                    }
                        |> addRows (max 4 (8 - List.length copied))
            in
            ( filled, rateCmd filled )

        _ ->
            ( model, Cmd.none )


rateCmd : Model -> Cmd Msg
rateCmd model =
    case ( Form.get fields.currency model.form, Form.get fields.date model.form ) of
        ( Just currency, Just date ) ->
            if currency == "NOK" then
                Cmd.none

            else
                Ui.get ("/api/rates/on?currency=" ++ currency ++ "&date=" ++ Date.toIso date)
                    (Decode.field "ratePpm" Decode.int)
                    (GotRate currency (Date.toIso date))

        _ ->
            Cmd.none



-- UPDATE


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        GotMeta result ->
            let
                ( meta, effect ) =
                    Ui.settle model.meta result

                ( next, cmd ) =
                    applyCopy { model | meta = meta }
            in
            ( next, cmd, effect )

        ReloadMeta ->
            ( { model | meta = Remote.refresh model.meta }, loadMeta, NoEffect )

        GotRate currency date result ->
            case result of
                Ok ppm ->
                    if Form.get fields.currency model.form == Just currency && Maybe.map Date.toIso (Form.get fields.date model.form) == Just date then
                        ( { model | form = Form.set fields.rate (Just (toFloat ppm / 1000000)) model.form }, Cmd.none, NoEffect )

                    else
                        ( model, Cmd.none, NoEffect )

                Err failure ->
                    ( model, Cmd.none, unauthorized failure )

        GotCopy result ->
            case result of
                Ok entry ->
                    let
                        ( next, cmd ) =
                            applyCopy { model | copy = Just entry }
                    in
                    ( next, cmd, NoEffect )

                Err failure ->
                    ( model, Cmd.none, unauthorized failure )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                next =
                    { model | form = state }
            in
            if Form.get fields.currency state /= Form.get fields.currency model.form then
                let
                    converted =
                        convert settings model next
                in
                ( converted, Cmd.batch [ Cmd.map FormMsg cmd, rateCmd converted ], NoEffect )

            else if Form.get fields.date state /= Form.get fields.date model.form then
                ( next, Cmd.batch [ Cmd.map FormMsg cmd, rateCmd next ], NoEffect )

            else
                ( next, Cmd.map FormMsg cmd, NoEffect )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( settleGrid settings { model | grid = grid }, Cmd.map GridMsg cmd, NoEffect )

        AddLines ->
            ( addRows 4 model, Cmd.none, NoEffect )

        RemoveLine ->
            case Grid.focusedCell Ids.int model.grid of
                Just cell ->
                    let
                        removed =
                            { model
                                | rows = List.filter (\r -> r.id /= cell.row) model.rows
                                , grid = Grid.revertRow Ids.int cell.row model.grid
                            }
                    in
                    ( settleGrid settings
                        (if List.length removed.rows < 2 then
                            addRows 4 removed

                         else
                            removed
                        )
                    , Cmd.map GridMsg (Grid.focusAfterRemoval Ids.int model.grid (List.map .id model.rows) cell.row)
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        BalanceLast ->
            balanceLast settings model

        Save again ->
            -- A cell being edited holds text that is not in the rows yet. Moving the focus to the
            -- button commits it (leaving the text box keeps the text); the save follows.
            case Grid.editing Ids.int model.grid of
                Just _ ->
                    ( model, Klar.focus "post-entry" (SaveNow again), NoEffect )

                Nothing ->
                    update settings (SaveNow again) model

        SaveNow again ->
            if blocker settings model /= Nothing then
                ( model, Cmd.none, NoEffect )

            else
                save settings again model

        Saved ticket again sent result ->
            saved settings ticket again sent result model

        FocusCell row column ->
            ( model, Klar.focus (Grid.cellId Ids.int model.grid row (Grid.columnId column)) NoOp, NoEffect )

        PopoverMsg inner ->
            let
                ( example, cmd ) =
                    Popover.update inner model.example
            in
            ( { model | example = example }, Cmd.map PopoverMsg cmd, NoEffect )

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update (shortcuts settings) inner model.shortcuts
            in
            case fired of
                Just action ->
                    update settings action { model | shortcuts = state }

                Nothing ->
                    ( { model | shortcuts = state }, Cmd.none, NoEffect )


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


{-| The last line used takes what is missing so that the entry balances.
-}
balanceLast : Settings -> Model -> ( Model, Cmd Msg, Effect )
balanceLast settings model =
    let
        rows =
            effective settings model

        show m =
            Maybe.map (Money.toAmountString (Settings.locale settings)) m |> Maybe.withDefault ""
    in
    case Lines.used rows |> List.map Tuple.first |> List.maximum of
        Just index ->
            case ( Balance.balancing (currencyOf model) index (Lines.amounts rows), List.drop index rows |> List.head ) of
                ( Ok line, Just row ) ->
                    let
                        grid =
                            Grid.setCells (gridAttributes settings model)
                                [ { id = row.id, column = Lines.debitCol, text = show line.debit }
                                , { id = row.id, column = Lines.creditCol, text = show line.credit }
                                ]
                                model.grid
                    in
                    ( settleGrid settings { model | grid = grid }, Cmd.none, NoEffect )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Nothing ->
            ( model, Cmd.none, NoEffect )


{-| A new currency: what was typed is written into the rows and read again in the currency (all
the currencies of the app have two decimals), and the grid forgets its typed text and its undo
steps. `old` is the model before the currency changed, `next` the one after.
-}
convert : Settings -> Model -> Model -> Model
convert settings old next =
    let
        currency =
            currencyOf next

        again m =
            m |> Maybe.andThen (\amount -> Money.fromMinor currency (Money.toMinor amount))
    in
    settleGrid settings
        { next
            | rows = effective settings old |> List.map (\r -> { r | debit = again r.debit, credit = again r.credit })
            , grid = Grid.revertAll old.grid
        }


save : Settings -> Bool -> Model -> ( Model, Cmd Msg, Effect )
save settings again model =
    let
        rows =
            effective settings model |> Lines.used |> List.map Tuple.second

        attempt =
            Form.submit (Settings.locale settings) form model.form

        ( key, keys ) =
            Api.takeKey model.keys

        send r =
            case Remote.toMaybe model.meta of
                Just meta ->
                    Api.requestIn (Settings.locale settings)
                        { method = "POST"
                        , path = "/api/journal"
                        , key = key
                        , body = Just (Lines.encodeEntry meta { date = r.values.date, memo = r.values.memo, currency = r.values.currency, ratePpm = ratePpm model } rows)
                        , decoder = Api.Journal.entryDecoder
                        , toMsg = Saved r.ticket again rows
                        }

                Nothing ->
                    Cmd.none
    in
    ( { model | form = attempt.state, keys = keys, sent = rows }
    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
    , NoEffect
    )


saved : Settings -> Submission.Ticket -> Bool -> List Row -> Result Api.Failure Api.Journal.Entry -> Model -> ( Model, Cmd Msg, Effect )
saved settings ticket again sent result model =
    let
        keys =
            Api.settleKey result model.keys
    in
    case result of
        Ok entry ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok (Text_.postedEntry (Settings.locale settings) entry.number)) form model.form
            in
            if again then
                ( { model
                    | form = Form.set fields.memo "" state |> Form.markClean
                    , grid = Grid.init "entry-grid"
                    , rows = firstRows model.nextId
                    , nextId = model.nextId + 8
                    , touched = False
                    , posted = Just ( entry.id, entry.number )
                    , copied = ""
                    , keys = keys
                  }
                , Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus (Form.domId fields.memo) NoOp ]
                , NoEffect
                )

            else
                ( { model | form = Form.markClean state, grid = Grid.revertAll model.grid, touched = False, keys = keys }
                , Cmd.map FormMsg cmd
                , GoTo (Route.href (Route.JournalDetail entry.id))
                )

        Err failure ->
            if failure.status == 401 then
                ( model, Cmd.none, Unauthorized )

            else if failure.status == 422 then
                let
                    cells =
                        failure.fields |> Dict.toList |> List.filterMap (Lines.cellOf sent)

                    others =
                        failure.fields
                            |> Dict.toList
                            |> List.filter (\( k, _ ) -> Lines.cellOf sent ( k, "" ) == Nothing)

                    ( state, cmd ) =
                        Form.finish ticket (Err (Submission.Rejected (List.map (\( k, m ) -> { field = k, message = m }) others))) form model.form
                in
                ( { model | form = state, grid = Grid.rejected (gridAttributes settings model) cells model.grid, keys = keys }
                , Cmd.map FormMsg cmd
                , NoEffect
                )

            else
                let
                    ( state, cmd ) =
                        Form.finish ticket (Err (Api.submissionError failure)) form model.form
                in
                ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, NoEffect )



-- KEYS


{-| Only keys with Mod: a printable key on a focused cell starts editing it, so `?`, `/`, `n` and
`g` reach the grid (plan section 7).
-}
shortcuts : Settings -> List (Shortcut.Shortcut Msg)
shortcuts settings =
    let
        locale =
            Settings.locale settings

        group =
            Text_.groupName locale
    in
    [ Shortcut.shortcut (Shortcut.mod Shortcut.enter) group (Text_.shortcutPost locale) (Save False) |> Shortcut.inInputs
    , Shortcut.shortcut (Shortcut.mod (Shortcut.shift Shortcut.enter)) group (Text_.shortcutPostAndNew locale) (Save True) |> Shortcut.inInputs
    , Shortcut.shortcut (Shortcut.mod (Shortcut.shift (Shortcut.char 'l'))) group (Text_.shortcutAdd locale) AddLines |> Shortcut.inInputs
    ]


listen : Settings -> Model -> Html.Attribute Msg
listen settings model =
    Shortcut.listen ShortcutMsg (shortcuts settings) model.shortcuts


subscriptions : Settings -> Model -> Sub Msg
subscriptions settings model =
    Shortcut.subscription ShortcutMsg (shortcuts settings) model.shortcuts


{-| KLAR GAP: on a focused cell that is not being edited the grid answers Mod+Enter and
Mod+Shift+Enter with "a key that goes nowhere" and prevents the default, so `Shortcut` (which
ignores a key whose default was prevented) never sees them. This handler takes exactly those
keys, and only when the default was prevented, so a key the shortcut already handled (a cell
being edited) is not handled twice.
-}
swallowedSave : Decoder Msg
swallowedSave =
    Decode.map5
        (\prevented key ctrl meta shift ->
            if prevented && key == "Enter" && (ctrl || meta) then
                Decode.succeed (Save shift)

            else
                Decode.fail "not a swallowed save key"
        )
        (Decode.field "defaultPrevented" Decode.bool)
        (Decode.field "key" Decode.string)
        (Decode.field "ctrlKey" Decode.bool)
        (Decode.field "metaKey" Decode.bool)
        (Decode.field "shiftKey" Decode.bool)
        |> Decode.andThen identity



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        rows =
            effective settings model

        meta =
            Remote.toMaybe model.meta
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = Copy.newEntry locale
            , subtitle = Text_.intro locale
            , back = Just ( Route.href Route.Journal, Copy.journal locale )
            , actions = []
            , badges = []
            }
        , Sums.viewNotices settings
            { posted = model.posted
            , copied = model.copied
            , chartFailed = Remote.isFailed model.meta
            , onRetry = ReloadMeta
            }
        , Card.view [ Card.title (Words.details locale), Card.headingLevel 2 ] [ Header.view settings FormMsg (Save False) model.form ]
        , Card.view [ Card.title (Words.lines locale), Card.headingLevel 2 ]
            [ Layout.stack [ Layout.gap 3 ]
                [ Sums.viewToolbar settings
                    { add = AddLines
                    , remove = RemoveLine
                    , balance = BalanceLast
                    , nothingUsed = List.isEmpty (Lines.used rows)
                    , toMsg = PopoverMsg
                    , example = model.example
                    , exampleText = Sums.exampleText settings (currencyOf model) meta
                    }
                , Sums.viewProblems settings FocusCell (problemsOf settings model)
                , Html.div [ Html.Events.on "keydown" swallowedSave ]
                    [ Grid.view GridMsg (gridAttributes settings model) model.grid ]
                , Sums.viewTotals settings (currencyOf model) (ratePpm model) (Lines.used rows |> List.map Tuple.second)
                , Sums.viewPreview settings (currencyOf model) meta rows
                , viewActions settings model
                ]
            ]
        ]


viewActions : Settings -> Model -> Html Msg
viewActions settings model =
    let
        locale =
            Settings.locale settings

        reason =
            blocker settings model

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        button id primary click label =
            Button.view
                ([ if primary then
                    Button.primary

                   else
                    Button.secondary
                 , Button.id id
                 , Button.ariaDisabled (reason /= Nothing || saving)
                 , Button.loading (saving && primary)
                 , Button.onClick click
                 , Button.settings settings
                 ]
                    ++ (if reason /= Nothing then
                            [ Button.htmlAttrs [ Attr.attribute "aria-describedby" "post-reason" ] ]

                        else
                            []
                       )
                )
                label
    in
    Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
        [ Html.span [ Attr.id "post-reason" ] [ Text.caption (Maybe.withDefault "" reason) ]
        , Layout.spacer
        , Button.view [ Button.secondary, Button.href (Link.internal (Route.href Route.Journal)), Button.settings settings ] (Copy.cancel locale)
        , button "post-and-new" False (Save True) (Text_.postAndNew locale)
        , button "post-entry" True (Save False) (Text_.postEntry locale)
        , Html.span [ Attr.style "white-space" "nowrap" ] [ Kbd.view [ Kbd.settings settings, Kbd.small ] (Shortcut.mod Shortcut.enter) ]
        ]
