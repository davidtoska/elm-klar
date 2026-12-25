module RoleTestFindingsTest exposing (suite)

{-| Small faults that the role test of the ten example applications found, one case each.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.FileDrop as FileDrop
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Kanban as Kanban
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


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
