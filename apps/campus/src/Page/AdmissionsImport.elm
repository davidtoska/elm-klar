module Page.AdmissionsImport exposing (Model, Msg, init, isDirty, update, view)

{-| Screen 39, `/admissions/import` (S33): applicants from a CSV file. The browser reads the file as text and
the server reads the rows, so a cell is judged by the rules of an application. What is wrong is shown in the
cell, corrected in the grid and sent back with "Check again"; the import is all or nothing, and open only
when the last check found nothing and nothing is typed since.
-}

import Api
import Api.Admissions as Data exposing (Intakes)
import Context exposing (Context)
import Dict
import File
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.EmptyState as EmptyState
import Klar.FileDrop as FileDrop
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Plural
import Route
import Set
import Task
import Ui exposing (Effect(..))


type alias Row =
    { line : Int, cells : Dict.Dict String String, problems : List ( String, String ) }


type alias Model =
    { intakes : Remote Intakes
    , year : Select.State Int
    , file : FileDrop.State
    , rows : Maybe (List Row)
    , grid : Grid.State Int
    , wrong : Int
    , busy : Bool
    , problem : Maybe String
    , created : Maybe Int
    , keys : KlarApi.Keys
    }


type Msg
    = GotIntakes (Result Remote.Problem Intakes)
    | Reload
    | YearMsg (Select.Msg Int)
    | FileMsg FileDrop.Msg
    | Read
    | GotText String
    | Checked (Result Remote.Problem ( List Row, Int ))
    | GridMsg Grid.Msg
    | Remove Int
    | Again
    | Import
    | Imported (KlarApi.Reply Int)
    | StartOver
    | Focused


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { intakes = Remote.Loading
      , year = Select.init "import-year"
      , file = FileDrop.init "import-file"
      , rows = Nothing
      , grid = Grid.init "import-grid"
      , wrong = 0
      , busy = False
      , problem = Nothing
      , created = Nothing
      , keys = KlarApi.keys nonce
      }
    , readIntakes context
    )


readIntakes : Context -> Cmd Msg
readIntakes context =
    Ui.get context.settings "/api/intakes" Data.intakesDecoder GotIntakes


{-| Rows that are read and not imported: leaving loses the corrections.
-}
isDirty : Model -> Bool
isDirty model =
    model.rows /= Nothing


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| The names of the server's columns, with the headings of the grid.
-}
fields : List ( String, String, String )
fields =
    [ ( "firstName", "Fornavn", "First name" )
    , ( "lastName", "Etternavn", "Last name" )
    , ( "dateOfBirth", "Fødselsdato", "Date of birth" )
    , ( "yearLevel", "Trinn", "Year" )
    , ( "currentSchool", "Nåværende skole", "Current school" )
    , ( "guardianName", "Foresatt", "Guardian" )
    , ( "guardianEmail", "E-post", "Email" )
    , ( "guardianPhone", "Telefon", "Phone" )
    , ( "source", "Kilde", "Source" )
    ]


attributes : Context -> List Row -> List (Grid.Attribute Int Row Msg)
attributes context rows =
    let
        locale =
            Settings.locale context.settings

        column ( name, nb, en ) =
            Grid.text (Grid.columnId name)
                { header = text locale nb en
                , get = .cells >> Dict.get name >> Maybe.withDefault ""
                , set = \value row -> { row | cells = Dict.insert name value row.cells }
                }
                |> (if name == "firstName" then
                        Grid.pinned

                    else
                        identity
                   )

        line =
            Grid.computed (Grid.columnId "line") { header = text locale "Linje" "Line", get = .line >> String.fromInt }
                |> Grid.width 72
                |> Grid.pinned
    in
    [ Grid.ariaLabel (text locale "Søkerne i filen" "The applicants of the file")
    , Grid.settings context.settings
    , Grid.rowId Ids.int .line
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns (line :: List.map column fields)
    , Grid.onRemove Remove
    ]


{-| The rows as they stand on the screen.
-}
current : Context -> Model -> List Row
current context model =
    let
        rows =
            Maybe.withDefault [] model.rows

        typed =
            Grid.changes (attributes context rows) model.grid |> List.map (\change -> ( change.id, change.after )) |> Dict.fromList
    in
    List.map (\row -> Dict.get row.line typed |> Maybe.withDefault row) rows


changed : Context -> Model -> Bool
changed context model =
    not (List.isEmpty (Grid.changes (attributes context (Maybe.withDefault [] model.rows)) model.grid))


rowDecoder : Decoder Row
rowDecoder =
    Decode.map3 Row
        (Decode.field "line" Decode.int)
        (List.foldl
            (\( name, _, _ ) -> Decode.map2 (Dict.insert name) (Decode.field name Decode.string))
            (Decode.succeed Dict.empty)
            fields
        )
        (Decode.field "problems" (Decode.list (Decode.map2 Tuple.pair (Decode.field "column" Decode.string) (Decode.field "text" Decode.string))))


encodeRow : Row -> Encode.Value
encodeRow row =
    Encode.object (( "line", Encode.int row.line ) :: List.map (Tuple.mapSecond Encode.string) (Dict.toList row.cells))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        forYear body =
            Encode.object [ ( "intakeYearId", Encode.int (Select.value model.year |> Maybe.withDefault 0) ), body ]

        check body =
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | busy = True, problem = Nothing }
                , Api.query
                    { language = Context.language context.settings
                    , path = "/api/applications/import/preview"
                    , body = forYear body
                    , decoder = Decode.map2 Tuple.pair (Decode.field "rows" (Decode.list rowDecoder)) (Decode.field "problemCount" Decode.int)
                    , toMsg = Checked
                    }
                , NoEffect
                )

        refused settled failure =
            if KlarApi.sessionEnded failure then
                ( settled, Cmd.none, Unauthorized )

            else
                ( { settled | problem = Just (Api.fieldMessage "csv" failure |> Maybe.withDefault (Api.reason locale failure)) }, Cmd.none, NoEffect )
    in
    case msg of
        GotIntakes result ->
            let
                ( intakes, effect ) =
                    Ui.settle model.intakes result
            in
            ( { model | intakes = intakes, year = Select.setValue (Remote.toMaybe intakes |> Maybe.andThen (.years >> List.head) |> Maybe.map .id) model.year }, Cmd.none, effect )

        Reload ->
            ( { model | intakes = Remote.refresh model.intakes }, readIntakes context, NoEffect )

        YearMsg inner ->
            Select.update inner model.year |> (\( year, cmd ) -> ( { model | year = year }, Cmd.map YearMsg cmd, NoEffect ))

        FileMsg inner ->
            FileDrop.update inner model.file |> (\( file, cmd ) -> ( { model | file = file, problem = Nothing }, Cmd.map FileMsg cmd, NoEffect ))

        Read ->
            ( model, FileDrop.rawFiles model.file |> List.head |> Maybe.map (File.toString >> Task.perform GotText) |> Maybe.withDefault Cmd.none, NoEffect )

        GotText content ->
            check ( "csv", Encode.string content )

        Checked result ->
            let
                settled =
                    { model | busy = False }
            in
            case result of
                Ok ( rows, wrong ) ->
                    ( { settled | rows = Just rows, wrong = wrong, grid = settled.grid |> Grid.revertAll |> marked context rows }
                    , if model.rows == Nothing then
                        Klar.focus "import-grid" Focused

                      else
                        Cmd.none
                    , NoEffect
                    )

                Err failure ->
                    refused settled failure

        GridMsg inner ->
            Grid.update inner model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, NoEffect ))

        Remove line ->
            let
                rows =
                    Maybe.withDefault [] model.rows

                left =
                    List.filter (\row -> row.line /= line) rows
            in
            ( { model
                | rows = Just left
                , grid = Grid.revertRow Ids.int line model.grid
                , wrong = left |> List.concatMap .problems |> List.length
              }
            , Cmd.map GridMsg (Grid.focusAfterRemoval Ids.int model.grid (List.map .line rows) line)
            , NoEffect
            )

        Again ->
            check ( "rows", Encode.list encodeRow (current context model) )

        Import ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( keys, sending ) =
                        Api.write
                            { language = Context.language context.settings
                            , method = "POST"
                            , path = "/api/applications/import"
                            , body = Just (forYear ( "rows", Encode.list encodeRow (current context model) ))
                            , decoder = Decode.field "created" Decode.int
                            , toMsg = Imported
                            }
                            model.keys
                in
                ( { model | busy = True, problem = Nothing, keys = keys }, sending, NoEffect )

        Imported reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok created ->
                    ( { settled | created = Just created, rows = Nothing, file = FileDrop.clear model.file }, Cmd.none, NoEffect )

                Err failure ->
                    if Remote.kind failure == Remote.validation then
                        -- something came in since the check: the next check puts it in the cells
                        ( { settled | wrong = max 1 (Dict.size (KlarApi.fields failure)), problem = Just (text locale "Noen av radene er ikke riktige lenger. Sjekk på nytt." "Some rows are not right any more. Check again.") }, Cmd.none, NoEffect )

                    else
                        refused settled failure

        StartOver ->
            ( { model | rows = Nothing, created = Nothing, problem = Nothing, wrong = 0, grid = Grid.init "import-grid", file = FileDrop.clear model.file }, Cmd.none, NoEffect )

        Focused ->
            ( model, Cmd.none, NoEffect )


marked : Context -> List Row -> Grid.State Int -> Grid.State Int
marked context rows =
    Grid.rejected (attributes context rows)
        (rows |> List.concatMap (\row -> List.map (\( column, problem ) -> { row = row, column = Grid.columnId column, problem = problem }) row.problems))


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        tx =
            text (Settings.locale settings)
    in
    ListKit.frame
        { title = tx "Importer søkere" "Import applicants"
        , intro = tx "Søkere fra en CSV-fil, inn i steget Søkt." "Applicants from a CSV file, into the stage Applied."
        , actions = []
        }
        (Layout.stack [ Layout.gap 4 ]
            [ case model.problem of
                Just message ->
                    Alert.view [ Alert.id "import-problem", Alert.tone Theme.Danger, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            , case ( model.created, model.rows ) of
                ( Just created, _ ) ->
                    EmptyState.view
                        [ EmptyState.settings settings
                        , EmptyState.title (Plural.count (Settings.locale settings) created { nb = ( "søker importert", "søkere importert" ), en = ( "applicant imported", "applicants imported" ) })
                        , EmptyState.description (tx "De står i kolonnen Søkt på tavlen for trinnet sitt." "They stand in the column Applied on the board of their year level.")
                        , EmptyState.actions
                            [ Button.view [ Button.primary, Button.id "import-board", Button.href (Link.internal (Route.href Route.Admissions)), Button.settings settings ] (tx "Åpne tavlen" "Open the board")
                            , Button.view [ Button.secondary, Button.id "import-more", Button.onClick StartOver, Button.settings settings ] (tx "Importer en fil til" "Import another file")
                            ]
                        ]

                ( Nothing, Just rows ) ->
                    review context tx model rows

                ( Nothing, Nothing ) ->
                    choose settings tx model
            ]
        )


choose : Settings.Settings -> (String -> String -> String) -> Model -> Html Msg
choose settings tx model =
    Layout.stack [ Layout.gap 4, Layout.maxWidth 640 ]
        [ Select.view YearMsg
            [ Select.label (tx "Opptak" "Intake")
            , Select.remote (Remote.map (.years >> List.map (\y -> Select.option y.id y.name)) model.intakes)
            , Select.onRetry Reload
            , Select.settings settings
            ]
            model.year
        , FileDrop.view FileMsg
            [ FileDrop.label (tx "CSV-fil" "CSV file")
            , FileDrop.hint
                (tx "Komma eller semikolon, UTF-8, høyst 300 søkere. Første linje har kolonnenavnene: "
                    "Comma or semicolon, UTF-8, at most 300 applicants. The first line has the column names: "
                    ++ String.join ", " (List.map (\( name, _, _ ) -> name) fields)
                    ++ "."
                )
            , FileDrop.accept [ ".csv", "text/csv" ]
            , FileDrop.maxSize (512 * 1024)
            , FileDrop.maxFiles 1
            , FileDrop.settings settings
            ]
            model.file
        , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter ]
            [ Button.view
                [ Button.primary
                , Button.id "import-read"
                , Button.loading model.busy
                , Button.disabled (List.isEmpty (FileDrop.rawFiles model.file) || Select.value model.year == Nothing)
                , Button.onClick Read
                , Button.settings settings
                ]
                (tx "Les filen" "Read the file")
            , Link.view [ Link.id "import-sample", Link.settings settings ] (Link.serverFile { url = "/sample-applicants.csv", fileName = "sample-applicants.csv" }) (tx "Last ned en eksempelfil" "Download a sample file")
            ]
        ]


review : Context -> (String -> String -> String) -> Model -> List Row -> Html Msg
review context tx model rows =
    let
        settings =
            context.settings

        dirty =
            changed context model

        count =
            List.length rows

        lines =
            rows |> List.filter (not << List.isEmpty << .problems) |> List.map .line |> Set.fromList |> Set.size
    in
    Layout.stack [ Layout.gap 4 ]
        [ Alert.view
            [ Alert.id "import-summary"
            , Alert.tone
                (if model.wrong > 0 then
                    Theme.Warning

                 else if dirty then
                    Theme.Info

                 else
                    Theme.Success
                )
            , Alert.settings settings
            ]
            (if model.wrong > 0 then
                tx
                    ("Celler å rette: " ++ String.fromInt model.wrong ++ ", på " ++ String.fromInt lines ++ " av " ++ String.fromInt count ++ " linjer. Rett dem i rutenettet, og sjekk på nytt.")
                    ("Cells to correct: " ++ String.fromInt model.wrong ++ ", on " ++ String.fromInt lines ++ " of " ++ String.fromInt count ++ " lines. Correct them in the grid, and check again.")

             else if dirty then
                tx "Radene er endret siden sist sjekk. Sjekk på nytt før du importerer." "The rows have changed since the last check. Check again before you import."

             else
                tx "Ingen feil. Radene kan importeres." "No problems. The rows can be imported."
            )
        , Grid.view GridMsg (attributes context rows) model.grid
        , Layout.row [ Layout.gap 2, Layout.wrap ]
            [ Button.view [ Button.secondary, Button.id "import-restart", Button.onClick StartOver, Button.settings settings ] (tx "Velg en annen fil" "Choose another file")
            , Button.view [ Button.secondary, Button.id "import-check", Button.icon Icon.refresh, Button.loading model.busy, Button.disabled (count == 0), Button.onClick Again, Button.settings settings ] (tx "Sjekk på nytt" "Check again")
            , Button.view
                [ Button.primary
                , Button.id "import-run"
                , Button.disabled (model.wrong > 0 || dirty || model.busy || count == 0)
                , Button.onClick Import
                , Button.settings settings
                ]
                (tx ("Importer søkere (" ++ String.fromInt count ++ ")") ("Import applicants (" ++ String.fromInt count ++ ")"))
            ]
        ]
