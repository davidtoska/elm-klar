module Page.GradebookModel exposing (..)

{-| The state of the gradebook page and the pure functions over it (S16, S17): the grid's columns, the
rows with the typed values and the panel's pending edits written in, the cells to send. Update is in
`Page.Gradebook`, the view in `Page.GradebookView`.
-}

import Api.Gradebook exposing (Assessment)
import Api.Scores as Scores exposing (Book, Cell, Row)
import Context exposing (Context)
import Dict
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.ConflictResolver as ConflictResolver
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.Tabs as Tabs
import Page.GradebookConflict as Conflict exposing (Conflict)
import Page.GradebookFinal as Final
import Page.TimetableLesson exposing (text)
import Plural
import Scoring
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , book : Remote Book
    , rows : List Row
    , grid : Grid.State Int
    , filter : Maybe Int
    , unsaved : Int
    , invalid : Int
    , busy : Bool
    , changed : Bool
    , failure : Maybe String
    , sent : List ( Int, Int )
    , keys : KlarApi.Keys
    , tab : Tabs.State Tab
    , final : Final.Model
    , finalSeen : Bool
    , split : Splitter.State
    , pending : Dict.Dict ( Int, Int ) Pending
    , conflict : Maybe Conflict
    , resolver : ConflictResolver.State
    }


type Tab
    = ScoresTab
    | FinalTab


{-| The flag and the comment of a cell the panel changed and the grid cannot hold (5.3).
-}
type alias Pending =
    { flag : String, comment : String }


type Msg
    = Got (Result Remote.Problem Book)
    | GridMsg Grid.Msg
    | Retry
    | Filter (Maybe Int)
    | Save
    | Saved (KlarApi.Reply Book)
    | Discard
    | Dismiss
    | TabMsg (Tabs.Msg Tab)
    | FinalMsg Final.Msg
    | SplitMsg Splitter.Msg
    | PanelFlag String
    | PanelComment String
    | ResolverMsg ConflictResolver.Msg
    | ApplyConflict (List ( String, Maybe String ))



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
                                        ++ [ derived (tx "Snitt" "Average") "average" (\r -> Scoring.percentText locale (Scoring.percentOfRow f (withPending model.pending r)))
                                           , derived (tx "Karakter" "Mark") "mark" (\r -> Scoring.markOfRow f (withPending model.pending r))
                                           , derived (tx "Merker" "Flags") "flags" (\r -> Scoring.flagSummary locale (withPending model.pending r))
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


{-| The cells the grid changed, by (student, assessment).
-}
typedKeys : Context -> Model -> List ( Int, Int )
typedKeys context model =
    Grid.changes (attributes context model) model.grid
        |> List.concatMap (\change -> change.columns |> List.filterMap assessmentOf |> List.map (\aid -> ( change.id, aid )))


{-| Every cell with something unsaved: typed in the grid or edited in the panel.
-}
unsavedKeys : Context -> Model -> List ( Int, Int )
unsavedKeys context model =
    let
        typed =
            typedKeys context model
    in
    typed ++ List.filter (\key -> not (List.member key typed)) (Dict.keys model.pending)


refresh : Context -> Model -> Model
refresh context model =
    { model | unsaved = List.length (unsavedKeys context model), invalid = List.length (invalidKeys context model) }


{-| The cells with typed text that is no score ("75" of 60, "abc"): the grid keeps the text and its changes do
not have it, so it is counted here. A cell the panel edited too is among the unsaved ones already.
-}
invalidKeys : Context -> Model -> List ( Int, Int )
invalidKeys context model =
    let
        counted =
            unsavedKeys context model
    in
    Grid.problems (attributes context model) model.grid
        |> List.filterMap (\p -> assessmentOf p.column |> Maybe.map (\aid -> ( p.id, aid )))
        |> List.filter (\key -> not (List.member key counted))


{-| Something would be lost by leaving the grid or changing its columns.
-}
hasTyped : Model -> Bool
hasTyped model =
    model.unsaved + model.invalid > 0


{-| The status line under the filter. What cannot be saved is said first: it must not read as saved.
-}
statusText : Locale -> { unsaved : Int, invalid : Int, average : String } -> String
statusText locale found =
    let
        cannot =
            Plural.count locale found.invalid { nb = ( "celle kan ikke lagres før den er rettet.", "celler kan ikke lagres før de er rettet." ), en = ( "cell cannot be saved until it is corrected.", "cells cannot be saved until they are corrected." ) }

        saves =
            Plural.count locale found.unsaved { nb = ( "ulagret celle", "ulagrede celler" ), en = ( "unsaved cell", "unsaved cells" ) }
                ++ text locale ". Klassesnitt etter lagring: " ". Class average after save: "
                ++ (if String.isEmpty found.average then
                        "–"

                    else
                        found.average
                   )
                ++ "."
    in
    case ( found.invalid > 0, found.unsaved > 0 ) of
        ( True, True ) ->
            cannot ++ " " ++ saves

        ( True, False ) ->
            cannot

        ( False, True ) ->
            saves

        ( False, False ) ->
            text locale "Ingen ulagrede celler." "No unsaved cells."


{-| A cell with the panel's flag and comment written over it; a missing or excused score has no points.
-}
overlay : Pending -> Cell -> Cell
overlay p cell =
    { cell
        | flag = p.flag
        , comment = p.comment
        , points =
            if withoutPoints p.flag then
                Nothing

            else
                cell.points
    }


withPending : Dict.Dict ( Int, Int ) Pending -> Row -> Row
withPending pending row =
    { row
        | scores =
            Dict.foldl
                (\( student, aid ) p scores ->
                    if student == row.studentId then
                        Dict.update aid (\old -> Just (overlay p (Maybe.withDefault Scores.emptyCell old))) scores

                    else
                        scores
                )
                row.scores
                pending
    }


{-| The cell as it would be saved: the typed points with the panel's edits.
-}
effectiveCell : Context -> Model -> ( Int, Int ) -> Cell
effectiveCell context model ( student, aid ) =
    merged context model
        |> List.filter (\r -> r.studentId == student)
        |> List.head
        |> Maybe.map (withPending model.pending)
        |> Maybe.andThen (\r -> Dict.get aid r.scores)
        |> Maybe.withDefault Scores.emptyCell


savedCell : Model -> ( Int, Int ) -> Cell
savedCell model ( student, aid ) =
    model.rows
        |> List.filter (\r -> r.studentId == student)
        |> List.head
        |> Maybe.andThen (\r -> Dict.get aid r.scores)
        |> Maybe.withDefault Scores.emptyCell


cellsToSend : Context -> Model -> List Encode.Value
cellsToSend context model =
    unsavedKeys context model
        |> List.map
            (\( student, aid ) ->
                let
                    cell =
                        effectiveCell context model ( student, aid )
                in
                Scores.encodeCell { studentId = student, assessmentId = aid } { cell | version = (savedCell model ( student, aid )).version }
            )


{-| The cell the grid has focus on, when it is a score cell.
-}
focusedKey : Model -> Maybe ( Int, Int )
focusedKey model =
    Grid.focusedCell Ids.int model.grid
        |> Maybe.andThen (\f -> assessmentOf f.column |> Maybe.map (\aid -> ( f.row, aid )))


{-| A panel edit of the focused cell. An edit equal to the saved flag and comment is no edit.
-}
editPending : Context -> Model -> (Pending -> Pending) -> Model
editPending context model change =
    case ( focusedKey model, Remote.toMaybe model.book |> Maybe.map (locked context) ) of
        ( Just key, Just False ) ->
            let
                effective =
                    effectiveCell context model key

                next =
                    change { flag = effective.flag, comment = effective.comment }

                saved =
                    savedCell model key
            in
            { model
                | pending =
                    if next.flag == saved.flag && next.comment == saved.comment then
                        Dict.remove key model.pending

                    else
                        Dict.insert key next model.pending
            }

        _ ->
            model


{-| A flag that says there is no score.
-}
withoutPoints : String -> Bool
withoutPoints flag =
    flag == "missing" || flag == "excused"


{-| The panel's choice of flag. "Missing" and "Excused" mean there is no score, so the cell is emptied where the
person sees it; another flag puts the saved score back.
-}
chooseFlag : Context -> String -> Model -> Model
chooseFlag context flag model =
    let
        flagged =
            editPending context model (\p -> { p | flag = flag })

        put ( student, aid ) typed =
            { flagged
                | grid =
                    Grid.setCells (attributes context model)
                        [ { id = student, column = Grid.columnId ("a" ++ String.fromInt aid), text = typed } ]
                        model.grid
            }
    in
    case focusedKey model of
        Just key ->
            if withoutPoints flag then
                put key ""

            else if withoutPoints (effectiveCell context model key).flag then
                put key ((savedCell model key).points |> Maybe.map String.fromFloat |> Maybe.withDefault "")

            else
                flagged

        Nothing ->
            flagged


{-| A score typed in a cell flagged Missing or Excused takes the flag away: the student has a score after all.
The comment stays.
-}
unflagTyped : Context -> Model -> Model
unflagTyped context model =
    let
        rows =
            merged context model |> List.map (\r -> ( r.studentId, r.scores )) |> Dict.fromList

        unflag ( student, aid ) pending =
            let
                typed =
                    Dict.get student rows |> Maybe.andThen (Dict.get aid) |> Maybe.withDefault Scores.emptyCell

                saved =
                    savedCell model ( student, aid )

                current =
                    Dict.get ( student, aid ) pending |> Maybe.withDefault { flag = saved.flag, comment = saved.comment }
            in
            if typed.points /= Nothing && withoutPoints current.flag then
                if saved.flag == "none" && saved.comment == current.comment then
                    Dict.remove ( student, aid ) pending

                else
                    Dict.insert ( student, aid ) { current | flag = "none" } pending

            else
                pending
    in
    { model | pending = List.foldl unflag model.pending (unsavedKeys context model) }


{-| What the server refuses, said by the name of each cell: "Test 4, Ola Nordmann: at most 100 points."
`cells.3.pointsX10` is the fourth cell that was sent.
-}
refusals : Model -> Dict.Dict String String -> List ( ( Int, Int ), String )
refusals model fields =
    let
        titles =
            Remote.toMaybe model.book |> Maybe.map .assessments |> Maybe.withDefault []

        nameOf ( student, aid ) =
            [ titles |> List.filter (\a -> a.id == aid) |> List.head |> Maybe.map .title
            , model.rows |> List.filter (\r -> r.studentId == student) |> List.head |> Maybe.map .name
            ]
                |> List.filterMap identity
                |> String.join ", "
    in
    Dict.toList fields
        |> List.filterMap
            (\( field, message ) ->
                case String.split "." field of
                    "cells" :: index :: _ ->
                        String.toInt index
                            |> Maybe.andThen (\i -> model.sent |> List.drop i |> List.head)
                            |> Maybe.map (\key -> ( key, nameOf key ++ ": " ++ message ))

                    _ ->
                        Nothing
            )


conflictEntries : Context -> Model -> Conflict -> List Conflict.Entry
conflictEntries context model conflict =
    Conflict.entries (Settings.locale context.settings)
        (Remote.toMaybe model.book |> Maybe.map .assessments |> Maybe.withDefault [])
        model.rows
        conflict
        (effectiveCell context model)
