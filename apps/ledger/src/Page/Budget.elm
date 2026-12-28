module Page.Budget exposing (Model, Msg, init, isDirty, update, view)

{-| The budget per account (screen 37, S24b): one page per fiscal year, two `Klar.Budget` sheets
(income and costs) with the columns Account, Q1 to Q4 and the calculated Year, the totals as a
`Stat` row, the two fill buttons and Save. Whoever lacks `account.manage` reads the sheets as
`Budget.readOnly`. A line the server refuses is listed by its number; a stale version is an `Alert`
with Reload. Unsaved typing feeds the application's `LeaveGuard` through `isDirty`.
-}

import Api
import Api.Budget as ApiBudget exposing (Budget, Line)
import Copy.Budget as B
import Dict
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Budget as Budget
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Ledger.Budget as Sheet
import Route
import Ui exposing (Effect(..))


type alias Model =
    { requested : Maybe Int
    , data : Remote Budget
    , income : Budget.State
    , costs : Budget.State
    , baseline : List (List String)
    , started : Bool
    , busy : Bool
    , sent : List String
    , refused : List String
    , conflict : Bool
    , saved : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Budget)
    | IncomeMsg Budget.Msg
    | CostsMsg Budget.Msg
    | YearChosen String
    | Fill String
    | Proposed (Result Remote.Problem Budget)
    | Save
    | Saved (KlarApi.Reply Budget)
    | Reload


init : String -> Maybe Int -> ( Model, Cmd Msg )
init seed requested =
    ( { requested = requested
      , data = Remote.NotAsked |> Remote.refresh
      , income = Budget.init "budget-income" Money.nok
      , costs = Budget.init "budget-costs" Money.nok
      , baseline = []
      , started = False
      , busy = False
      , sent = []
      , refused = []
      , conflict = False
      , saved = False
      , keys = KlarApi.keys (seed ++ "-budget")
      }
    , load requested
    )


load : Maybe Int -> Cmd Msg
load requested =
    Ui.get ("/api/budgets/" ++ (Maybe.map String.fromInt requested |> Maybe.withDefault "current")) ApiBudget.budgetDecoder Got


{-| Unsaved typing in either sheet.
-}
isDirty : Model -> Bool
isDirty model =
    Remote.toMaybe model.data /= Nothing && snapshotOf model /= model.baseline


snapshotOf : Model -> List (List String)
snapshotOf model =
    Sheet.snapshot (Budget.rows model.income ++ Budget.rows model.costs)


nameOf : Locale -> Line -> String
nameOf locale line =
    if Locale.toCode locale == "nb" && line.nameNb /= "" then
        line.nameNb

    else
        line.name


{-| Put lines into the two sheets, income and costs apart.
-}
fill : Settings -> List Line -> Model -> Model
fill settings lines model =
    let
        locale =
            Settings.locale settings

        sheet id lines_ =
            Budget.init id Money.nok
                |> Budget.setColumns (Sheet.columns (B.accountLabel locale))
                |> Budget.setFormula Sheet.formula
                |> Budget.setRows (Sheet.rowsOf locale (nameOf locale) lines_)
    in
    { model
        | income = sheet "budget-income" (List.filter (\l -> l.kind == "revenue") lines)
        , costs = sheet "budget-costs" (List.filter (\l -> l.kind /= "revenue") lines)
        , started = True
    }


loaded : Settings -> Budget -> Model -> Model
loaded settings budget model =
    let
        filled =
            fill settings budget.lines model
    in
    { filled
        | baseline = snapshotOf filled
        , started = budget.exists || not (List.isEmpty budget.lines)
        , refused = []
        , conflict = False
    }


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        Got result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result
            in
            case result of
                Ok budget ->
                    ( loaded settings budget { model | data = data, busy = False }, Cmd.none, effect )

                Err _ ->
                    ( { model | data = data }, Cmd.none, effect )

        Reload ->
            ( { model | data = Remote.refresh model.data, saved = False }, load (shownYear model), NoEffect )

        IncomeMsg inner ->
            let
                ( income, cmd ) =
                    Budget.update inner model.income
            in
            ( { model | income = income, saved = False }, Cmd.map IncomeMsg cmd, NoEffect )

        CostsMsg inner ->
            let
                ( costs, cmd ) =
                    Budget.update inner model.costs
            in
            ( { model | costs = costs, saved = False }, Cmd.map CostsMsg cmd, NoEffect )

        YearChosen text ->
            ( model, Cmd.none, GoTo ("/" ++ Route.toString (Route.Budget (String.toInt text))) )

        Fill basis ->
            ( { model | busy = True, refused = [], saved = False }
            , Ui.get ("/api/budgets/" ++ String.fromInt (Maybe.withDefault 0 (shownYear model)) ++ "/proposal?basis=" ++ basis) ApiBudget.budgetDecoder Proposed
            , NoEffect
            )

        Proposed (Ok budget) ->
            ( fill settings budget.lines { model | busy = False }, Cmd.none, NoEffect )

        Proposed (Err failure) ->
            ( { model | busy = False, refused = [ Api.explain (Settings.locale settings) failure ] }, Cmd.none, Ui.unauthorized failure )

        Save ->
            case ( model.data, Sheet.saveLines (Settings.locale settings) (Budget.rows model.income ++ Budget.rows model.costs) ) of
                ( Remote.Loaded budget, Ok lines ) ->
                    if model.busy then
                        ( model, Cmd.none, NoEffect )

                    else
                        let
                            ( keys, send ) =
                                Ui.write (Settings.locale settings)
                                    { method = "PUT"
                                    , url = "/api/budgets/" ++ String.fromInt budget.year
                                    , body = Just (ApiBudget.encodeSave budget.version lines)
                                    }
                                    ApiBudget.budgetDecoder
                                    Saved
                                    model.keys
                        in
                        ( { model | busy = True, keys = keys, sent = List.map Tuple.first lines, refused = [], conflict = False, saved = False }
                        , send
                        , NoEffect
                        )

                ( _, Err text ) ->
                    ( { model | refused = [ B.notAmount (Settings.locale settings) text ] }, Cmd.none, NoEffect )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Saved reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok budget ->
                    ( loaded settings budget { model | data = Remote.settle model.data (Ok budget), busy = False, keys = keys, saved = True }, Cmd.none, NoEffect )

                Err failure ->
                    ( { model | busy = False, keys = keys, conflict = Remote.kind failure == Remote.conflict, refused = refusedLines (Settings.locale settings) model.sent failure }
                    , Cmd.none
                    , Ui.unauthorized failure
                    )


shownYear : Model -> Maybe Int
shownYear model =
    case model.data of
        Remote.Loaded budget ->
            Just budget.year

        _ ->
            model.requested


{-| The lines the server refused (`lines.N.account`), by line number and account code, or else what it
said. A conflict has its own alert.
-}
refusedLines : Locale -> List String -> Remote.Problem -> List String
refusedLines locale sent failure =
    let
        lines =
            Dict.toList (KlarApi.fields failure)
                |> List.filterMap
                    (\( field, message ) ->
                        case String.split "." field of
                            [ "lines", n, "account" ] ->
                                String.toInt n
                                    |> Maybe.map (\i -> ( i, B.lineProblem locale (i + 1) (sent |> List.drop i |> List.head |> Maybe.withDefault "") message ))

                            _ ->
                                Nothing
                    )
                |> List.sortBy Tuple.first
                |> List.map Tuple.second
    in
    if Remote.kind failure == Remote.conflict then
        []

    else if List.isEmpty lines then
        [ Api.explain locale failure ]

    else
        lines



-- VIEW


total : Locale -> Budget.State -> Result Budget.Problem Money
total locale sheet =
    Budget.total locale sheet


{-| Why a sheet cannot be saved, with the account and the quarter: with fifty lines the row itself
can be far out of sight. A total that is too large belongs to no cell.
-}
sheetProblem : Locale -> String -> Budget.State -> Maybe String
sheetProblem locale name sheet =
    case ( Sheet.badCell locale (Budget.rows sheet), total locale sheet ) of
        ( Just cell, _ ) ->
            cell.problem
                |> Maybe.map (Money.problemText locale)
                |> Maybe.withDefault (B.emptyCell locale)
                |> B.cellProblem locale { sheet = name, line = cell.line, account = cell.account, quarter = cell.quarter }
                |> Just

        ( Nothing, Err problem ) ->
            Just (name ++ ": " ++ Budget.problemText locale problem)

        _ ->
            Nothing


firstJust : List (Maybe a) -> Maybe a
firstJust =
    List.filterMap identity >> List.head


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader settings { title = B.budget locale, subtitle = B.budgetIntro locale, back = Nothing, actions = [], badges = [] }
            :: RemoteView.view [ RemoteView.onRetry Reload, RemoteView.settings settings ]
                model.data
                (\budget -> body settings (Ui.roleOf permissions "account.manage") model budget)
        )


body : Settings -> Bool -> Model -> Budget -> List (Html Msg)
body settings canEdit model budget =
    let
        locale =
            Settings.locale settings

        years =
            [ budget.thisYear - 1, budget.thisYear, budget.thisYear + 1 ]

        yearControl =
            SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (B.yearLabel locale)
                , SegmentedControl.id "budget-year"
                , SegmentedControl.options (List.map (\y -> SegmentedControl.option (String.fromInt y) (String.fromInt y)) years)
                , SegmentedControl.selected (String.fromInt budget.year)
                , SegmentedControl.onChange YearChosen
                ]

        fillButtons =
            [ Button.view [ Button.settings settings, Button.id "budget-fill-actuals", Button.icon Icon.refresh, Button.loading model.busy, Button.onClick (Fill "actuals") ] (B.fillActuals locale)
            , Button.view [ Button.settings settings, Button.id "budget-copy-last", Button.icon Icon.copy, Button.loading model.busy, Button.onClick (Fill "budget") ] (B.copyLast locale)
            ]

        problem =
            firstJust [ sheetProblem locale (B.income locale) model.income, sheetProblem locale (B.costs locale) model.costs ]

        saveButton =
            Button.view
                ([ Button.settings settings, Button.id "budget-save", Button.primary, Button.icon Icon.check, Button.loading model.busy ]
                    ++ (if problem /= Nothing then
                            [ Button.ariaDisabled True ]

                        else
                            [ Button.onClick Save ]
                       )
                )
                (B.save locale)
    in
    if not model.started then
        [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ] [ yearControl ]
        , EmptyState.view
            ([ EmptyState.title (B.emptyTitle locale budget.year)
             , EmptyState.description (B.emptyBody locale)
             , EmptyState.settings settings
             ]
                ++ (if canEdit then
                        [ EmptyState.actions fillButtons ]

                    else
                        []
                   )
            )
        ]

    else
        [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            (yearControl
                :: (if canEdit then
                        fillButtons ++ [ saveButton ]

                    else
                        []
                   )
            )
        , if canEdit then
            case problem of
                Just text ->
                    Text.caption text

                Nothing ->
                    Html.text ""

          else
            Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (B.readOnlyNote locale)
        , alerts settings model
        , stats settings model
        , sheetView settings (not canEdit) "budget-sheet-income" (B.income locale) model.income IncomeMsg
        , sheetView settings (not canEdit) "budget-sheet-costs" (B.costs locale) model.costs CostsMsg
        ]


alerts : Settings -> Model -> Html Msg
alerts settings model =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 2 ]
        [ if model.conflict then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.settings settings
                , Alert.id "budget-conflict"
                , Alert.actions [ Button.view [ Button.settings settings, Button.id "budget-reload", Button.onClick Reload ] (B.reload locale) ]
                ]
                (B.conflict locale)

          else
            Html.text ""
        , if List.isEmpty model.refused then
            Html.text ""

          else
            Alert.viewWith [ Alert.tone Theme.Danger, Alert.settings settings, Alert.id "budget-refused", Alert.title (B.problems locale) ]
                [ Html.ul [] (List.map (\line -> Html.li [] [ Html.text line ]) model.refused) ]
        , if model.saved then
            Alert.view [ Alert.tone Theme.Success, Alert.settings settings, Alert.id "budget-saved" ] (B.budgetSaved locale)

          else
            Html.text ""
        ]


stats : Settings -> Model -> Html Msg
stats settings model =
    let
        locale =
            Settings.locale settings

        income =
            total locale model.income

        costs =
            total locale model.costs

        tile id label value =
            Stat.view
                (case value of
                    Just money ->
                        [ Stat.label label, Stat.id id, Stat.money money, Stat.settings settings ]

                    Nothing ->
                        [ Stat.label label, Stat.id id, Stat.value "-", Stat.settings settings ]
                )

        difference =
            case ( income, costs ) of
                ( Ok i, Ok c ) ->
                    Money.subtract i c |> Result.toMaybe

                _ ->
                    Nothing
    in
    Stat.row
        [ tile "budget-income-total" (B.income locale) (Result.toMaybe income)
        , tile "budget-costs-total" (B.costs locale) (Result.toMaybe costs)
        , tile "budget-result-total" (B.result locale) difference
        ]


sheetView : Settings -> Bool -> String -> String -> Budget.State -> (Budget.Msg -> Msg) -> Html Msg
sheetView settings readOnly id title state toMsg =
    Html.div [ Attributes.id id ]
        [ Budget.view toMsg
            [ Budget.title title
            , Budget.settings settings
            , Budget.readOnly readOnly
            ]
            state
        ]
