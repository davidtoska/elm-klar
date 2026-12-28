module Page.CustomerImport exposing (Msg, State, init, open, update, view)

{-| Import of customers from a CSV file (`/customers/import`, X1; `customer.import`): choose a
file, see every row with what is wrong with it, then import the rows without problems. The
server reads and checks the file; nothing is created before the second button.
-}

import Api
import Api.CustomerImport as Import exposing (Row)
import Context exposing (Context, Out(..))
import Copy
import Copy.CustomerImport as Copy
import Copy.Customers as Customers
import Copy.Session as Copy
import Dict
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.CodeBlock as CodeBlock
import Klar.EmptyState as EmptyState
import Klar.FileDrop as FileDrop
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.StatusPage as StatusPage
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route


type Stage
    = Choosing
    | Checked Import.Check
    | Done Import.Done


type alias State =
    { stage : Stage
    , file : FileDrop.State
    , table : Table.State Int
    , busy : Bool
    , error : Maybe String
    , attempt : Int
    , keys : KlarApi.Keys
    }


type Msg
    = FileMsg FileDrop.Msg
    | Check
    | GotCheck Int (Result Remote.Problem Import.Check)
    | TableMsg Table.Msg
    | Again
    | Confirm Int
    | GotDone Int (KlarApi.Reply Import.Done)
    | NoOp


init : KlarApi.Keys -> State
init keys =
    { stage = Choosing
    , file = FileDrop.init fileId
    , table = Table.init "import-rows" |> Table.setPageSize 25
    , busy = False
    , error = Nothing
    , attempt = 0
    , keys = keys
    }


fileId : String
fileId =
    "import-file"


{-| The page opens on a new import. The number of the attempt goes on: an answer that is still on
its way belongs to an older number and is dropped.
-}
open : State -> State
open state =
    let
        fresh =
            init state.keys
    in
    { fresh | attempt = state.attempt + 1 }


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context

        next =
            state.attempt + 1

        failed error after =
            ( { after | busy = False, error = Just (Dict.get "file" (KlarApi.fields error) |> Maybe.withDefault (Api.message l error)) }
            , Cmd.none
            , if KlarApi.sessionEnded error then
                Just SessionEnded

              else
                Nothing
            )
    in
    case msg of
        FileMsg inner ->
            let
                ( file, cmd ) =
                    FileDrop.update inner state.file
            in
            ( { state
                | file = file
                , error =
                    if FileDrop.values file == FileDrop.values state.file then
                        state.error

                    else
                        Nothing
              }
            , Cmd.map FileMsg cmd
            , Nothing
            )

        Check ->
            case ( state.busy, FileDrop.rawFiles state.file ) of
                ( False, file :: _ ) ->
                    let
                        ( keys, key ) =
                            KlarApi.newKey state.keys
                    in
                    ( { state | busy = True, error = Nothing, attempt = next, keys = keys }, Import.check l key file (GotCheck next), Nothing )

                _ ->
                    ( state, Cmd.none, Nothing )

        GotCheck attempt result ->
            if attempt /= state.attempt then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok check ->
                        -- Rows with problems first: they are what the person has to look at.
                        ( { state | busy = False, stage = Checked { check | rows = List.sortBy (\r -> ( min 0 (negate (List.length r.problems)), r.line )) check.rows } }
                        , Klar.focus totalId NoOp
                        , Nothing
                        )

                    Err error ->
                        failed error state

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Nothing )

        Again ->
            ( open state, Klar.focus fileId NoOp, Nothing )

        Confirm id ->
            if state.busy then
                ( state, Cmd.none, Nothing )

            else
                let
                    ( confirming, cmd ) =
                        Import.confirm l id (GotDone next) state
                in
                ( { confirming | busy = True, error = Nothing, attempt = next }, cmd, Nothing )

        GotDone attempt reply ->
            let
                ( settled, result ) =
                    Api.settle reply state
            in
            if attempt /= settled.attempt then
                ( settled, Cmd.none, Nothing )

            else
                case result of
                    Ok done ->
                        ( { settled | busy = False, stage = Done done }, Klar.focus resultId NoOp, Nothing )

                    Err error ->
                        failed error settled

        NoOp ->
            ( state, Cmd.none, Nothing )


totalId : String
totalId =
    "import-rows-total"


resultId : String
resultId =
    "import-result"



-- VIEW


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        (case state.stage of
            Choosing ->
                header settings [] :: errorOf settings state :: choosing settings state

            Checked check ->
                header settings (actions settings state check) :: errorOf settings state :: checked settings state check

            Done done ->
                [ StatusPage.view
                    [ StatusPage.id resultId
                    , StatusPage.title (Copy.doneTitle l done.created)
                    , StatusPage.description (Copy.doneBody l done.skipped)
                    , StatusPage.actions
                        [ Button.view [ Button.primary, Button.id "import-to-list", Button.href (Link.internal (Route.href (Route.Customers "sort=-created"))), Button.settings settings ] (Copy.toList l)
                        , Button.view [ Button.secondary, Button.id "import-again", Button.onClick Again, Button.settings settings ] (Copy.again l)
                        ]
                    , StatusPage.settings settings
                    ]
                    StatusPage.success
                ]
        )


header : Settings -> List (Html Msg) -> Html Msg
header settings buttons =
    let
        l =
            Settings.locale settings
    in
    PageHeader.view [ PageHeader.title (Route.title l Route.CustomerImport), PageHeader.backLink (Route.back l (Route.Customers "")), PageHeader.actions buttons ]


errorOf : Settings -> State -> Html Msg
errorOf settings state =
    case state.error of
        Just text ->
            Alert.view [ Alert.tone Theme.Danger, Alert.id "import-error", Alert.settings settings ] text

        Nothing ->
            Html.text ""


choosing : Settings -> State -> List (Html Msg)
choosing settings state =
    let
        l =
            Settings.locale settings
    in
    [ Card.view []
        [ Layout.stack [ Layout.gap 4, Layout.maxWidth 720 ]
            [ Text.paragraph (Copy.intro l)
            , CodeBlock.view [ CodeBlock.settings settings ] { id = "import-example", label = Copy.exampleLabel l, source = Copy.example l }
            , FileDrop.view FileMsg
                [ FileDrop.label (Copy.fileLabel l)
                , FileDrop.accept [ ".csv", ".txt" ]
                , FileDrop.maxSize 1000000
                , FileDrop.maxFiles 1
                , FileDrop.disabled state.busy
                , FileDrop.settings settings
                ]
                state.file
            , Layout.row []
                [ Button.view
                    [ Button.primary
                    , Button.id "import-check"
                    , Button.onClick Check
                    , Button.disabled (List.isEmpty (FileDrop.rawFiles state.file))
                    , Button.loading state.busy
                    , Button.settings settings
                    ]
                    (if state.busy then
                        Copy.checking l

                     else
                        Copy.check l
                    )
                ]
            ]
        ]
    ]


actions : Settings -> State -> Import.Check -> List (Html Msg)
actions settings state check =
    let
        l =
            Settings.locale settings
    in
    [ Button.view [ Button.secondary, Button.id "import-again", Button.onClick Again, Button.disabled state.busy, Button.settings settings ] (Copy.again l)
    , if check.ready == 0 then
        Html.text ""

      else
        Button.view [ Button.primary, Button.id "import-confirm", Button.onClick (Confirm check.id), Button.loading state.busy, Button.settings settings ] (Copy.confirm l check.ready)
    ]


checked : Settings -> State -> Import.Check -> List (Html Msg)
checked settings state check =
    let
        l =
            Settings.locale settings

        total =
            List.length check.rows

        wrong =
            total - check.ready

        column name =
            Table.columnId name
    in
    [ Stat.row
        [ Stat.view [ Stat.label (Copy.rows l), Stat.int total, Stat.id totalId, Stat.settings settings ]
        , Stat.view [ Stat.label (Copy.ready l), Stat.int check.ready, Stat.id "import-rows-ready", Stat.settings settings ]
        , Stat.view [ Stat.label (Copy.withProblems l), Stat.int wrong, Stat.id "import-rows-wrong", Stat.settings settings ]
        ]
    , if wrong > 0 then
        Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.problems l wrong)

      else
        Html.text ""
    , Table.view TableMsg
        [ Table.columns
            [ Table.int (column "line") (Copy.line l) .line [ Table.width 80 ]
            , Table.custom (column "status")
                (Copy.status l)
                (\r ->
                    if List.isEmpty r.problems then
                        Badge.status Theme.Success (Copy.ready l)

                    else
                        Layout.stack [ Layout.gap 1 ] (List.map Text.paragraph r.problems)
                )
                [ Table.minWidth 300, Table.sortText (.problems >> String.join " ") ]
            , Table.text (column "name") (Customers.nameLabel l) .name [ Table.minWidth 160 ]
            , Table.text (column "email") (Copy.email l) .email [ Table.minWidth 200 ]
            , Table.text (column "org") (Copy.org l) .org [ Table.minWidth 160 ]
            , Table.text (column "language") (Copy.language l) .language [ Table.width 100 ]
            ]
        , Table.remote (Remote.Loaded check.rows)
        , Table.rowId Ids.int .line
        , Table.rowLabel (\r -> Copy.line l ++ " " ++ String.fromInt r.line)
        , Table.rowTone
            (\r ->
                if List.isEmpty r.problems then
                    Nothing

                else
                    Just Theme.Warning
            )
        , Table.searchable
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.ariaLabel (Copy.rowProblems l check.fileName)
        , Table.noMatchState [ EmptyState.title (Copy.emptyRows l), EmptyState.settings settings ]
        , Table.settings settings
        ]
        state.table
    ]
