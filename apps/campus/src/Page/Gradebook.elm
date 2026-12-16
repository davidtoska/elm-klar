module Page.Gradebook exposing (Model, Msg, init, isDirty, save, update, view)

{-| Screen 21, the scores of one section (S16, 5.3): students in rows, the assessments of the chosen
category in columns, then the read-only Average, Mark and Flags. The page owns the rows (the saved
scores); the grid's typed cells are merged over them when saving. The preview of a typed row is
`Grading`'s, so Average and Mark follow the typing and equal the server's figures after a save.
A score with more than one decimal is refused by the page (an alert names the cell) and by the server.
-}

import Api
import Api.Gradebook exposing (Assessment)
import Api.Scores as Scores exposing (Book, Cell, Row)
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Page.TimetableLesson exposing (text)
import Route
import Scoring
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , book : Remote Book
    , rows : List Row
    , grid : Grid.State Int
    , filter : Maybe Int
    , unsaved : Int
    , busy : Bool
    , changed : Bool
    , failure : Maybe String
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure Book)
    | GridMsg Grid.Msg
    | Retry
    | Filter (Maybe Int)
    | Save
    | Saved (Result Api.Failure Book)
    | Discard
    | Dismiss


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , book = Remote.Loading
      , rows = []
      , grid = Grid.init "gradebook-grid"
      , filter = Nothing
      , unsaved = 0
      , busy = False
      , changed = False
      , failure = Nothing
      , keys = Api.initKeys nonce
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/sections/" ++ String.fromInt id ++ "/gradebook") Scores.bookDecoder Got


{-| The application's `LeaveGuard` asks when this is true.
-}
isDirty : Model -> Bool
isDirty model =
    model.unsaved > 0


save : Msg
save =
    Save



-- GRID


columnOf : Assessment -> Grid.ColumnId
columnOf a =
    Grid.columnId ("a" ++ String.fromInt a.id)


assessmentOf : Grid.ColumnId -> Maybe Int
assessmentOf column =
    Grid.columnName column |> String.dropLeft 1 |> String.toInt


shown : Model -> Book -> List Assessment
shown model book =
    case model.filter of
        Nothing ->
            book.assessments

        Just category ->
            List.filter (\a -> a.categoryId == category) book.assessments


locked : Context -> Book -> Bool
locked context book =
    not book.editable || not (Context.can context "gradebook.write")


attributes : Context -> Model -> List (Grid.Attribute Int Row Msg)
attributes context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        book =
            Remote.toMaybe model.book

        frame =
            book |> Maybe.map (\b -> Scoring.frame b.categories b.assessments b.bands)

        readOnly =
            book |> Maybe.map (locked context) |> Maybe.withDefault True

        assessmentColumn a =
            Grid.number (columnOf a)
                { header = a.title ++ " /" ++ pointsText a.maxPointsX10
                , get = \r -> Dict.get a.id r.scores |> Maybe.andThen .points
                , set = \v r -> { r | scores = Dict.update a.id (\old -> Just (withPoints v old)) r.scores }
                }
                |> Grid.range 0 (toFloat a.maxPointsX10 / 10)
                |> Grid.readOnlyWhen (\_ -> readOnly)

        derived header id get =
            Grid.computed (Grid.columnId id) { header = header, get = get }
    in
    [ Grid.ariaLabel (tx "Poeng" "Scores")
    , Grid.settings settings
    , Grid.rowId Ids.int .studentId
    , Grid.remote (Remote.map (\_ -> model.rows) model.book)
    , Grid.onRetry Retry
    , Grid.columns
        (derived (tx "Navn" "Name") "name" .name
            |> Grid.pinned
            |> (\name ->
                    name
                        :: (case ( book, frame ) of
                                ( Just b, Just f ) ->
                                    List.map assessmentColumn (shown model b)
                                        ++ [ derived (tx "Snitt" "Average") "average" (\r -> Scoring.percentText locale (Scoring.percentOfRow f r))
                                           , derived (tx "Karakter" "Mark") "mark" (Scoring.markOfRow f)
                                           , derived (tx "Merker" "Flags") "flags" (Scoring.flagSummary locale)
                                           ]

                                _ ->
                                    []
                           )
               )
        )
    ]


withPoints : Maybe Float -> Maybe Cell -> Cell
withPoints points old =
    let
        cell =
            Maybe.withDefault Scores.emptyCell old
    in
    { cell | points = points }


pointsText : Int -> String
pointsText x10 =
    if modBy 10 x10 == 0 then
        String.fromInt (x10 // 10)

    else
        String.fromInt (x10 // 10) ++ "." ++ String.fromInt (modBy 10 x10)


{-| The rows with the grid's typed values written in.
-}
merged : Context -> Model -> List Row
merged context model =
    let
        edited =
            Grid.changes (attributes context model) model.grid
                |> List.map (\c -> ( c.id, c.after ))
                |> Dict.fromList
    in
    List.map (\r -> Dict.get r.studentId edited |> Maybe.withDefault r) model.rows


{-| Cells with more than one decimal typed in, named for the alert: "Test 4, Ola Nordmann".
-}
decimalProblems : Context -> Model -> List String
decimalProblems context model =
    let
        titles =
            Remote.toMaybe model.book |> Maybe.map .assessments |> Maybe.withDefault []
    in
    Grid.changes (attributes context model) model.grid
        |> List.concatMap
            (\change ->
                change.columns
                    |> List.filterMap assessmentOf
                    |> List.filterMap
                        (\aid ->
                            case Dict.get aid change.after.scores |> Maybe.andThen .points of
                                Just value ->
                                    if Scoring.hasExtraDecimals value then
                                        titles
                                            |> List.filter (\a -> a.id == aid)
                                            |> List.head
                                            |> Maybe.map (\a -> a.title ++ ", " ++ change.after.name)

                                    else
                                        Nothing

                                Nothing ->
                                    Nothing
                        )
            )


canSave : Context -> Model -> Bool
canSave context model =
    let
        open =
            Remote.toMaybe model.book |> Maybe.map (not << locked context) |> Maybe.withDefault False
    in
    open
        && not model.busy
        && model.unsaved
        > 0
        && Grid.canSave (attributes context model) model.grid
        && List.isEmpty (decimalProblems context model)


refresh : Context -> Model -> Model
refresh context model =
    { model
        | unsaved =
            Grid.changes (attributes context model) model.grid
                |> List.map (\c -> List.length c.columns)
                |> List.sum
    }


cellsToSend : Context -> Model -> List Encode.Value
cellsToSend context model =
    Grid.changes (attributes context model) model.grid
        |> List.concatMap
            (\change ->
                change.columns
                    |> List.filterMap assessmentOf
                    |> List.filterMap
                        (\aid ->
                            Dict.get aid change.after.scores
                                |> Maybe.map
                                    (\cell ->
                                        Scores.encodeCell { studentId = change.id, assessmentId = aid }
                                            { cell | version = Dict.get aid change.before.scores |> Maybe.map .version |> Maybe.withDefault 0 }
                                    )
                        )
            )



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        ( next, cmd, effect ) =
            step context msg model
    in
    ( refresh context next, cmd, effect )


step : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
step context msg model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case msg of
        Got result ->
            let
                ( remote, effect ) =
                    Ui.settle model.book result

                loaded =
                    Remote.toMaybe remote
            in
            ( { model | book = remote, rows = loaded |> Maybe.map .rows |> Maybe.withDefault model.rows, changed = False }
            , if loaded /= Nothing && model.rows == [] then
                Cmd.map GridMsg (Grid.focus model.grid)

              else
                Cmd.none
            , effect
            )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( { model | grid = grid }, Cmd.map GridMsg cmd, NoEffect )

        Retry ->
            ( { model | book = Remote.refresh model.book }, load context model.id, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        Filter category ->
            if model.unsaved > 0 then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | filter = category }, Cmd.none, NoEffect )

        Discard ->
            ( { model | grid = Grid.revertAll model.grid, changed = False, failure = Nothing, book = Remote.refresh model.book }
            , load context model.id
            , NoEffect
            )

        Save ->
            if canSave context model then
                let
                    ( key, keys ) =
                        Api.takeKey model.keys
                in
                ( { model | busy = True, failure = Nothing, keys = keys }
                , Api.request
                    { language = Context.language settings
                    , method = "PUT"
                    , path = "/api/sections/" ++ String.fromInt model.id ++ "/scores"
                    , key = key
                    , body = Just (Encode.object [ ( "cells", Encode.list identity (cellsToSend context model) ) ])
                    , decoder = Scores.bookDecoder
                    , toMsg = Saved
                    }
                , NoEffect
                )

            else
                ( model, Cmd.none, NoEffect )

        Saved (Ok book) ->
            let
                done =
                    { model | rows = book.rows, book = Remote.Loaded book, busy = False, changed = False, keys = Api.settleKey (Ok book) model.keys }
            in
            ( { done | grid = Grid.accept (attributes context done) done.grid }
            , Cmd.none
            , Notice (text locale "Poeng lagret" "Scores saved") (String.fromInt model.unsaved ++ text locale " celler" " cells")
            )

        Saved (Err failure) ->
            let
                conflict =
                    failure.status == 409 && failure.code == "conflict"
            in
            ( { model
                | busy = False
                , keys = Api.settleKey (Err failure) model.keys
                , changed = conflict
                , failure =
                    if conflict then
                        Nothing

                    else
                        Just
                            (if String.isEmpty failure.message then
                                text locale "Kunne ikke lagre." "Could not save."

                             else
                                failure.message
                            )
              }
            , if failure.status == 409 then
                load context model.id

              else
                Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        book =
            Remote.toMaybe model.book

        readOnly =
            book |> Maybe.map (locked context) |> Maybe.withDefault True

        problems =
            decimalProblems context model

        average =
            book
                |> Maybe.map (\b -> Scoring.classAverage (Scoring.frame b.categories b.assessments b.bands) (merged context model))
                |> Maybe.withDefault Nothing
                |> Scoring.percentText locale

        status =
            if model.unsaved == 0 then
                tx "Ingen ulagrede celler." "No unsaved cells."

            else
                String.fromInt model.unsaved
                    ++ tx " ulagrede celler. Klassesnitt etter lagring: " " unsaved cells. Class average after save: "
                    ++ (if String.isEmpty average then
                            "–"

                        else
                            average
                       )
                    ++ "."
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = tx "Poeng: " "Scores: " ++ (book |> Maybe.map .name |> Maybe.withDefault "")
            , subtitle = book |> Maybe.map .term |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Gradebooks, tx "Karakterbøker" "Gradebooks" )
            , actions =
                if Context.can context "gradebook.write" then
                    [ Button.view
                        [ Button.id "gradebook-setup"
                        , Button.secondary
                        , Button.href (Link.internal (Route.href (Route.GradebookSetup model.id)))
                        , Button.settings settings
                        ]
                        (tx "Kategorier og vurderinger" "Categories and assessments")
                    , Button.view
                        [ Button.id "gradebook-save"
                        , Button.primary
                        , Button.disabled (not (canSave context model))
                        , Button.loading model.busy
                        , Button.onClick Save
                        , Button.settings settings
                        ]
                        (tx "Lagre" "Save")
                    ]

                else
                    []
            , badges = []
            }
        , case book of
            Just b ->
                if readOnly then
                    Alert.view [ Alert.id "gradebook-readonly", Alert.tone Theme.Info, Alert.settings settings ]
                        (if String.isEmpty b.lockedReason then
                            tx "Du kan se, men ikke endre, poengene." "You can read the scores but not change them."

                         else
                            lockText locale b.lockedReason
                        )

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , if model.changed then
            Alert.view [ Alert.id "gradebook-changed", Alert.tone Theme.Warning, Alert.settings settings ]
                (tx "Endret på tjeneren: noen andre har lagret poeng mens du skrev. Tallene er lastet på nytt; det du skrev står fortsatt i cellene. Lagre igjen for å beholde dine, eller forkast endringene dine."
                    "Changed on the server: someone else saved scores while you were typing. The saved figures are loaded again and what you typed is still in the cells. Save again to keep yours, or discard your changes."
                )

          else
            Html.text ""
        , if model.changed then
            Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.id "gradebook-discard", Button.secondary, Button.onClick Discard, Button.settings settings ]
                    (tx "Forkast mine endringer" "Discard my changes")
                ]

          else
            Html.text ""
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "gradebook-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , if List.isEmpty problems then
            Html.text ""

          else
            Alert.view [ Alert.id "gradebook-decimals", Alert.tone Theme.Warning, Alert.settings settings ]
                (tx "Poeng kan ha ett desimal. Rett opp: " "Scores have at most one decimal. Correct: " ++ String.join "; " problems)
        , case book of
            Just b ->
                filterControl context model b

            Nothing ->
                Html.text ""
        , Html.p [ Html.Attributes.id "gradebook-status", Html.Attributes.attribute "role" "status" ] [ Text.secondary status ]
        , Grid.view GridMsg (attributes context model) model.grid
        ]


filterControl : Context -> Model -> Book -> Html Msg
filterControl context model book =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.row [ Layout.gap 3 ]
        [ SegmentedControl.view
            [ SegmentedControl.id "gradebook-category"
            , SegmentedControl.label (text locale "Kategori" "Category")
            , SegmentedControl.labelHidden
            , SegmentedControl.options
                (SegmentedControl.option Nothing (text locale "Alle" "All")
                    :: List.map (\c -> SegmentedControl.option (Just c.id) c.name) book.categories
                )
            , SegmentedControl.selected model.filter
            , SegmentedControl.onChange Filter
            , SegmentedControl.disabled (model.unsaved > 0)
            , SegmentedControl.settings context.settings
            ]
        , if model.unsaved > 0 then
            Text.secondary (text locale "Lagre først for å bytte kategori." "Save first to change category.")

          else
            Html.text ""
        ]


lockText : Locale -> String -> String
lockText locale code =
    case code of
        "termClosed" ->
            text locale "Terminen er avsluttet." "The term is closed."

        _ ->
            text locale "Karakterene er levert til kontoret: poengene kan ikke endres før de er returnert." "The grades are with the office: scores cannot change until they are returned."
