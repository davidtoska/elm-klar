module Page.Import exposing
    ( Model
    , Msg
    , init
    , isDirty
    , update
    , view
    )

{-| Import of issues from a CSV file (screen 33), for leads and administrators. Four steps: the project and
the file; which column fills which field; every row in a grid, corrected there or removed; the result. The
server reads the file, keeps it while the person reviews it, and writes all rows or none.
-}

import Api exposing (Failure)
import Api.Import as Wire exposing (Done, Preview, Row)
import Context exposing (Context, Out(..))
import Copy
import Copy.Failure
import Copy.Import as T
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.DataGrid as Grid
import Klar.EmptyState as EmptyState
import Klar.FileDrop as FileDrop
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Import.Grid as Review
import Route


type Step
    = ChooseFile
    | Columns
    | Rows
    | Finished Done


type alias Model =
    { step : Step
    , projects : Remote (List Api.Project)
    , project : Select.State String
    , drop : FileDrop.State
    , preview : Maybe Preview
    , choices : Dict String (Select.State Int)
    , rows : List Row
    , grid : Grid.State Int
    , onlyProblems : Bool
    , triage : Bool
    , submitted : Bool
    , busy : Bool
    , problem : Maybe String
    , keys : Api.KeyBook
    }


type Msg
    = GotProjects (Result Failure (List Api.Project))
    | ReloadProjects
    | ProjectMsg (Select.Msg String)
    | DropMsg FileDrop.Msg
    | ReadFile
    | GotPreview (Result Failure Preview)
    | ChoiceMsg String (Select.Msg Int)
    | ToReview
    | Remapped (Result Failure Preview)
    | GoTo Int
    | GridMsg Grid.Msg
    | RemoveRow Int
    | OnlyProblems Bool
    | Triage Bool
    | FirstProblem
    | Run
    | Ran (Result Failure Done)
    | Again
    | NoOp


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { step = ChooseFile
      , projects = Remote.Loading
      , project = Select.init "import-project" |> Select.setValue ctx.currentProject
      , drop = FileDrop.init "import-file"
      , preview = Nothing
      , choices = Dict.empty
      , rows = []
      , grid = Grid.init "import-grid"
      , onlyProblems = False
      , triage = False
      , submitted = False
      , busy = False
      , problem = Nothing
      , keys = Api.newKeyBook ctx.keySeed
      }
    , loadProjects
    )


loadProjects : Cmd Msg
loadProjects =
    Api.get "projects" Api.projectsDecoder GotProjects


{-| Whether leaving would lose corrections: a changed cell or a removed row of an import not yet made.
-}
isDirty : Context -> Model -> Bool
isDirty ctx model =
    case ( model.step, model.preview ) of
        ( Finished _, _ ) ->
            False

        ( _, Just preview ) ->
            List.length model.rows < List.length preview.rows || not (List.isEmpty (Review.changes ctx preview model.rows model.grid))

        _ ->
            False


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotProjects result ->
            ( { model | projects = Remote.settle model.projects (Result.mapError Api.failureProblem result) }, Cmd.none, expired result )

        ReloadProjects ->
            ( { model | projects = Remote.refresh model.projects }, loadProjects, [] )

        ProjectMsg inner ->
            Select.update inner model.project |> (\( project, cmd ) -> ( { model | project = project, problem = Nothing }, Cmd.map ProjectMsg cmd, [] ))

        DropMsg inner ->
            FileDrop.update inner model.drop |> (\( drop, cmd ) -> ( { model | drop = drop, problem = Nothing }, Cmd.map DropMsg cmd, [] ))

        ReadFile ->
            readFile { model | submitted = True, problem = Nothing }
                |> focusing
                    [ ( Select.value model.project == Nothing, "import-project" )
                    , ( List.isEmpty (FileDrop.chosen model.drop), "import-file" )
                    ]

        GotPreview (Ok preview) ->
            ( { model
                | busy = False
                , preview = Just preview
                , choices = choicesOf preview
                , rows = preview.rows
                , grid = Review.begin ctx preview
                , onlyProblems = False
                , step = Columns
                , submitted = False
                , keys = Api.keyDone model.keys
              }
            , Klar.focus "import-map-title" NoOp
            , []
            )

        GotPreview (Err failure) ->
            failed ctx failure model

        ChoiceMsg field inner ->
            case Dict.get field model.choices of
                Just state ->
                    Select.update inner state |> (\( choice, cmd ) -> ( { model | choices = Dict.insert field choice model.choices, problem = Nothing }, Cmd.map (ChoiceMsg field) cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        ToReview ->
            toReview { model | submitted = True, problem = Nothing }
                |> focusing [ ( not (Dict.member "title" (mappingOf model)), "import-map-title" ) ]

        Remapped (Ok preview) ->
            ( { model | busy = False, preview = Just preview, rows = preview.rows, grid = Review.begin ctx preview, onlyProblems = False, step = Rows, submitted = False, keys = Api.keyDone model.keys }
            , Klar.focus "import-run" NoOp
            , []
            )

        Remapped (Err failure) ->
            failed ctx failure model

        GoTo index ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                ( { model
                    | problem = Nothing
                    , submitted = False
                    , step =
                        if index == 0 then
                            ChooseFile

                        else
                            Columns
                  }
                , Cmd.none
                , []
                )

        GridMsg inner ->
            Grid.update inner model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, [] ))

        RemoveRow line ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                ( { model | rows = List.filter (\row -> row.line /= line) model.rows }
                , Cmd.map GridMsg (Grid.focusAfterRemoval Ids.int model.grid (List.map .line (shownRows model)) line)
                , []
                )

        OnlyProblems on ->
            ( { model | onlyProblems = on }, Cmd.none, [] )

        Triage on ->
            ( { model | triage = on }, Cmd.none, [] )

        FirstProblem ->
            firstProblem ctx model

        Run ->
            run ctx { model | problem = Nothing }

        Ran (Ok done) ->
            ( { model | busy = False, step = Finished done, preview = Nothing, rows = [], drop = FileDrop.clear model.drop, keys = Api.keyDone model.keys }
            , Klar.focus "import-done-show" NoOp
            , []
            )

        Ran (Err failure) ->
            if failure.status == 422 then
                case model.preview of
                    Just preview ->
                        let
                            ( grid, rest ) =
                                Review.reject ctx preview model.rows failure.fields model.grid
                        in
                        ( { model
                            | busy = False
                            , grid = grid
                            , keys = Api.keyDone model.keys
                            , problem = Just (String.join " " (T.kept (Settings.locale ctx.settings) :: rest))
                          }
                        , Cmd.none
                        , []
                        )

                    Nothing ->
                        failed ctx failure model

            else
                failed ctx failure model

        Again ->
            ( { model | step = ChooseFile, submitted = False, triage = False, problem = Nothing }, Klar.focus "import-file" NoOp, [] )

        NoOp ->
            ( model, Cmd.none, [] )


expired : Result Failure a -> List Out
expired result =
    case result of
        Err failure ->
            if failure.status == 401 then
                [ SessionEnded ]

            else
                []

        Ok _ ->
            []


{-| A refusal is an answer, so the next try is a new write; a lost connection keeps the key.
-}
failed : Context -> Failure -> Model -> ( Model, Cmd Msg, List Out )
failed ctx failure model =
    ( { model
        | busy = False
        , problem =
            Just
                (case Dict.values failure.fields of
                    [] ->
                        Copy.Failure.message (Settings.locale ctx.settings) failure

                    texts ->
                        String.join " " texts
                )
        , keys =
            if failure.status == 0 then
                model.keys

            else
                Api.keyDone model.keys
      }
    , Cmd.none
    , expired (Err failure)
    )


{-| The first field that is missing takes the focus.
-}
focusing : List ( Bool, String ) -> ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
focusing fields ( model, cmd, outs ) =
    case List.filter Tuple.first fields of
        ( _, id ) :: _ ->
            ( model, Cmd.batch [ cmd, Klar.focus id NoOp ], outs )

        [] ->
            ( model, cmd, outs )


readFile : Model -> ( Model, Cmd Msg, List Out )
readFile model =
    case ( Select.value model.project, FileDrop.chosen model.drop, model.busy ) of
        ( Just project, { info, file } :: _, False ) ->
            let
                -- The file itself is not in the key's book: its name and size stand for it, and another file chosen
                -- under the same name is another body to the server, which then refuses the old key.
                ( key, keys ) =
                    Api.keyFor (E.list E.string [ "file", project, info.name, String.fromInt info.size ]) model.keys
            in
            ( { model | busy = True, keys = keys }
            , Api.upload { path = "imports/preview?project=" ++ project, file = file, key = key, tracker = "import-file" } Wire.previewDecoder GotPreview
            , []
            )

        _ ->
            ( model, Cmd.none, [] )


choicesOf : Preview -> Dict String (Select.State Int)
choicesOf preview =
    Wire.fields
        |> List.map (\field -> ( field, Select.init ("import-map-" ++ field) |> Select.setValue (Dict.get field preview.mapping) ))
        |> Dict.fromList


mappingOf : Model -> Dict String Int
mappingOf model =
    Dict.toList model.choices |> List.filterMap (\( field, state ) -> Select.value state |> Maybe.map (Tuple.pair field)) |> Dict.fromList


{-| An unchanged mapping goes straight to the rows, with the corrections made there; another one reads the
file again.
-}
toReview : Model -> ( Model, Cmd Msg, List Out )
toReview model =
    case model.preview of
        Just preview ->
            let
                mapping =
                    mappingOf model

                body =
                    Wire.mappingBody mapping

                ( key, keys ) =
                    Api.keyFor body model.keys
            in
            if model.busy || not (Dict.member "title" mapping) then
                ( model, Cmd.none, [] )

            else if mapping == preview.mapping then
                ( { model | step = Rows, submitted = False }, Klar.focus "import-run" NoOp, [] )

            else
                ( { model | busy = True, keys = keys }
                , Api.send { method = "PUT", path = "imports/" ++ String.fromInt preview.id ++ "/mapping", body = Just body, key = Just key } Wire.previewDecoder Remapped
                , []
                )

        Nothing ->
            ( { model | step = ChooseFile }, Cmd.none, [] )


run : Context -> Model -> ( Model, Cmd Msg, List Out )
run ctx model =
    case ( model.preview, model.busy ) of
        ( Just preview, False ) ->
            if not (Grid.canSave (Review.attributes ctx preview model.rows) model.grid) then
                firstProblem ctx model

            else
                let
                    left =
                        List.map .line model.rows

                    body =
                        Wire.runBody
                            { id = preview.id
                            , triage = model.triage
                            , skip = List.map .line preview.rows |> List.filter (\line -> not (List.member line left))
                            , rows = Review.changes ctx preview model.rows model.grid
                            }

                    ( key, keys ) =
                        Api.keyFor body model.keys
                in
                ( { model | busy = True, keys = keys }
                , Api.send { method = "POST", path = "imports", body = Just body, key = Just key } Wire.doneDecoder Ran
                , []
                )

        _ ->
            ( model, Cmd.none, [] )


{-| Moves the focus to the first cell that stops the import; the rows are all shown if the cell is not among them.
-}
firstProblem : Context -> Model -> ( Model, Cmd Msg, List Out )
firstProblem ctx model =
    case ( model.preview, problemsOf ctx model ) of
        ( Just preview, first :: _ ) ->
            let
                shown =
                    if List.any (\row -> row.line == first.id) (shownRows model) then
                        model

                    else
                        { model | onlyProblems = False }

                ( grid, cmd ) =
                    Grid.focusCell (Review.attributes ctx preview (shownRows shown)) first.id first.column shown.grid
            in
            ( { shown | grid = grid }, Cmd.map GridMsg cmd, [] )

        _ ->
            ( model, Cmd.none, [] )


problemsOf : Context -> Model -> List (Grid.Problem Int)
problemsOf ctx model =
    case model.preview of
        Just preview ->
            Grid.problems (Review.attributes ctx preview model.rows) model.grid

        Nothing ->
            []


shownRows : Model -> List Row
shownRows model =
    if model.onlyProblems then
        List.filter (\row -> not (Dict.isEmpty row.problems)) model.rows

    else
        model.rows



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        current =
            case model.step of
                ChooseFile ->
                    0

                Columns ->
                    1

                Rows ->
                    2

                Finished _ ->
                    3
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (T.title l), PageHeader.subtitle (T.hint l) ]
        , Stepper.view
            ([ Stepper.current current, Stepper.ariaLabel (T.steps l), Stepper.settings ctx.settings ]
                ++ (case model.step of
                        Finished _ ->
                            []

                        _ ->
                            [ Stepper.onSelect GoTo ]
                   )
            )
            (List.map Stepper.step [ T.stepFile l, T.stepColumns l, T.stepReview l, T.stepDone l ])
        , case model.problem of
            Just text ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "import-problem", Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
        , case ( model.step, model.preview ) of
            ( Finished done, _ ) ->
                doneView ctx model done

            ( Columns, Just preview ) ->
                columnsView ctx model preview

            ( Rows, Just preview ) ->
                rowsView ctx model preview

            _ ->
                fileView ctx model
        ]


fileView : Context -> Model -> Html Msg
fileView ctx model =
    let
        l =
            Settings.locale ctx.settings

        missing absent text =
            if model.submitted && absent then
                Just text

            else
                Nothing
    in
    Card.view []
        [ Layout.stack [ Layout.gap 4 ]
            [ Select.view ProjectMsg
                [ Select.label (T.project l)
                , Select.required
                , Select.placeholder (T.noProjects l)
                , Select.remote (Remote.map (List.filter (not << .archived) >> List.map (\p -> Select.option p.key (p.key ++ " " ++ p.name))) model.projects)
                , Select.onRetry ReloadProjects
                , Select.errorMaybe (missing (Select.value model.project == Nothing) (T.projectMissing l))
                , Select.settings ctx.settings
                ]
                model.project
            , FileDrop.view DropMsg
                [ FileDrop.label (T.file l)
                , FileDrop.required
                , FileDrop.hint (T.fileHint l)
                , FileDrop.accept [ ".csv", "text/csv" ]
                , FileDrop.maxSize 1000000
                , FileDrop.maxFiles 1
                , FileDrop.errorMaybe (missing (List.isEmpty (FileDrop.values model.drop) && not (FileDrop.hasProblems model.drop)) (T.fileMissing l))
                , FileDrop.settings ctx.settings
                ]
                model.drop
            , Layout.row []
                [ Button.view [ Button.primary, Button.id "import-read", Button.loading model.busy, Button.onClick ReadFile, Button.settings ctx.settings ] (T.continue l) ]
            ]
        ]


columnsView : Context -> Model -> Preview -> Html Msg
columnsView ctx model preview =
    let
        l =
            Settings.locale ctx.settings

        options =
            List.indexedMap
                (\index column ->
                    Select.option index
                        (if column.name == "" then
                            String.fromInt (index + 1)

                         else
                            column.name
                        )
                )
                preview.columns

        sample state =
            Select.value state
                |> Maybe.andThen (\index -> List.drop index preview.columns |> List.head)
                |> Maybe.map .sample
                |> Maybe.withDefault ""

        choice field state =
            Select.view (ChoiceMsg field)
                ([ Select.label (T.field l field)
                 , Select.options options
                 , Select.settings ctx.settings
                 ]
                    ++ (if sample state == "" then
                            []

                        else
                            [ Select.hint (T.example l (sample state)) ]
                       )
                    ++ (if field == "title" then
                            [ Select.required
                            , Select.placeholder (T.chooseColumn l)
                            , Select.errorMaybe
                                (if model.submitted && Select.value state == Nothing then
                                    Just (T.titleMissing l)

                                 else
                                    Nothing
                                )
                            ]

                        else
                            [ Select.clearable, Select.placeholder (T.notImported l) ]
                       )
                )
                state
    in
    Card.view []
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.paragraph (T.columnsHint l preview.fileName)
            , Layout.grid [ Layout.minColumn 260, Layout.gap 4 ]
                (List.filterMap (\field -> Dict.get field model.choices |> Maybe.map (choice field)) Wire.fields)
            , Layout.row []
                [ Button.view [ Button.primary, Button.id "import-to-review", Button.loading model.busy, Button.onClick ToReview, Button.settings ctx.settings ] (T.continue l) ]
            ]
        ]


rowsView : Context -> Model -> Preview -> Html Msg
rowsView ctx model preview =
    let
        l =
            Settings.locale ctx.settings

        problems =
            problemsOf ctx model

        same =
            List.length (List.filter (\row -> row.sameAs /= "") model.rows)

        had =
            List.length (List.filter (\row -> not (Dict.isEmpty row.problems)) model.rows)

        shown =
            shownRows model
    in
    if List.isEmpty model.rows then
        EmptyState.view
            [ EmptyState.title (T.noRows l)
            , EmptyState.description (T.noRowsHint l)
            , EmptyState.actions [ Button.view [ Button.id "import-restart", Button.onClick (GoTo 0), Button.settings ctx.settings ] (T.another l) ]
            , EmptyState.settings ctx.settings
            ]

    else
        Layout.stack [ Layout.gap 4 ]
            [ Text.paragraph (T.ready l { file = preview.fileName, project = preview.projectKey, rows = List.length model.rows })
            , if List.isEmpty problems then
                Html.text ""

              else
                Alert.viewWith
                    [ Alert.tone Theme.Warning
                    , Alert.polite
                    , Alert.id "import-cells"
                    , Alert.title (T.needsAttention l (List.length problems))
                    , Alert.actions [ Button.view [ Button.id "import-first", Button.small, Button.onClick FirstProblem, Button.settings ctx.settings ] (T.problemsTitle l) ]
                    , Alert.settings ctx.settings
                    ]
                    (problemList ctx problems)
            , if same > 0 then
                Alert.view [ Alert.tone Theme.Info, Alert.id "import-same", Alert.settings ctx.settings ] (T.sameTitles l same)

              else
                Html.text ""
            , if had > 0 && List.length model.rows > 10 then
                Checkbox.view [ Checkbox.id "import-only", Checkbox.label (T.onlyProblems l had), Checkbox.checked model.onlyProblems, Checkbox.onCheck OnlyProblems ]

              else
                Html.text ""
            , Grid.view GridMsg (Grid.onRemove RemoveRow :: Review.attributes ctx preview shown) model.grid
            , Checkbox.view [ Checkbox.id "import-triage", Checkbox.label (T.triage l), Checkbox.hint (T.triageHint l), Checkbox.checked model.triage, Checkbox.onCheck Triage ]
            , Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Button.view [ Button.primary, Button.id "import-run", Button.loading model.busy, Button.onClick Run, Button.settings ctx.settings ] (T.importRows l (List.length model.rows)) ]
            ]


{-| What is wrong, cell by cell; past five the grid shows the rest.
-}
problemList : Context -> List (Grid.Problem Int) -> List (Html Msg)
problemList ctx problems =
    let
        l =
            Settings.locale ctx.settings

        one problem =
            Text.paragraph (T.line l ++ " " ++ String.fromInt problem.id ++ ", " ++ T.field l (Grid.columnName problem.column) ++ ": " ++ problem.problem)
    in
    List.map one (List.take 5 problems)
        ++ (if List.length problems > 5 then
                [ Text.paragraph (T.moreProblems l (List.length problems - 5)) ]

            else
                []
           )


doneView : Context -> Model -> Done -> Html Msg
doneView ctx model done =
    let
        l =
            Settings.locale ctx.settings

        text =
            T.done l { created = done.created, first = done.firstKey, last = done.lastKey, project = done.projectKey }

        ( target, label ) =
            if model.triage then
                ( Route.href (Route.WorkspaceRoute Route.WorkspaceTriage), T.showTriage l )

            else
                ( Route.issuesWhere [ ( "project", done.projectKey ) ], T.showIssues l )
    in
    Layout.stack [ Layout.gap 4 ]
        [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "import-done", Alert.settings ctx.settings ]
            (if model.triage then
                text ++ " " ++ T.doneTriage l

             else
                text
            )
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ Button.view [ Button.primary, Button.id "import-done-show", Button.href (Link.internal target), Button.settings ctx.settings ] label
            , Button.view [ Button.id "import-again", Button.onClick Again, Button.settings ctx.settings ] (T.another l)
            ]
        ]
