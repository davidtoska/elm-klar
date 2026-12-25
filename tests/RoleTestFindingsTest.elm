module RoleTestFindingsTest exposing (suite)

{-| Small faults that the role test of the ten example applications found, one case each.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Chart as Chart
import Klar.Date as Date exposing (Date)
import Klar.Diff as Diff
import Klar.FileDrop as FileDrop
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Kanban as Kanban
import Klar.Locale as Locale
import Klar.NotificationCenter as NotificationCenter
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.Settings as Settings
import Klar.TimeGrid as TimeGrid
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


suite : Test
suite =
    describe "What the role test found"
        [ describe "FilterBar.matchCount"
            [ test "one row is one match" <|
                \_ -> count [ FilterBar.matchCount (Remote.Loaded 1) ] |> Expect.all [ Query.has [ S.text " match" ], Query.hasNot [ S.text " matches" ] ]
            , test "none and several are matches" <|
                \_ ->
                    Expect.all
                        [ \_ -> count [ FilterBar.matchCount (Remote.Loaded 0) ] |> Query.has [ S.text " matches" ]
                        , \_ -> count [ FilterBar.matchCount (Remote.Loaded 2) ] |> Query.has [ S.text " matches" ]
                        ]
                        ()
            , test "of a total, the total decides" <|
                \_ -> count [ FilterBar.matchCount (Remote.Loaded 1), FilterBar.totalCount 3000 ] |> Query.has [ S.text " of 3,000 matches" ]
            , test "in Norwegian the word is the same" <|
                \_ -> count [ FilterBar.matchCount (Remote.Loaded 1), FilterBar.settings (Settings.withLocale Locale.nb Settings.default) ] |> Query.has [ S.text " treff" ]
            ]
        , describe "Kanban.disabled"
            [ test "a board nobody can move cards on does not tell how to move them" <|
                \_ -> board True |> Expect.all [ Query.hasNot [ S.text howTo ], Query.has [ S.text "Cards cannot be moved now." ] ]
            , test "a movable board does" <|
                \_ -> board False |> Query.has [ S.text howTo ]
            ]
        , describe "The help of a TimeGrid"
            [ test "does not promise Enter without onOpen" <|
                \_ -> grid [] |> Expect.all [ Query.hasNot [ S.text "Enter opens" ], Query.has [ S.text "Enter starts a new event" ] ]
            , test "says it with onOpen" <|
                \_ -> grid [ TimeGrid.onOpen Open ] |> Query.has [ S.text "Enter opens, Space picks one up" ]
            , test "a read-only grid promises neither" <|
                \_ ->
                    grid [ TimeGrid.readOnly True ]
                        |> Expect.all
                            [ Query.hasNot [ S.text "Enter opens" ], Query.hasNot [ S.text "Enter starts" ], Query.hasNot [ S.text "Space picks" ] ]
            ]
        , describe "Diff.lines of two texts without a last line end"
            [ test "says so, as for a file" <|
                \_ -> diffOf "A\nB" "B\nA" |> Query.has [ S.text noNewline ]
            , test "says nothing when the application ends both, as the docs of lines tell" <|
                \_ -> diffOf "A\nB\n" "B\nA\n" |> Query.hasNot [ S.text noNewline ]
            ]
        , describe "The axis of Chart.dates"
            [ test "has the year when the dates are years apart" <|
                \_ -> dates [ day 2021 7 10, day 2024 4 13 ] |> Query.has [ S.text "2021-07-10" ]
            , test "is short within a year" <|
                \_ -> dates [ day 2024 4 12, day 2024 4 13 ] |> Query.has [ S.text "12 Apr" ]
            ]
        , test "NotificationCenter: the button that marks all as read keeps the focus when it is done" <|
            \_ ->
                NotificationCenter.view [ NotificationCenter.onReadAll identity ] { label = "Notifications", ids = Ids.string, items = Remote.Loaded [ NotificationCenter.notification { id = "a", title = "Paid", body = "", at = Time.millisToPosix 0, unread = False } ] }
                    |> Query.fromHtml
                    |> Query.find [ S.tag "button", S.containing [ S.text "Mark loaded as read" ] ]
                    |> Expect.all [ Query.has [ S.attribute (Attr.attribute "aria-disabled" "true") ], Query.has [ S.disabled False ] ]
        , describe "UploadQueue with a refused file beside accepted ones"
            [ test "the refused files alone come in a second message, which the first makes void" <|
                \_ ->
                    let
                        ( fromField, fromZone ) =
                            choose [ good, bad ] (FileDrop.init "files")

                        once =
                            FileDrop.init "files" |> after fromField
                    in
                    Expect.all
                        [ \_ -> FileDrop.values once |> Expect.equal [ good ]
                        , \_ -> FileDrop.rejected once |> List.map Tuple.first |> Expect.equal [ bad ]
                        , \_ -> once |> after fromZone |> Expect.equal once
                        , \_ -> FileDrop.init "files" |> after fromZone |> FileDrop.values |> Expect.equal []
                        , \_ -> FileDrop.init "files" |> after fromZone |> FileDrop.rejected |> List.map Tuple.first |> Expect.equal [ bad ]
                        ]
                        ()
            , test "a choice with nothing to set aside is one message" <|
                \_ ->
                    Expect.all
                        [ \_ -> choose [ good ] (FileDrop.init "files") |> Tuple.second |> Expect.err
                        , \_ -> choose [ bad ] (FileDrop.init "files") |> Tuple.second |> Expect.err
                        ]
                        ()
            , test "a refused file that is chosen again is judged again, in its old place" <|
                \_ ->
                    let
                        chosen =
                            FileDrop.init "files" |> after (choose [ bad ] (FileDrop.init "files") |> Tuple.first)
                    in
                    chosen
                        |> after (choose [ bad ] chosen |> Tuple.first)
                        |> FileDrop.rejected
                        |> List.map (Tuple.mapSecond FileDrop.isWrongType)
                        |> Expect.equal [ ( bad, True ) ]
            ]
        ]


howTo : String
howTo =
    "Choose a move button. Arrow keys choose a stage and position; Enter confirms, Escape or Tab cancels. Destination controls also work with a pointer."


count : List (FilterBar.Attribute String ()) -> Query.Single ()
count attributes =
    FilterBar.view (always ()) (FilterBar.fields [ Rule.textField "name" "Name" identity ] :: attributes) (FilterBar.init "filters")
        |> Query.fromHtml
        |> Query.find [ S.class "klar-rule-count" ]


board : Bool -> Query.Single ()
board disabled =
    Kanban.view (always ())
        [ Kanban.disabled disabled ]
        { label = "Orders"
        , columns = Remote.Loaded [ Kanban.column "new" "New" [ "Order 1" ] ]
        , columnIds = Ids.string
        , cardIds = Ids.string
        , cardId = identity
        , title = identity
        , content = always (Html.text "")
        }
        (Kanban.init "board")
        |> Query.fromHtml
        |> Query.find [ S.id "board-help" ]


good : FileDrop.FileInfo
good =
    { name = "door.png", size = 1200, mime = "image/png" }


bad : FileDrop.FileInfo
bad =
    { name = "notes.txt", size = 12, mime = "text/plain" }


{-| The two messages of one choice: the input's own, and the one its wrapper sends as the event bubbles.
-}
choose : List FileDrop.FileInfo -> FileDrop.State -> ( Result String FileDrop.Msg, Result String FileDrop.Msg )
choose incoming state =
    let
        html =
            FileDrop.view identity [ FileDrop.multiple, FileDrop.accept [ "image/*" ] ] state |> Query.fromHtml

        file info =
            Encode.object [ ( "name", Encode.string info.name ), ( "size", Encode.int info.size ), ( "type", Encode.string info.mime ) ]

        event =
            Event.custom "change" (Encode.object [ ( "target", Encode.object [ ( "files", Encode.list file incoming ) ] ) ])
    in
    ( html |> Query.find [ S.tag "input" ] |> Event.simulate event |> Event.toResult
    , html |> Query.find [ S.class "klar-filedrop" ] |> Event.simulate event |> Event.toResult
    )


after : Result String FileDrop.Msg -> FileDrop.State -> FileDrop.State
after sent state =
    case sent of
        Ok message ->
            FileDrop.update message state |> Tuple.first

        Err _ ->
            state


type GridMsg
    = Open String
    | Inside TimeGrid.Msg


grid : List (TimeGrid.Attribute String GridMsg) -> Query.Single GridMsg
grid attributes =
    TimeGrid.init "grid"
        |> TimeGrid.showDate (day 2024 4 12)
        |> TimeGrid.view Inside attributes
        |> Query.fromHtml


noNewline : String
noNewline =
    "No newline at end of file"


diffOf : String -> String -> Query.Single msg
diffOf old new =
    Diff.viewStatic [] (Diff.lines [] old new) |> Query.fromHtml


dates : List Date -> Query.Single msg
dates days =
    Chart.line [ Chart.dates days ] [ Chart.series "Level" (List.map (Date.toEpochDay >> toFloat) days) ]
        |> Query.fromHtml
        |> Query.find [ S.class "klar-chart__x" ]


day : Int -> Int -> Int -> Date
day year month number =
    Date.fromParts year month number |> Maybe.withDefault (Date.fromEpochDay 0)
