module Page.Import.Grid exposing (attributes, begin, changes, reject)

{-| The grid of the review: every row of the file as an issue, in typed columns. A cell the server could
not read keeps the file's own text, which the column's rule then marks; what only the server can say (a
label the project does not have, a due date before the start) comes as a problem of the cell.
-}

import Api.Import exposing (Preview, Row)
import Context exposing (Context)
import Copy
import Copy.Import as T
import Dict exposing (Dict)
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings


attributes : Context -> Preview -> List Row -> List (Grid.Attribute Int Row msg)
attributes ctx preview rows =
    let
        l =
            Settings.locale ctx.settings

        column name =
            Grid.columnId name

        head name =
            T.field l name
    in
    [ Grid.ariaLabel (T.stepReview l)
    , Grid.settings ctx.settings
    , Grid.rowId Ids.int .line
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.text (column "title") { header = head "title", get = .title, set = \v r -> { r | title = v } } |> Grid.required |> Grid.pinned |> Grid.width 240
        , Grid.computed (column "line") { header = T.line l, get = .line >> String.fromInt } |> Grid.width 84
        , Grid.choice Ids.string (column "type") { header = head "type", options = List.map (\k -> Select.option k (Copy.issueType l k)) [ "epic", "story", "task", "bug" ], get = .kind, set = \v r -> { r | kind = v } } |> Grid.required |> Grid.width 104
        , Grid.choice Ids.string (column "priority") { header = head "priority", options = List.map (\p -> Select.option p (Copy.priorityName l p)) [ "low", "medium", "high", "urgent" ], get = .priority, set = \v r -> { r | priority = v } } |> Grid.required |> Grid.width 112
        , Grid.choice Ids.string (column "status") { header = head "status", options = List.map (\s -> Select.option s.key s.name) preview.statuses, get = .status, set = \v r -> { r | status = v } } |> Grid.width 128
        , Grid.number (column "estimate") { header = head "estimate", get = .estimate >> Maybe.map toFloat, set = \v r -> { r | estimate = Maybe.map round v } } |> Grid.whole |> Grid.range 0 100 |> Grid.width 96
        , Grid.choice Ids.int (column "assigneeId") { header = head "assigneeId", options = List.map (\p -> Select.option p.id p.name) preview.people, get = .assignee, set = \v r -> { r | assignee = v } } |> Grid.width 144
        , Grid.text (column "labels") { header = head "labels", get = .labels, set = \v r -> { r | labels = v } }
        , Grid.date (column "startDate") { header = head "startDate", get = .startDate, set = \v r -> { r | startDate = v } } |> Grid.width 120
        , Grid.date (column "dueDate") { header = head "dueDate", get = .dueDate, set = \v r -> { r | dueDate = v } } |> Grid.width 120
        , Grid.computed (column "sameAs") { header = T.sameAs l, get = .sameAs } |> Grid.width 128
        ]
    ]
        ++ (if List.length rows > 100 then
                [ Grid.virtual ]

            else
                []
           )


{-| A new grid over the preview's rows, with the unread texts in their cells and the server's problems.

KLAR GAP: the documented way for an import is an empty cell with the text quoted in a `Grid.rejected` problem,
but that problem stays as long as the cell is empty, and an empty assignee, estimate, status or date is a
right answer here. `setCells` puts the text in the cell, so that deleting it answers the problem; the price is
that the footer counts the texts as changed cells and that Mod+Z takes them out.

-}
begin : Context -> Preview -> Grid.State Int
begin ctx preview =
    let
        all =
            attributes ctx preview preview.rows

        unread =
            List.concatMap (\row -> Dict.toList row.unread |> List.map (\( field, text ) -> { id = row.line, column = Grid.columnId field, text = text })) preview.rows
    in
    Grid.init "import-grid"
        |> Grid.setCells all unread
        |> Grid.rejected all
            (List.concatMap
                (\row ->
                    Dict.toList row.problems
                        |> List.filter (\( field, _ ) -> not (Dict.member field row.unread))
                        |> List.map (\( field, text ) -> { row = row, column = Grid.columnId field, problem = text })
                )
                preview.rows
            )


{-| The rows as they are sent: those the person changed.
-}
changes : Context -> Preview -> List Row -> Grid.State Int -> List Row
changes ctx preview rows state =
    Grid.changes (attributes ctx preview rows) state |> List.map .after


{-| The problems of a refused import, `rows.<line>.<field>`, on the cells of the rows as they were sent. The
second answer holds the ones that name no cell.
-}
reject : Context -> Preview -> List Row -> Dict String String -> Grid.State Int -> ( Grid.State Int, List String )
reject ctx preview rows problems state =
    let
        edited =
            changes ctx preview rows state |> List.map (\row -> ( row.line, row )) |> Dict.fromList

        sent =
            List.map (\row -> ( row.line, Dict.get row.line edited |> Maybe.withDefault row )) rows |> Dict.fromList

        place ( name, text ) =
            case String.split "." name of
                [ "rows", line, field ] ->
                    String.toInt line
                        |> Maybe.andThen (\n -> Dict.get n sent)
                        |> Maybe.map (\row -> Ok { row = row, column = Grid.columnId field, problem = text })
                        |> Maybe.withDefault (Err text)

                _ ->
                    Err text

        placed =
            List.map place (Dict.toList problems)
    in
    ( Grid.rejected (attributes ctx preview rows) (List.filterMap Result.toMaybe placed) state
    , List.filterMap
        (\result ->
            case result of
                Err text ->
                    Just text

                Ok _ ->
                    Nothing
        )
        placed
    )
