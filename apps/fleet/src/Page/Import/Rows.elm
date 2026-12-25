module Page.Import.Rows exposing (problems, ready, timeText, weightText)

{-| The rows of a batch as they are read: what is wrong with those that cannot be imported, and the table
of those that can. A cell is the text of the file or what was typed in the grid; the table shows a day, a
time and a weight in the reader's form, so a corrected row looks like the others.
-}

import Api.Import as Import exposing (Row)
import Context exposing (Context)
import Copy.Import as Words
import Dict
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Table as Table
import Klar.Text as Text
import Page.Import.Grid as ImportGrid


{-| What is wrong, row by row, in full; past twenty rows the file of problems has the rest.
-}
problems : Context -> List Row -> Html msg
problems ctx rows =
    let
        shown =
            List.take 20 rows
    in
    Layout.stack [ Layout.gap 1 ]
        (List.map Text.paragraph <|
            List.map
                (\row ->
                    Words.word ctx.locale "line"
                        ++ " "
                        ++ String.fromInt row.line
                        ++ ": "
                        ++ (Dict.toList row.problems |> List.map (\( field, text ) -> Words.word ctx.locale field ++ ": " ++ text) |> String.join " ")
                )
                shown
                ++ (if List.length rows > 20 then
                        [ Words.more ctx.locale (List.length rows - 20) ]

                    else
                        []
                   )
        )


{-| "08.00" of a Norwegian file and "08:00" are the same time.
-}
timeText : String -> String
timeText =
    String.replace "." ":"


{-| The number as the reader writes it; a text that is no number stays as it is.
-}
weightText : Locale -> String -> String
weightText locale stored =
    Import.toNumber stored |> Maybe.map (Format.decimalUpTo locale 3) |> Maybe.withDefault stored


ready : Context -> (Table.Msg -> msg) -> Table.State Int -> List Row -> Html msg
ready ctx toMsg table rows =
    let
        word =
            Words.word ctx.locale

        col name get attributes =
            Table.text (Table.columnId name) (word name) get attributes
    in
    Table.view toMsg
        [ Table.rowId Ids.int .line
        , Table.rowLabel .recipientName
        , Table.remote (Remote.Loaded rows)
        , Table.columns
            [ Table.int (Table.columnId "line") (word "line") .line []
            , col "recipientName" .recipientName [ Table.minWidth 150 ]
            , col "address"
                (\r ->
                    r.street
                        ++ ", "
                        ++ r.postalCode
                        ++ (if r.newAddress then
                                " (" ++ word "new" ++ ")"

                            else
                                ""
                           )
                )
                [ Table.minWidth 220 ]
            , Table.maybeDate (Table.columnId "dueOn") (word "dueOn") (.dueOn >> ImportGrid.day) []
            , col "window" (\r -> timeText r.windowFrom ++ " – " ++ timeText r.windowTo) []
            , col "weight" (.weight >> weightText ctx.locale) []
            , col "parcels" .parcels []
            , col "reference" .reference []
            ]
        , Table.searchable
        , Table.searchPlaceholder (word "searchRows")
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.ariaLabel (word "validRows")
        , Table.emptyState [ EmptyState.title (word "noValid"), EmptyState.description (word "noValidBody") ]
        , Table.noMatchState [ EmptyState.title (word "noValid") ]
        , Table.settings ctx.settings
        ]
        table
