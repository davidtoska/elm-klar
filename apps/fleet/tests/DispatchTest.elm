module DispatchTest exposing (suite)

import Api.Board as Board
import Copy.Dispatch as Words
import Expect
import Klar.Kanban as Kanban
import Klar.Locale as Locale
import Page.Dispatch.Columns as Columns
import Test exposing (Test, describe, test)


route : Int -> String -> String -> Board.Route
route id code status =
    { id = id
    , code = code
    , driverName = Nothing
    , plate = Nothing
    , status = status
    , version = 1
    , stopsTotal = 0
    , stopsDone = 0
    , lateMin = 0
    , slackMin = Nothing
    , loadPct = 0
    , lateStops = 0
    , hardViolations = 0
    , shiftStatus = Nothing
    }


data : Board.Data
data =
    { date = "2026-12-13"
    , depotId = 1
    , depotName = "Oslo"
    , loadingBays = 3
    , columns =
        [ ( "draft", [] )
        , ( "published", [ route 1 "OSL-1" "published" ] )
        , ( "loading", [ route 2 "OSL-2" "loading" ] )
        , ( "out", [] )
        , ( "completed", [] )
        ]
    , unassigned = []
    , open = []
    }


suite : Test
suite =
    describe "dispatch board"
        [ test "the board offers the moves of the route state machine and no others" <|
            \_ ->
                Expect.equal
                    [ Columns.allowed "draft" "published"
                    , Columns.allowed "published" "loading"
                    , Columns.allowed "loading" "out"
                    , Columns.allowed "out" "completed"
                    , Columns.allowed "published" "draft"
                    , Columns.allowed "published" "out"
                    , Columns.allowed "draft" "loading"
                    , Columns.allowed "completed" "out"
                    , Columns.allowed "loading" "loading"
                    ]
                    [ True, True, True, True, True, False, False, False, False ]
        , test "a column of board B names its route and a route column id reads back" <|
            \_ ->
                Expect.equal ( Just 12, Nothing, Nothing )
                    ( Columns.parseRoute (Columns.routeColumnId 12), Columns.parseRoute Columns.unassignedId, Columns.parseRoute "route-x" )
        , test "board A has the five statuses in order and holds the cards of each" <|
            \_ ->
                Expect.equal [ 0, 1, 1, 0, 0 ]
                    (Columns.routeColumns Locale.en data |> List.map (Kanban.cards >> List.length))
        , test "the title of a route column carries free capacity and slack" <|
            \_ ->
                Expect.equal
                    [ "OSL-3 - 412 kg free - 25 min slack", "OSL-4 - no vehicle" ]
                    [ Words.columnTitle Locale.en "OSL-3" (Just 412000) (Just 25), Words.columnTitle Locale.en "OSL-4" Nothing Nothing ]
        , test "a refused move reads in both languages" <|
            \_ ->
                Expect.equal
                    [ "Route OSL-1 is published and cannot go to out.", "Rute OSL-1 er publisert og kan ikke gå til ute." ]
                    [ Words.refusedMove Locale.en "OSL-1" "published" "out", Words.refusedMove Locale.nb "OSL-1" "published" "out" ]
        , test "the toast of an insert names the position, the minutes and the late stops" <|
            \_ ->
                Expect.equal "Inserted NF-1 on OSL-3 as stop 7, +6 min, 0 late"
                    (Words.addedMessage Locale.en "NF-1" "OSL-3" 7 6 0)
        ]
