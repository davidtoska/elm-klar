module Page.PayBands exposing (Model, Msg, init, isDirty, update, view)

{-| Pay and bands, the Bands tab (screen 24): a `DataGrid` of minimum, midpoint and maximum of
every job family and level in one currency, saved as one all-or-nothing request with its own
Save bar. A row with the minimum over the midpoint (or the midpoint over the maximum) is
marked in the grid before anything is sent, and the server refuses it as well. A band someone
else changed in the meantime comes back marked with the other values. People with only
`compensation.viewAll` see the grid read only.
-}

import Api exposing (Failure)
import Api.Pay as Pay exposing (Band, Bands)
import Context exposing (Context, Out(..))
import Copy.Labels as Labels
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.Form.Layout as FormLayout
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Ui
import Ui.Pay as Frame
import Ui.SheetConflict as SheetConflict


type alias Model =
    { currency : String
    , data : Remote Bands
    , select : Select.State String
    , grid : Grid.State Int
    , clashes : List SheetConflict.Clash
    , dirty : Bool
    , saving : Bool
    , notice : Maybe ( Theme.Tone, String )
    , writes : Api.Writes
    }


type Msg
    = Got (Result Failure Bands)
    | Retry
    | GridMsg Grid.Msg
    | CurrencyMsg (Select.Msg String)
    | Save
    | Saved (List Band) (Result Failure (List Band))
    | Discard
    | KeepMine
    | TakeTheirs
    | NoOp


init : Context -> String -> ( Model, Cmd Msg )
init ctx query =
    let
        currency =
            if String.contains "currency=SEK" query then
                "SEK"

            else if String.contains "currency=GBP" query then
                "GBP"

            else
                "NOK"
    in
    ( { currency = currency
      , data = Remote.Loading
      , select = Select.init "bands-currency" |> Select.setValue (Just currency)
      , grid = Grid.init "bands-grid"
      , clashes = []
      , dirty = False
      , saving = False
      , notice = Nothing
      , writes = Api.noWrites
      }
    , load ctx currency
    )


load : Context -> String -> Cmd Msg
load ctx currency =
    Api.get (Ui.lang ctx) ("/api/pay/bands?currency=" ++ currency) Pay.bandsDecoder Got


isDirty : Model -> Bool
isDirty model =
    model.dirty


rows : Model -> List Band
rows model =
    Remote.toMaybe model.data |> Maybe.map .rows |> Maybe.withDefault []


editable : Model -> Bool
editable model =
    Remote.toMaybe model.data |> Maybe.map .editable |> Maybe.withDefault False


currencyOf : Model -> Money.Currency
currencyOf model =
    Money.currency model.currency |> Maybe.withDefault Money.nok


minColumn : Grid.ColumnId
minColumn =
    Grid.columnId "min"


midColumn : Grid.ColumnId
midColumn =
    Grid.columnId "mid"


maxColumn : Grid.ColumnId
maxColumn =
    Grid.columnId "max"


gridAttributes : Context -> Model -> List (Grid.Attribute Int Band Msg)
gridAttributes ctx model =
    let
        t =
            Ui.pick ctx

        locked =
            not (editable model)

        cur =
            currencyOf model

        amount column header get set =
            Grid.money cur column { header = header ++ " (" ++ model.currency ++ ")", get = get, set = set }
                |> Grid.required
                |> Grid.readOnlyWhen (\_ -> locked)

        -- the same amount without decimals: seven figures fit in the narrow column
        units column header get set =
            Grid.number column
                { header = header ++ " (" ++ model.currency ++ ")"
                , get = get >> Maybe.map Money.toFloat
                , set = Maybe.andThen (\value -> Money.fromMinor cur (round (value * 100))) >> set
                }
                |> Grid.whole
                |> Grid.required
                |> Grid.readOnlyWhen (\_ -> locked)
                |> Grid.width 85

        edge =
            if ctx.phone then
                units

            else
                amount

        family =
            .jobFamily >> Labels.jobFamily (Ui.lang ctx)

        -- On a phone nothing stays pinned, so the band is one short column and the whole row fits.
        bandColumns =
            if ctx.phone then
                [ Grid.computed (Grid.columnId "band") { header = t "Bånd" "Band", get = \r -> family r ++ " " ++ String.fromInt r.level } |> Grid.width 103 ]

            else
                [ Grid.text (Grid.columnId "family") { header = t "Stillingsfamilie" "Job family", get = family, set = \_ r -> r } |> Grid.readOnly |> Grid.pinned
                , Grid.text (Grid.columnId "level") { header = t "Nivå" "Level", get = \r -> String.fromInt r.level, set = \_ r -> r } |> Grid.readOnly
                ]
    in
    [ Grid.ariaLabel (t "Lønnsbånd" "Salary bands")
    , Grid.settings ctx.settings
    , Grid.rowId Ids.int .id
    , Grid.remote (Remote.map .rows model.data)
    , Grid.onRetry Retry
    , Grid.columns
        (bandColumns
            ++ [ edge minColumn (t "Minimum" "Minimum") .min (\v r -> { r | min = v })
               , edge midColumn (t "Midtpunkt" "Midpoint") .mid (\v r -> { r | mid = v })
               , edge maxColumn (t "Maksimum" "Maximum") .max (\v r -> { r | max = v })
               ]
        )
    ]


markDirty : Context -> Model -> Model
markDirty ctx model =
    { model | dirty = not (List.isEmpty (Grid.changes (gridAttributes ctx model) model.grid)) }


{-| The rows in the wrong order, as problems of their cells: the minimum over the midpoint is
on the minimum, the midpoint over the maximum on the midpoint.
-}
orderProblems : Context -> List Band -> List { row : Band, column : Grid.ColumnId, problem : String }
orderProblems ctx sent =
    let
        over a b =
            case ( a, b ) of
                ( Just x, Just y ) ->
                    Money.compare x y == GT

                _ ->
                    False

        one r =
            (if over r.min r.mid then
                [ { row = r, column = minColumn, problem = Ui.pick ctx "Minimum kan ikke være over midtpunktet." "The minimum cannot be above the midpoint." } ]

             else
                []
            )
                ++ (if over r.mid r.max then
                        [ { row = r, column = midColumn, problem = Ui.pick ctx "Midtpunktet kan ikke være over maksimum." "The midpoint cannot be above the maximum." } ]

                    else
                        []
                   )
    in
    List.concatMap one sent



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            case result of
                Ok data ->
                    ( { model
                        | data = Ui.settle model.data result
                        , currency = data.currency
                        , select = Select.setValue (Just data.currency) model.select
                        , grid = Grid.revertAll model.grid
                        , clashes = []
                        , dirty = False
                      }
                    , Cmd.none
                    , []
                    )

                Err failure ->
                    ( { model | data = Ui.settle model.data result }, Cmd.none, ended failure )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load ctx model.currency, [] )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( markDirty ctx { model | grid = grid }, Cmd.map GridMsg cmd, [] )

        CurrencyMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.select

                picked =
                    Select.value select
            in
            case picked of
                Just code ->
                    if code /= model.currency then
                        ( { model | select = select, currency = code, data = Remote.refresh model.data, notice = Nothing }
                        , Cmd.batch [ Cmd.map CurrencyMsg cmd, load ctx code ]
                        , [ ReplaceQuery ("currency=" ++ code) ]
                        )

                    else
                        ( { model | select = select }, Cmd.map CurrencyMsg cmd, [] )

                Nothing ->
                    ( { model | select = select }, Cmd.map CurrencyMsg cmd, [] )

        Discard ->
            -- the button is disabled now, so the focus goes to the grid
            ( { model | grid = Grid.revertAll model.grid, clashes = [], dirty = False, notice = Nothing }, Cmd.map GridMsg (Grid.focus model.grid), [] )

        KeepMine ->
            ( { model
                | grid = SheetConflict.keepMine .id (rows model) (gridAttributes ctx model) model.clashes model.grid
                , clashes = []
                , notice = Just ( Theme.Warning, Ui.pick ctx "Verdiene dine er beholdt. Lagre for å erstatte de nye." "Your values are kept. Save to replace the new ones." )
              }
            , Klar.focus "bands-said" NoOp
            , []
            )

        TakeTheirs ->
            ( markDirty ctx
                { model
                    | grid = SheetConflict.takeTheirs (gridAttributes ctx model) (SheetConflict.open (gridAttributes ctx model) model.grid model.clashes) model.grid
                    , clashes = []
                    , notice = Just ( Theme.Info, Ui.pick ctx "De nye verdiene står i arket." "The new values are in the sheet." )
                }
            , Klar.focus "bands-said" NoOp
            , []
            )

        NoOp ->
            ( model, Cmd.none, [] )

        Save ->
            let
                sent =
                    Grid.changes (gridAttributes ctx model) model.grid |> List.map .after

                versionOf id =
                    List.filter (\r -> r.id == id) (rows model) |> List.head |> Maybe.map .version |> Maybe.withDefault 0

                payload =
                    Pay.bandsBody model.currency versionOf sent

                ( key, writes ) =
                    Api.keyFor ctx.keySeed "bands" payload model.writes

                wrong =
                    orderProblems ctx sent
            in
            if List.isEmpty sent || model.saving then
                ( model, Cmd.none, [] )

            else if not (List.isEmpty wrong) then
                { model
                    | grid = Grid.rejected (gridAttributes ctx model) wrong model.grid
                    , notice = Just ( Theme.Danger, Ui.pick ctx "Noen bånd er i feil rekkefølge og er markert. Ingenting ble lagret." "Some bands are in the wrong order and are marked. Nothing was saved." )
                }
                    |> refused ctx wrong
                    |> (\( next, cmd ) -> ( next, cmd, [] ))

            else
                ( { model | saving = True, writes = writes, notice = Nothing }
                , Api.send (Ui.lang ctx) "PUT" "/api/pay/bands" key payload (Pay.bandsSavedDecoder model.currency) (Saved sent)
                , []
                )

        Saved sent result ->
            let
                writes =
                    Api.settleWrite result model.writes

                base =
                    { model | saving = False, writes = writes }
            in
            case result of
                Ok saved ->
                    let
                        byId =
                            saved |> List.map (\r -> ( r.id, r )) |> Dict.fromList

                        replaced =
                            { base
                                | data = Remote.map (\d -> { d | rows = List.map (\r -> Dict.get r.id byId |> Maybe.withDefault r) d.rows }) base.data
                            }

                        next =
                            { replaced | grid = Grid.accept (gridAttributes ctx replaced) replaced.grid }
                    in
                    ( markDirty ctx { next | notice = Just ( Theme.Success, savedText ctx (List.length saved) ) }
                    , Klar.focus "bands-said" NoOp
                    , []
                    )

                Err failure ->
                    let
                        ( next, cmd ) =
                            case Api.current (Pay.bandsSavedDecoder model.currency) failure of
                                Just current ->
                                    conflicted ctx current base

                                Nothing ->
                                    rejectedBy ctx sent failure base
                    in
                    ( markDirty ctx next, cmd, ended failure )


savedText : Context -> Int -> String
savedText ctx n =
    Ui.count ctx n ( "bånd lagret.", "bånd lagret." ) ( "band saved.", "bands saved." )


{-| Where the focus goes when a save is refused: the first marked cell, else the message.
-}
refused : Context -> List { row : Band, column : Grid.ColumnId, problem : String } -> Model -> ( Model, Cmd Msg )
refused ctx cells model =
    case cells of
        first :: _ ->
            let
                ( grid, cmd ) =
                    Grid.focusCell (gridAttributes ctx model) first.row.id first.column model.grid
            in
            ( { model | grid = grid }, Cmd.map GridMsg cmd )

        [] ->
            ( model, Klar.focus "bands-said" NoOp )


{-| Rows somebody else saved first: their values come into the grid, what was typed stays, and
the cells both changed are marked.
-}
conflicted : Context -> List Band -> Model -> ( Model, Cmd Msg )
conflicted ctx current model =
    let
        fresh row =
            current |> List.filter (\r -> r.id == row.id) |> List.head |> Maybe.withDefault row

        next =
            { model | data = Remote.map (\d -> { d | rows = List.map fresh d.rows }) model.data }

        found =
            SheetConflict.resolve (Ui.lang ctx)
                (sheetOf ctx)
                { before = gridAttributes ctx model, after = gridAttributes ctx next, current = current }
                model.grid

        marked =
            { next | grid = found.grid, clashes = found.clashes, notice = Just ( Theme.Danger, found.notice ) }
    in
    case found.clashes of
        first :: _ ->
            let
                ( grid, cmd ) =
                    Grid.focusCell (gridAttributes ctx marked) first.id first.column marked.grid
            in
            ( { marked | grid = grid }, Cmd.map GridMsg cmd )

        [] ->
            ( marked, Klar.focus "bands-said" NoOp )


sheetOf : Context -> SheetConflict.Sheet Band
sheetOf ctx =
    let
        -- as the grid writes it: the narrow columns of a phone are whole numbers. The value of the
        -- server typed in this way is no change
        amount get =
            get
                >> Maybe.map
                    (if ctx.phone then
                        Money.toFloat >> Format.decimal (Ui.lang ctx) 0

                     else
                        Money.toAmountString (Ui.lang ctx)
                    )
                >> Maybe.withDefault ""
    in
    { id = .id
    , name = \r -> Labels.jobFamily (Ui.lang ctx) r.jobFamily ++ " " ++ String.fromInt r.level
    , columns =
        [ { id = minColumn, label = Ui.pick ctx "Minimum" "The minimum", text = amount .min }
        , { id = midColumn, label = Ui.pick ctx "Midtpunktet" "The midpoint", text = amount .mid }
        , { id = maxColumn, label = Ui.pick ctx "Maksimum" "The maximum", text = amount .max }
        ]
    }


answers : Context -> Model -> List (Html Msg)
answers ctx model =
    if List.isEmpty (SheetConflict.open (gridAttributes ctx model) model.grid model.clashes) then
        []

    else
        [ SheetConflict.actions ctx { keep = KeepMine, take = TakeTheirs } ]


rejectedBy : Context -> List Band -> Failure -> Model -> ( Model, Cmd Msg )
rejectedBy ctx sent failure model =
    let
        at i =
            List.head (List.drop i sent)

        cells =
            Pay.problemsOf failure
                |> List.filterMap
                    (\( i, field, message ) ->
                        Maybe.map2 (\row column -> { row = row, column = column, problem = message }) (at i) (columnOf field)
                    )
    in
    { model
        | grid = Grid.rejected (gridAttributes ctx model) cells model.grid
        , notice = Just ( Theme.Danger, failure.message )
    }
        |> refused ctx cells


columnOf : String -> Maybe Grid.ColumnId
columnOf field =
    case field of
        "min" ->
            Just minColumn

        "mid" ->
            Just midColumn

        "max" ->
            Just maxColumn

        _ ->
            Nothing


ended : Failure -> List Out
ended failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        attrs =
            gridAttributes ctx model
    in
    Frame.frame ctx
        Frame.Bands
        []
        [ Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
            [ Select.view CurrencyMsg
                [ Select.label (t "Valuta" "Currency")
                , Select.options (List.map (\c -> Select.option c c) (Remote.toMaybe model.data |> Maybe.map .currencies |> Maybe.withDefault [ "NOK", "SEK", "GBP" ]))
                , Select.disabled (model.dirty || model.saving)
                , Select.settings ctx.settings
                ]
                model.select
            , Layout.spacer
            , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] model.dirty
            , Button.view [ Button.secondary, Button.id "bands-discard", Button.disabled (not model.dirty || model.saving), Button.onClick Discard, Button.settings ctx.settings ] (t "Forkast" "Discard")
            , Button.view
                [ Button.primary
                , Button.id "bands-save"
                , Button.disabled (not (Grid.canSave attrs model.grid) || not model.dirty)
                , Button.loading model.saving
                , Button.onClick Save
                , Button.settings ctx.settings
                ]
                (t "Lagre endringer" "Save changes")
            ]
        , case model.notice of
            Just ( tone, text ) ->
                Ui.landing "bands-said" [ Alert.view [ Alert.tone tone, Alert.id "bands-notice", Alert.actions (answers ctx model), Alert.settings ctx.settings ] text ]

            Nothing ->
                Html.text ""
        , if editable model then
            Text.muted (t "Pil og Enter flytter i rutenettet; Ctrl+D fyller nedover; Ctrl+Z angrer. Minimum ≤ midtpunkt ≤ maksimum." "Arrows and Enter move in the grid; Ctrl+D fills down; Ctrl+Z undoes. Minimum ≤ midpoint ≤ maximum.")

          else
            Text.muted (t "Du kan se båndene, men ikke endre dem." "You can see the bands but not change them.")
        , Grid.view GridMsg attrs model.grid
        ]
