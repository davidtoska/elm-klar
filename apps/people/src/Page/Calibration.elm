module Page.Calibration exposing (Model, Msg, init, isDirty, update, view)

{-| Calibration of one department (screen 21): a grid of the people with the manager's
rating beside the final rating, the potential and a note; a bar chart of the rating
distribution against the guide and a nine-box that follow the typed cells before anything
is saved; one all-or-nothing save of every changed row. A row someone else changed in the
meantime comes back marked in the grid with the other value; the other rows stay unsaved.
-}

import Api exposing (Failure)
import Api.Calibration as Calibration exposing (Calibration, Row)
import Context exposing (Context, Out(..))
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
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


type alias Model =
    { id : Int
    , data : Remote Calibration
    , grid : Grid.State Int
    , department : Select.State String
    , manager : Select.State String
    , versions : Dict Int Int
    , dirty : Bool
    , saving : Bool
    , notice : Maybe ( Theme.Tone, String )
    , writes : Api.Writes
    }


type Msg
    = Got (Result Failure Calibration)
    | Retry
    | GridMsg Grid.Msg
    | DepartmentMsg (Select.Msg String)
    | ManagerMsg (Select.Msg String)
    | Save
    | Saved (List Row) (Result Failure (List Row))
    | Discard
    | NoOp


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , data = Remote.Loading
      , grid = Grid.init "calibration-grid"
      , department = Select.init "calibration-department"
      , manager = Select.init "calibration-manager" |> Select.setValue (Just "all")
      , versions = Dict.empty
      , dirty = False
      , saving = False
      , notice = Nothing
      , writes = Api.noWrites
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


gridAttributes : Context -> Model -> List (Grid.Attribute Int Row Msg)
gridAttributes ctx model =
    let
        t =
            Ui.pick ctx

        locked =
            not (editable model)

        ratings =
            List.map (\n -> Select.option n (String.fromInt n)) [ 1, 2, 3, 4, 5 ]

        levels =
            [ Select.option "low" (t "Lav" "Low")
            , Select.option "medium" (t "Middels" "Medium")
            , Select.option "high" (t "Høy" "High")
            ]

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
                , options = levels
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
                        | data = Ui.settle model.data result
                        , department = model.department |> Select.setValue (Just ("d" ++ String.fromInt data.department))
                        , manager = Select.setValue (Just "all") model.manager
                        , grid = Grid.revertAll model.grid
                        , versions = Dict.empty
                        , dirty = False
                      }
                    , Cmd.none
                    , []
                    )

                Err failure ->
                    ( { model | data = Ui.settle model.data result }, Cmd.none, ended failure )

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
            ( { model | grid = Grid.revertAll model.grid, versions = Dict.empty, dirty = False, notice = Nothing }, Cmd.map GridMsg (Grid.focus model.grid), [] )

        NoOp ->
            ( model, Cmd.none, [] )

        Save ->
            let
                sent =
                    Grid.changes (gridAttributes ctx model) model.grid |> List.map .after

                versionOf id =
                    case Dict.get id model.versions of
                        Just v ->
                            v

                        Nothing ->
                            List.filter (\r -> r.employeeId == id) (rows model) |> List.head |> Maybe.map .version |> Maybe.withDefault 0

                payload =
                    Calibration.bodyOf versionOf sent

                ( key, writes ) =
                    Api.keyFor ctx.keySeed "calibrate" payload model.writes
            in
            if List.isEmpty sent || model.saving then
                ( model, Cmd.none, [] )

            else
                ( { model | saving = True, writes = writes, notice = Nothing }
                , Api.send (Ui.lang ctx) "PUT" ("/api/review-cycles/" ++ String.fromInt model.id ++ "/calibration") key payload Calibration.savedDecoder (Saved sent)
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
                            saved |> List.map (\r -> ( r.employeeId, r )) |> Dict.fromList

                        replaced =
                            { base
                                | data = Remote.map (\d -> { d | rows = List.map (\r -> Dict.get r.employeeId byId |> Maybe.withDefault r) d.rows }) base.data
                                , versions = Dict.filter (\id _ -> not (Dict.member id byId)) base.versions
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


{-| A refused save: the stale rows (409) get the other value as the problem of their final
cell and the version they have now; the cells the server found wrong (422) their message.
-}
rejectedBy : Context -> List Row -> Failure -> Model -> ( Model, Cmd Msg )
rejectedBy ctx sent failure model =
    let
        at i =
            List.head (List.drop i sent)

        stale =
            Calibration.conflictVersions failure

        cells =
            if failure.status == 409 then
                List.filterMap (\( i, message, _ ) -> at i |> Maybe.map (\row -> { row = row, column = final, problem = message })) stale

            else
                Dict.toList failure.fields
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

        versions =
            List.foldl (\( i, _, v ) acc -> at i |> Maybe.map (\r -> Dict.insert r.employeeId v acc) |> Maybe.withDefault acc) model.versions stale

        text =
            if failure.status == 409 && failure.code == "conflict" then
                Ui.pick ctx "Noen rader er endret av andre og er markert. Ingenting ble lagret; de andre endringene er beholdt." "Some rows were changed by someone else and are marked. Nothing was saved; your other changes are kept."

            else
                failure.message
    in
    { model
        | grid = Grid.rejected (gridAttributes ctx model) cells model.grid
        , versions = versions
        , notice = Just ( Theme.Danger, text )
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
                Ui.landing "calibration-said" [ Alert.view [ Alert.tone tone, Alert.id "calibration-notice", Alert.settings ctx.settings ] text ]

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
