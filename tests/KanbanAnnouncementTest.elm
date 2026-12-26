module KanbanAnnouncementTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)


type CardId
    = CardId Int


type StageId
    = Todo
    | Doing
    | Done


type alias Card =
    { id : CardId, title : String }


cardIds : Ids CardId
cardIds =
    Ids.make { toKey = \(CardId n) -> String.fromInt n, fromKey = String.toInt >> Maybe.map CardId }


stageIds : Ids StageId
stageIds =
    Ids.list
        (\stage ->
            case stage of
                Todo ->
                    "todo"

                Doing ->
                    "doing"

                Done ->
                    "done"
        )
        [ Todo, Doing, Done ]


first : Card
first =
    { id = CardId 1, title = "Order 1" }


second : Card
second =
    { id = CardId 2, title = "Order 2" }


third : Card
third =
    { id = CardId 3, title = "Order 3" }


withCap : Int -> Kanban.Column StageId Card -> Kanban.Column StageId Card
withCap maximum col =
    Kanban.limit maximum |> Maybe.map (\cap -> Kanban.withLimit cap col) |> Maybe.withDefault col


board : List (Kanban.Column StageId Card)
board =
    [ Kanban.column Todo "To do" [ first, second ], Kanban.column Doing "In progress" [ third ], Kanban.column Done "Done" [] ]


limited : List (Kanban.Column StageId Card)
limited =
    [ Kanban.column Todo "To do" [ first, second ], withCap 1 (Kanban.column Doing "In progress" [ third ]), Kanban.column Done "Done" [] ]


widgetIn : Locale -> List (Kanban.Column StageId Card) -> Kanban.State -> Html Kanban.Msg
widgetIn loc columns state =
    Kanban.view identity
        [ Kanban.settings (Settings.withLocale loc Settings.default) ]
        { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        state


sendIn : Locale -> List Selector -> ( String, Encode.Value ) -> List (Kanban.Column StageId Card) -> Kanban.State -> Result String Kanban.State
sendIn loc selectors event columns state =
    widgetIn loc columns state |> Query.fromHtml |> Query.find selectors |> Event.simulate event |> Event.toResult |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ) ])


handle : List Selector
handle =
    [ S.id "board-move-1" ]


{-| Picks card 1 and presses the keys in order, in the given language.
-}
pressIn : Locale -> List (Kanban.Column StageId Card) -> List String -> Result String Kanban.State
pressIn loc columns keys =
    List.foldl (\name acc -> Result.andThen (sendIn loc handle (key name) columns) acc)
        (sendIn loc handle Event.click columns (Kanban.init "board"))
        keys


press : List (Kanban.Column StageId Card) -> List String -> Result String Kanban.State
press =
    pressIn Locale.en


{-| The polite status region (the first one on the board) contains the text.
-}
says : Locale -> List (Kanban.Column StageId Card) -> String -> Result String Kanban.State -> Expect.Expectation
says loc columns text result =
    case result of
        Ok state ->
            widgetIn loc columns state
                |> Query.fromHtml
                |> Query.findAll [ S.attribute (Attr.attribute "role" "status"), S.attribute (Attr.attribute "aria-live" "polite") ]
                |> Query.first
                |> Query.has [ S.text text ]

        Err problem ->
            Expect.fail problem


suite : Test
suite =
    describe "Klar.Kanban announcements and refused moves"
        [ test "picking a card names its stage and place" <|
            \_ -> press board [] |> says Locale.en board "Order 1 selected for moving from To do, position 1 of 2."
        , test "a proposed place counts the destination" <|
            \_ -> press board [ "ArrowDown" ] |> says Locale.en board "Proposed: To do, position 2 of 2."
        , test "moving into another stage counts the room after insertion" <|
            \_ -> press board [ "ArrowRight" ] |> says Locale.en board "Proposed: In progress, position 1 of 2."
        , test "a full stage passed over is named" <|
            \_ -> press limited [ "ArrowRight" ] |> says Locale.en limited "Proposed: Done, position 1 of 1. Skipped full stages: In progress."
        , test "no open stage in a direction names the full ones" <|
            \_ ->
                let
                    blocked =
                        [ Kanban.column Todo "To do" [ first, second ], withCap 1 (Kanban.column Doing "In progress" [ third ]) ]
                in
                press blocked [ "ArrowRight" ] |> says Locale.en blocked "No available stage in that direction. Skipped full stages: In progress."
        , test "Escape says where the card stays" <|
            \_ -> press board [ "ArrowDown", "ArrowRight", "Escape" ] |> says Locale.en board "Move cancelled. Order 1 stays in To do, position 1 of 2."
        , test "Tab says where the card stays" <|
            \_ -> press board [ "ArrowRight", "Tab" ] |> says Locale.en board "Order 1 stays in To do, position 1 of 2."
        , test "Escape after moving away produces no request" <|
            \_ ->
                press board [ "ArrowRight" ]
                    |> Result.andThen (\before -> sendIn Locale.en handle (key "Escape") board before |> Result.map (\after -> Kanban.move cardIds stageIds before after))
                    |> Expect.equal (Ok Nothing)
        , test "confirming the starting place sends nothing and says so" <|
            \_ ->
                press board [ "ArrowDown", "ArrowUp" ]
                    |> Result.andThen
                        (\before ->
                            sendIn Locale.en handle (key "Enter") board before
                                |> Result.map (\after -> ( Kanban.move cardIds stageIds before after |> Maybe.map Kanban.cardId, after ))
                        )
                    |> (\result ->
                            Expect.all
                                [ \r -> Result.map Tuple.first r |> Expect.equal (Ok Nothing)
                                , \r -> Result.map Tuple.second r |> says Locale.en board "Order 1 stays where it was. Nothing was moved."
                                ]
                                result
                       )
        , test "a real move is still a request" <|
            \_ ->
                press board [ "ArrowDown" ]
                    |> Result.andThen (\before -> sendIn Locale.en handle (key "Enter") board before |> Result.map (\after -> Kanban.move cardIds stageIds before after |> Maybe.map Kanban.position))
                    |> Expect.equal (Ok (Just 1))
        , test "a move that the application takes back is withdrawn in words, and nothing else changes" <|
            \_ ->
                let
                    sent =
                        press board [ "ArrowRight" ] |> Result.andThen (sendIn Locale.en handle (key "Enter") board)

                    back =
                        Result.map Kanban.withdraw sent
                in
                Expect.all
                    [ \_ -> says Locale.en board "Order 1: move requested to In progress, position 1" sent
                    , \_ -> says Locale.en board "Move cancelled. Order 1 stays in To do, position 1 of 2." back
                    , \_ -> Result.map2 (Kanban.move cardIds stageIds) sent back |> Expect.equal (Ok Nothing)
                    , \_ -> Expect.equal back (Result.map Kanban.withdraw back)
                    , \_ -> Expect.equal (press board [ "ArrowRight" ]) (Result.map Kanban.withdraw (press board [ "ArrowRight" ]))
                    ]
                    ()
        , test "a refused destination names the full stage" <|
            \_ ->
                press limited []
                    |> Result.andThen
                        (\state ->
                            widgetIn Locale.en limited state
                                |> Query.fromHtml
                                |> Query.findAll [ S.tag "select" ]
                                |> Query.first
                                |> Event.simulate (Event.input "doing")
                                |> Event.toResult
                                |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)
                        )
                    |> says Locale.en limited "In progress: The destination has reached its work-in-progress limit."
        , test "the destination list shows the limit and marks a full stage" <|
            \_ ->
                press limited []
                    |> Result.map (widgetIn Locale.en limited >> Query.fromHtml >> Query.find [ S.tag "option", S.disabled True ] >> Query.has [ S.text "In progress (1 / 1, full)" ])
                    |> Result.withDefault (Expect.fail "Could not open move controls")
        , test "Norwegian: picking a card" <|
            \_ -> pressIn Locale.nb board [] |> says Locale.nb board "Order 1 er valgt for flytting fra To do, plassering 1 av 2."
        , test "Norwegian: a skipped full stage" <|
            \_ -> pressIn Locale.nb limited [ "ArrowRight" ] |> says Locale.nb limited "Hoppet over fulle kolonner: In progress."
        , test "Norwegian: cancelling" <|
            \_ -> pressIn Locale.nb board [ "Escape" ] |> says Locale.nb board "Flytting avbrutt. Order 1 blir i To do, plassering 1 av 2."
        ]
