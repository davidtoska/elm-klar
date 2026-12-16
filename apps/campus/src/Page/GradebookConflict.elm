module Page.GradebookConflict exposing (Conflict, Entry, entries, fields, idOf, ids, keepTheirs, view)

{-| The cell conflict of the gradebook (S17, 5.3): a 409 on the scores save holds `current.cells`, what the
server has now. One `ConflictResolver` field per conflicting cell, labelled "Test 4, Ola Nordmann", with the
version the person loaded (base), the typed one (yours) and the stored one (theirs); a cell is shown as text:
its points, its flag and its comment.
-}

import Api.Gradebook exposing (Assessment)
import Api.Scores exposing (Cell, Row)
import Dict
import Html exposing (Html)
import Klar.ConflictResolver as ConflictResolver
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)


{-| The loaded rows (the base of the merge) and the server's cells for the conflicting keys.
-}
type alias Conflict =
    { base : List Row
    , theirs : List ( ( Int, Int ), Cell )
    }


type alias Entry =
    { key : ( Int, Int )
    , label : String
    , base : String
    , yours : String
    , theirs : String
    , theirCell : Cell
    }


idOf : ( Int, Int ) -> String
idOf ( student, assessment ) =
    String.fromInt student ++ "-" ++ String.fromInt assessment


ids : Ids.Ids String
ids =
    Ids.string


cellText : Locale -> Cell -> String
cellText locale cell =
    let
        flag =
            case cell.flag of
                "missing" ->
                    Just (Locale.pick locale { nb = "mangler", en = "missing" })

                "excused" ->
                    Just (Locale.pick locale { nb = "fritatt", en = "excused" })

                "late" ->
                    Just (Locale.pick locale { nb = "sent", en = "late" })

                _ ->
                    Nothing

        points =
            cell.points |> Maybe.map String.fromFloat |> Maybe.withDefault "-"
    in
    [ Just points
    , flag
    , if String.isEmpty cell.comment then
        Nothing

      else
        Just ("\"" ++ cell.comment ++ "\"")
    ]
        |> List.filterMap identity
        |> String.join ", "


{-| One entry per conflicting cell. `mine` is the typed cell with the panel's edits applied.
-}
entries : Locale -> List Assessment -> List Row -> Conflict -> (( Int, Int ) -> Cell) -> List Entry
entries locale assessments current conflict mine =
    conflict.theirs
        |> List.map
            (\( ( student, assessment ), theirs ) ->
                let
                    title =
                        assessments |> List.filter (\a -> a.id == assessment) |> List.head |> Maybe.map .title |> Maybe.withDefault "?"

                    name =
                        current |> List.filter (\r -> r.studentId == student) |> List.head |> Maybe.map .name |> Maybe.withDefault "?"

                    base =
                        conflict.base
                            |> List.filter (\r -> r.studentId == student)
                            |> List.head
                            |> Maybe.andThen (\r -> Dict.get assessment r.scores)
                            |> Maybe.withDefault Api.Scores.emptyCell
                in
                { key = ( student, assessment )
                , label = title ++ ", " ++ name
                , base = cellText locale base
                , yours = cellText locale (mine ( student, assessment ))
                , theirs = cellText locale theirs
                , theirCell = theirs
                }
            )


fields : List Entry -> List (ConflictResolver.Field String)
fields =
    List.map
        (\e ->
            ConflictResolver.field (idOf e.key) e.label { base = Just e.base, yours = Just e.yours, theirs = Just e.theirs }
        )


{-| The entries where the person took the server's version: the applied text is theirs and not yours.
-}
keepTheirs : List Entry -> List ( String, Maybe String ) -> List Entry
keepTheirs list applied =
    list
        |> List.filter
            (\e ->
                List.any (\( id, value ) -> id == idOf e.key && value == Just e.theirs && e.theirs /= e.yours) applied
            )


view :
    Settings
    -> { toMsg : ConflictResolver.Msg -> msg, onApply : List ( String, Maybe String ) -> msg, saving : Bool, label : String }
    -> Remote (List (ConflictResolver.Field String))
    -> ConflictResolver.State
    -> Html msg
view settings config remote state =
    ConflictResolver.view config.toMsg
        [ ConflictResolver.onApply config.onApply
        , ConflictResolver.saving config.saving
        , ConflictResolver.settings settings
        ]
        { label = config.label, ids = ids, fields = remote }
        state
