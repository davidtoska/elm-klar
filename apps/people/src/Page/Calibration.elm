module Page.Calibration exposing (Model, Msg, init, isDirty, update, view)

{-| Calibration of one department (screen 21): a grid of the people with the manager's
rating beside the final rating, the potential and a note; a bar chart of the rating
distribution against the guide and a nine-box that follow the typed cells before anything
is saved; one all-or-nothing save of every changed row. When someone else saved a row in the
meantime, the new values come into the grid and the cells both changed are marked.
-}

import Api
import Api.Calibration as Calibration exposing (Calibration, Row)
import Context exposing (Context, Out(..))
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.DataGrid as Grid
import Klar.Form.Layout as FormLayout
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import Ui.Calibration as Numbers
import Ui.SheetConflict as SheetConflict


type alias Model =
    { id : Int
    , data : Remote Calibration
    , grid : Grid.State Int
    , department : Select.State String
    , manager : Select.State String
    , clashes : List SheetConflict.Clash
    , dirty : Bool
    , saving : Bool
    , notice : Maybe ( Theme.Tone, String )
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Calibration)
    | Retry
    | GridMsg Grid.Msg
    | DepartmentMsg (Select.Msg String)
    | ManagerMsg (Select.Msg String)
    | Save
    | Saved (List Row) (KlarApi.Reply (List Row))
    | Discard
    | KeepMine
    | TakeTheirs
    | NoOp


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , data = Remote.Loading
      , grid = Grid.init "calibration-grid"
      , department = Select.init "calibration-department"
      , manager = Select.init "calibration-manager" |> Select.setValue (Just "all")
      , clashes = []
      , dirty = False
      , saving = False
      , notice = Nothing
      , keys = Context.keys ctx "calibrate"
      }
    , load ctx id Nothing
    )


load : Context -> Int -> Maybe Int -> Cmd Msg
load ctx id department =
    Api.get (Ui.lang ctx)
        ("/api/review-cycles/" ++ String.fromInt id ++ "/calibration" ++ (department |> Maybe.map (\d -> "?department=" ++ String.fromInt d) |> Maybe.withDefault ""))
        Calibration.decoder
        Got


isDirty : Model -> Bool
isDirty model =
    model.dirty



-- Grid


final : Grid.ColumnId
final =
    Grid.columnId "final"


potential : Grid.ColumnId
potential =
    Grid.columnId "potential"


rows : Model -> List Row
rows model =
    Remote.toMaybe model.data |> Maybe.map .rows |> Maybe.withDefault []


editable : Model -> Bool
editable model =
    Remote.toMaybe model.data |> Maybe.map .editable |> Maybe.withDefault False


levels : Context -> List (Select.Option String)
levels ctx =
    [ Select.option "low" (Ui.pick ctx "Lav" "Low")
    , Select.option "medium" (Ui.pick ctx "Middels" "Medium")
    , Select.option "high" (Ui.pick ctx "Høy" "High")
    ]


gridAttributes : Context -> Model -> List (Grid.Attribute Int Row Msg)
gridAttributes ctx model =
    let
        t =
            Ui.pick ctx

        locked =
            not (editable model)

        ratings =
            List.map (\n -> Select.option n (String.fromInt n)) [ 1, 2, 3, 4, 5 ]

        name =
            Grid.text (Grid.columnId "name") { header = t "Person" "Person", get = .name, set = \_ r -> r } |> Grid.readOnly |> Grid.pinned

        level =
            Grid.text (Grid.columnId "level") { header = t "Nivå" "Level", get = \r -> String.fromInt r.level, set = \_ r -> r } |> Grid.readOnly

        facts =
            [ Grid.computed (Grid.columnId "tenure") { header = t "Ansiennitet" "Tenure", get = \r -> tenure ctx r.tenureMonths }
            , Grid.text (Grid.columnId "manager") { header = t "Leder" "Manager", get = .managerName, set = \_ r -> r } |> Grid.readOnly
            , Grid.text (Grid.columnId "proposed") { header = t "Lederens forslag" "Manager's rating", get = \r -> rating r.proposed, set = \_ r -> r } |> Grid.readOnly
            ]

        finalRating =
            Grid.choice Ids.int
                final
                { header = t "Endelig vurdering" "Final rating"
                , options = ratings
                , get =
                    \r ->
                        if r.final == 0 then
                            Nothing

                        else
                            Just r.final
                , set = \v r -> { r | final = Maybe.withDefault 0 v }
                }
                |> Grid.required
                |> Grid.readOnlyWhen (\_ -> locked)

        potentialLevel =
            Grid.choice Ids.string
                potential
                { header = t "Potensial" "Potential"
                , options = levels ctx
                , get =
                    \r ->
                        if r.potential == "" then
                            Nothing

                        else
                            Just r.potential
                , set = \v r -> { r | potential = Maybe.withDefault "" v }
                }
                |> Grid.readOnlyWhen (\_ -> locked)

        note =
            Grid.text (Grid.columnId "note") { header = t "Notat" "Note", get = .note, set = \v r -> { r | note = v } }
                |> Grid.readOnlyWhen (\_ -> locked)
    in
    [ Grid.ariaLabel (t "Kalibrering" "Calibration")
    , Grid.settings ctx.settings
    , Grid.rowId Ids.int .employeeId
    , Grid.remote (Remote.map .rows model.data)
    , Grid.onRetry Retry
    , Grid.columns
        (if ctx.phone then
            -- nothing stays pinned there, so the name stands beside the cells to fill in
            [ Grid.width 100 name, Grid.width 84 finalRating, Grid.width 84 potentialLevel, Grid.width 90 note, level ] ++ facts

         else
            name :: level :: facts ++ [ finalRating, potentialLevel, note ]
        )
    ]


rating : Int -> String
rating n =
    if n == 0 then
        "-"

    else
        String.fromInt n


tenure : Context -> Int -> String
tenure ctx months =
    if months < 12 then
        String.fromInt months ++ Ui.pick ctx " mnd" " mo"

    else
        String.fromInt (months // 12) ++ Ui.pick ctx " år" " y"


{-| The rows with the typed values written in: what the charts count.
-}
effective : Context -> Model -> List Row
effective ctx model =
    let
        after =
            Grid.changes (gridAttributes ctx model) model.grid
                |> List.map (\c -> ( c.id, c.after ))
                |> Dict.fromList
    in
    List.map (\r -> Dict.get r.employeeId after |> Maybe.withDefault r) (rows model)


markDirty : Context -> Model -> Model
markDirty ctx model =
    { model | dirty = not (List.isEmpty (Grid.changes (gridAttributes ctx model) model.grid)) }



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            case result of
                Ok data ->
                    ( { model
                        | data = Remote.settle model.data result
                        , department = model.department |> Select.setValue (Just ("d" ++ String.fromInt data.department))
                        , manager = Select.setValue (Just "all") model.manager
                        , grid = Grid.revertAll model.grid
                        , clashes = []
                        , dirty = False
                      }
                    , Cmd.none
                    , []
                    )

                Err failure ->
                    ( { model | data = Remote.settle model.data result }, Cmd.none, ended failure )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load ctx model.id (Remote.toMaybe model.data |> Maybe.map .department), [] )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( markDirty ctx { model | grid = grid }, Cmd.map GridMsg cmd, [] )

        ManagerMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.manager
            in
            ( { model | manager = select }, Cmd.map ManagerMsg cmd, [] )

        DepartmentMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.department

                changed =
                    Select.value select /= Select.value model.department

                picked =
                    Select.value select |> Maybe.andThen (String.dropLeft 1 >> String.toInt)
            in
            case ( changed, picked ) of
                ( True, Just department ) ->
                    ( { model | department = select, data = Remote.refresh model.data, notice = Nothing }
                    , Cmd.batch [ Cmd.map DepartmentMsg cmd, load ctx model.id (Just department) ]
                    , []
                    )

                _ ->
                    ( { model | department = select }, Cmd.map DepartmentMsg cmd, [] )

        Discard ->
            -- the button is disabled now, so the focus goes to the grid
            ( { model | grid = Grid.revertAll model.grid, clashes = [], dirty = False, notice = Nothing }, Cmd.map GridMsg (Grid.focus model.grid), [] )

        KeepMine ->
            ( { model
                | grid = SheetConflict.keepMine .employeeId (rows model) (gridAttributes ctx model) model.clashes model.grid
                , clashes = []
                , notice = Just ( Theme.Warning, Ui.pick ctx "Verdiene dine er beholdt. Lagre for å erstatte de nye." "Your values are kept. Save to replace the new ones." )
              }
            , Klar.focus "calibration-said" NoOp
            , []
            )

        TakeTheirs ->
            ( markDirty ctx
                { model
                    | grid = SheetConflict.takeTheirs (gridAttributes ctx model) (SheetConflict.open (gridAttributes ctx model) model.grid model.clashes) model.grid
                    , clashes = []
                    , notice = Just ( Theme.Info, Ui.pick ctx "De nye verdiene står i arket." "The new values are in the sheet." )
                }
            , Klar.focus "calibration-said" NoOp
            , []
            )

        NoOp ->
            ( model, Cmd.none, [] )

        Save ->
            let
                sent =
                    Grid.changes (gridAttributes ctx model) model.grid |> List.map .after

                versionOf id =
                    List.filter (\r -> r.employeeId == id) (rows model) |> List.head |> Maybe.map .version |> Maybe.withDefault 0

                payload =
                    Calibration.bodyOf versionOf sent

                ( keys, cmd ) =
                    Api.write (Ui.lang ctx)
                        { method = "PUT", url = "/api/review-cycles/" ++ String.fromInt model.id ++ "/calibration", body = Just payload }
                        Calibration.savedDecoder
                        (Saved sent)
                        model.keys
            in
            if List.isEmpty sent || model.saving then
                ( model, Cmd.none, [] )

            else
                ( { model | saving = True, keys = keys, notice = Nothing }, cmd, [] )

        Saved sent reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                base =
                    { model | saving = False, keys = keys }
            in
            case result of
                Ok saved ->
                    let
                        byId =
                            saved |> List.map (\r -> ( r.employeeId, r )) |> Dict.fromList

                        replaced =
                            { base
                                | data = Remote.map (\d -> { d | rows = List.map (\r -> Dict.get r.employeeId byId |> Maybe.withDefault r) d.rows }) base.data
                            }

                        next =
                            { replaced | grid = Grid.accept (gridAttributes ctx replaced) replaced.grid }
                    in
                    ( markDirty ctx { next | notice = Just ( Theme.Success, savedText ctx (Numbers.savedAs (rows model) sent) (List.length saved) ) }
                    , Klar.focus "calibration-said" NoOp
                    , [ RefreshPages [ "review" ] ]
                    )

                Err failure ->
                    let
                        ( next, cmd ) =
                            case Remote.extension "current" Calibration.savedDecoder failure of
                                Just current ->
                                    conflicted ctx current base

                                Nothing ->
                                    rejectedBy ctx sent failure base
                    in
                    ( markDirty ctx next, cmd, ended failure )


{-| What was saved, by its name: ratings, notes alone, or rows when it was some of each.
-}
savedText : Context -> Numbers.Saved -> Int -> String
savedText ctx what n =
    case what of
        Numbers.Ratings ->
            Ui.count ctx n ( "vurdering lagret.", "vurderinger lagret." ) ( "rating saved.", "ratings saved." )

        Numbers.Notes ->
            Ui.count ctx n ( "notat lagret.", "notater lagret." ) ( "note saved.", "notes saved." )

        Numbers.Mixed ->
            Ui.count ctx n ( "rad lagret.", "rader lagret." ) ( "row saved.", "rows saved." )


{-| Where the focus goes when a save is refused: the first marked cell, else the message.
-}
refused : Context -> List { row : Row, column : Grid.ColumnId, problem : String } -> Model -> ( Model, Cmd Msg )
refused ctx cells model =
    case cells of
        first :: _ ->
            let
                ( grid, cmd ) =
                    Grid.focusCell (gridAttributes ctx model) first.row.employeeId first.column model.grid
            in
            ( { model | grid = grid }, Cmd.map GridMsg cmd )

        [] ->
            ( model, Klar.focus "calibration-said" NoOp )


{-| Rows somebody else saved first: their values come into the grid, what was typed stays, and
the cells both changed are marked.
-}
conflicted : Context -> List Row -> Model -> ( Model, Cmd Msg )
conflicted ctx current model =
    let
        fresh row =
            current |> List.filter (\r -> r.employeeId == row.employeeId) |> List.head |> Maybe.withDefault row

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
            ( marked, Klar.focus "calibration-said" NoOp )


sheetOf : Context -> SheetConflict.Sheet Row
sheetOf ctx =
    let
        level r =
            levels ctx |> List.filter (\o -> Select.optionValue o == r.potential) |> List.head |> Maybe.map Select.optionLabel |> Maybe.withDefault ""
    in
    { id = .employeeId
    , name = .name
    , columns =
        [ { id = final, label = Ui.pick ctx "Vurderingen" "The rating", text = .final >> String.fromInt }
        , { id = potential, label = Ui.pick ctx "Potensialet" "The potential", text = level }
        , { id = Grid.columnId "note", label = Ui.pick ctx "Notatet" "The note", text = .note }
        ]
    }


answers : Context -> Model -> List (Html Msg)
answers ctx model =
    if List.isEmpty (SheetConflict.open (gridAttributes ctx model) model.grid model.clashes) then
        []

    else
        [ SheetConflict.actions ctx { keep = KeepMine, take = TakeTheirs } ]


{-| A refused save: the cells the server found wrong get its message.
-}
rejectedBy : Context -> List Row -> Remote.Problem -> Model -> ( Model, Cmd Msg )
rejectedBy ctx sent failure model =
    let
        at i =
            List.head (List.drop i sent)

        cells =
            Dict.toList (KlarApi.fields failure)
                |> List.filterMap
                    (\( key, message ) ->
                        case String.split "." key of
                            [ "rows", n, field ] ->
                                Maybe.map3 (\i row column -> ( i, { row = row, column = column, problem = message } ))
                                    (String.toInt n)
                                    (String.toInt n |> Maybe.andThen at)
                                    (columnOf field)

                            _ ->
                                Nothing
                    )
                |> List.sortBy Tuple.first
                |> List.map Tuple.second
    in
    { model
        | grid = Grid.rejected (gridAttributes ctx model) cells model.grid
        , notice = Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure )
    }
        |> refused ctx cells


columnOf : String -> Maybe Grid.ColumnId
columnOf field =
    case field of
        "final" ->
            Just final

        "potential" ->
            Just potential

        "note" ->
            Just (Grid.columnId "note")

        _ ->
            Nothing


ended : Remote.Problem -> List Out
ended failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        title =
            Remote.toMaybe model.data |> Maybe.map .cycleName |> Maybe.withDefault (t "Kalibrering" "Calibration")
    in
    Layout.stack [ Layout.gap 6 ]
        ([ PageHeader.view
            [ PageHeader.title (t "Kalibrering: " "Calibration: " ++ title)
            , PageHeader.backLink { href = Route.href (Route.ReviewCycle model.id), label = t "Syklus" "Cycle" }
            ]
         , case model.notice of
            Just ( tone, text ) ->
                Ui.landing "calibration-said" [ Alert.view [ Alert.tone tone, Alert.id "calibration-notice", Alert.actions (answers ctx model), Alert.settings ctx.settings ] text ]

            Nothing ->
                Html.text ""
         ]
            ++ Ui.block ctx Retry "calibration" model.data (body ctx model)
        )


body : Context -> Model -> Calibration -> List (Html Msg)
body ctx model data =
    let
        t =
            Ui.pick ctx

        attrs =
            gridAttributes ctx model

        people =
            effective ctx model

        managerId =
            Select.value model.manager |> Maybe.andThen (String.dropLeft 1 >> String.toInt) |> Maybe.withDefault 0

        counts =
            Numbers.distribution (Numbers.onlyManager managerId people)

        managers =
            rows model
                |> List.filter (\r -> r.managerId /= 0)
                |> List.map (\r -> ( r.managerId, r.managerName ))
                |> Dict.fromList
                |> Dict.toList

        potentialRows =
            [ t "Høyt potensial" "High potential", t "Middels potensial" "Medium potential", t "Lavt potensial" "Low potential" ]
    in
    [ Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
        [ Select.view DepartmentMsg
            [ Select.label (t "Avdeling" "Department")
            , Select.options (List.map (\d -> Select.option ("d" ++ String.fromInt d.id) (d.name ++ " (" ++ String.fromInt d.count ++ ")")) data.departments)
            , Select.disabled (model.dirty || model.saving)
            , Select.settings ctx.settings
            ]
            model.department
        , Select.view ManagerMsg
            [ Select.label (t "Diagram etter leder" "Chart by manager")
            , Select.options (Select.option "all" (t "Alle" "Everyone") :: List.map (\( id, name ) -> Select.option ("m" ++ String.fromInt id) name) managers)
            , Select.settings ctx.settings
            ]
            model.manager
        , Layout.spacer
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] model.dirty
        , Button.view [ Button.secondary, Button.id "calibration-discard", Button.disabled (not model.dirty || model.saving), Button.onClick Discard, Button.settings ctx.settings ] (t "Forkast" "Discard")
        , Button.view
            [ Button.primary
            , Button.id "calibration-save"
            , Button.disabled (not (Grid.canSave attrs model.grid) || not model.dirty)
            , Button.loading model.saving
            , Button.onClick Save
            , Button.settings ctx.settings
            ]
            (t "Lagre endringer" "Save changes")
        ]
    , if data.editable then
        Text.muted (t "Pil og Enter flytter i rutenettet; Ctrl+D fyller nedover; Ctrl+Z angrer." "Arrows and Enter move in the grid; Ctrl+D fills down; Ctrl+Z undoes.")

      else
        Alert.view [ Alert.tone Theme.Neutral, Alert.id "calibration-locked", Alert.settings ctx.settings ]
            (t "Syklusen er ikke i kalibrering; vurderingene kan ikke endres." "The cycle is not in calibration; the ratings cannot be changed.")
    , Grid.view GridMsg attrs model.grid
    , Layout.grid [ Layout.columns 2, Layout.minColumn 320, Layout.gap 4 ]
        [ Card.view [ Card.title (t "Fordeling av endelig vurdering" "Distribution of final ratings"), Card.id "calibration-distribution" ]
            [ Chart.bar
                [ Chart.categories [ "1", "2", "3", "4", "5" ]
                , Chart.showTable
                , Chart.id "calibration-chart"
                , Chart.ariaLabel (t "Fordeling av endelig vurdering mot retningslinjen, i prosent" "Distribution of final ratings against the guide, in percent")
                , Chart.settings ctx.settings
                ]
                [ Chart.series (t "Retningslinje %" "Guide %") Numbers.guide
                , Chart.series (t "Nå %" "Now %") (Numbers.percentages counts)
                ]
            ]
        , Card.view [ Card.title (t "Ni-boks: vurdering mot potensial" "Nine-box: rating against potential"), Card.id "calibration-ninebox" ]
            [ Chart.heatmap
                [ Chart.valueLabels
                , Chart.id "calibration-nine"
                , Chart.ariaLabel (t "Antall personer etter vurdering og potensial" "People by rating and potential")
                , Chart.settings ctx.settings
                ]
                (Chart.grid
                    { rows = potentialRows
                    , columns = [ t "Vurdering 1-2" "Rating 1-2", t "Vurdering 3" "Rating 3", t "Vurdering 4-5" "Rating 4-5" ]
                    , cells = List.map (List.map (toFloat >> Just)) (Numbers.nineBox people)
                    }
                )
            ]
        ]
    ]
