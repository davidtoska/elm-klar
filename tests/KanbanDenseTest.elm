module KanbanDenseTest exposing (suite)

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


card : Int -> Card
card n =
    { id = CardId n, title = "Order " ++ String.fromInt n }


board : List (Kanban.Column StageId Card)
board =
    [ Kanban.column Todo "To do" [ card 1, card 2 ], Kanban.column Doing "In progress" [ card 3 ], Kanban.column Done "Done" [] ]


{-| 120 cards in To do: more than two pages of 50.
-}
long : List (Kanban.Column StageId Card)
long =
    [ Kanban.column Todo "To do" (List.map card (List.range 1 120)), Kanban.column Doing "In progress" [], Kanban.column Done "Done" [] ]


widgetIn : Locale -> List (Kanban.Column StageId Card) -> Kanban.State -> Html Kanban.Msg
widgetIn loc columns state =
    Kanban.view identity
        [ Kanban.settings (Settings.withLocale loc Settings.default) ]
        { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        state


widget : List (Kanban.Column StageId Card) -> Kanban.State -> Html Kanban.Msg
widget =
    widgetIn Locale.en


sendIn : Locale -> List Selector -> ( String, Encode.Value ) -> List (Kanban.Column StageId Card) -> Kanban.State -> Result String Kanban.State
sendIn loc selectors event columns state =
    widgetIn loc columns state |> Query.fromHtml |> Query.find selectors |> Event.simulate event |> Event.toResult |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)


send : List Selector -> ( String, Encode.Value ) -> List (Kanban.Column StageId Card) -> Kanban.State -> Result String Kanban.State
send =
    sendIn Locale.en


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ) ])


toggle : String -> List Selector
toggle stage =
    [ S.id ("board-toggle-" ++ stage) ]


handle : Int -> List Selector
handle n =
    [ S.id ("board-move-" ++ String.fromInt n) ]


showMore : List Selector
showMore =
    [ S.id "board-more-todo" ]


cardCount : List (Kanban.Column StageId Card) -> Result String Kanban.State -> Expect.Expectation
cardCount columns result =
    case result of
        Ok state ->
            widget columns state |> Query.fromHtml |> Query.findAll [ S.class "klar-kanban__card" ] |> Query.count (Expect.equal 50)

        Err problem ->
            Expect.fail problem


expectHtml : List (Kanban.Column StageId Card) -> (Query.Single Kanban.Msg -> Expect.Expectation) -> Result String Kanban.State -> Expect.Expectation
expectHtml columns check result =
    case result of
        Ok state ->
            widget columns state |> Query.fromHtml |> check

        Err problem ->
            Expect.fail problem


status : List Selector
status =
    [ S.attribute (Attr.attribute "role" "status"), S.attribute (Attr.attribute "aria-live" "polite") ]


start : Kanban.State
start =
    Kanban.init "board"


suite : Test
suite =
    describe "Klar.Kanban collapsed columns and long columns"
        [ describe "collapsing"
            [ test "an open column has a collapse button with aria-expanded" <|
                \_ ->
                    widget board start
                        |> Query.fromHtml
                        |> Query.find (toggle "todo")
                        |> Query.has [ S.attribute (Attr.attribute "aria-expanded" "true"), S.attribute (Attr.attribute "aria-label" "Collapse To do") ]
            , test "pressing it draws a strip with the title and count, and no cards" <|
                \_ ->
                    send (toggle "todo") Event.click board start
                        |> expectHtml board
                            (\html ->
                                Expect.all
                                    [ Query.find (toggle "todo") >> Query.has [ S.attribute (Attr.attribute "aria-expanded" "false"), S.text "To do", S.text "2", S.text " cards" ]
                                    , Query.findAll (handle 1) >> Query.count (Expect.equal 0)
                                    , Query.findAll (handle 3) >> Query.count (Expect.equal 1)
                                    ]
                                    html
                            )
            , test "the strip's button sits in the column heading" <|
                \_ ->
                    send (toggle "todo") Event.click board start
                        |> expectHtml board (Query.find [ S.class "klar-kanban__strip-heading" ] >> Query.has [ S.id "board-column-0" ])
            , test "pressing the strip opens the column again" <|
                \_ ->
                    send (toggle "todo") Event.click board start
                        |> Result.andThen (send (toggle "todo") Event.click board)
                        |> expectHtml board (Query.findAll (handle 1) >> Query.count (Expect.equal 1))
            , test "collapsedIds reads what the person collapsed" <|
                \_ ->
                    send (toggle "done") Event.click board start
                        |> Result.map (Kanban.collapsedIds stageIds)
                        |> Expect.equal (Ok [ Done ])
            , test "setCollapsedIds starts a board with columns collapsed" <|
                \_ ->
                    widget board (Kanban.setCollapsedIds stageIds [ Doing ] start)
                        |> Query.fromHtml
                        |> Query.findAll [ S.class "klar-kanban__column--collapsed" ]
                        |> Query.count (Expect.equal 1)
            , test "setCollapsedIds replaces the whole set" <|
                \_ ->
                    start
                        |> Kanban.setCollapsedIds stageIds [ Doing, Done ]
                        |> Kanban.setCollapsedIds stageIds [ Todo ]
                        |> Kanban.collapsedIds stageIds
                        |> Expect.equal [ Todo ]
            , test "a card still moves into a collapsed column with the keyboard" <|
                \_ ->
                    let
                        collapsed =
                            Kanban.setCollapsedIds stageIds [ Doing ] start
                    in
                    send (handle 1) Event.click board collapsed
                        |> Result.andThen (send (handle 1) (key "ArrowRight") board)
                        |> Result.andThen
                            (\before ->
                                send (handle 1) (key "Enter") board before
                                    |> Result.map (\after -> Kanban.move cardIds stageIds before after |> Maybe.map Kanban.target)
                            )
                        |> Expect.equal (Ok (Just Doing))
            , test "a collapsed column is offered in the Move to panel" <|
                \_ ->
                    send (handle 1) Event.click board (Kanban.setCollapsedIds stageIds [ Done ] start)
                        |> expectHtml board (Query.findAll [ S.tag "select" ] >> Query.first >> Query.has [ S.text "Done (0)" ])
            , test "the column of the card being moved stays open and cannot be collapsed" <|
                \_ ->
                    send (handle 1) Event.click board start
                        |> Result.map (Kanban.setCollapsedIds stageIds [ Todo ])
                        |> expectHtml board
                            (\html ->
                                Expect.all
                                    [ Query.findAll (handle 1) >> Query.count (Expect.equal 1)
                                    , Query.find (toggle "todo") >> Query.has [ S.disabled True ]
                                    ]
                                    html
                            )
            , test "Norwegian: the open column's button says the verb" <|
                \_ ->
                    widgetIn Locale.nb board start
                        |> Query.fromHtml
                        |> Query.find (toggle "todo")
                        |> Query.has [ S.attribute (Attr.attribute "aria-label" "Fold sammen To do") ]
            , test "Norwegian: the strip's tooltip" <|
                \_ ->
                    widgetIn Locale.nb board (Kanban.setCollapsedIds stageIds [ Todo ] start)
                        |> Query.fromHtml
                        |> Query.find (toggle "todo")
                        |> Query.has [ S.attribute (Attr.title "Vis kolonnen"), S.text " kort" ]
            ]
        , describe "long columns"
            [ test "a column with 120 cards draws the first 50" <|
                \_ -> cardCount long (Ok start)
            , test "the show more button says how many come next and how many are shown" <|
                \_ ->
                    widget long start
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-kanban__more" ]
                        |> Query.has [ S.text "Show 50 more", S.text "50 of 120 shown" ]
            , test "the count in the header stays the whole column" <|
                \_ ->
                    widget long start
                        |> Query.fromHtml
                        |> Query.findAll [ S.class "klar-kanban__count" ]
                        |> Query.first
                        |> Query.has [ S.text "120" ]
            , test "pressing it draws 50 more and says so" <|
                \_ ->
                    send showMore Event.click long start
                        |> expectHtml long
                            (\html ->
                                Expect.all
                                    [ Query.findAll [ S.class "klar-kanban__card" ] >> Query.count (Expect.equal 100)
                                    , Query.find status >> Query.has [ S.text "Showing 100 of 120 cards in To do." ]
                                    , Query.find showMore >> Query.has [ S.text "Show 20 more" ]
                                    ]
                                    html
                            )
            , test "after the last page the button is gone" <|
                \_ ->
                    send showMore Event.click long start
                        |> Result.andThen (send showMore Event.click long)
                        |> expectHtml long
                            (\html ->
                                Expect.all
                                    [ Query.findAll [ S.class "klar-kanban__card" ] >> Query.count (Expect.equal 120)
                                    , Query.findAll showMore >> Query.count (Expect.equal 0)
                                    , Query.find status >> Query.has [ S.text "Showing 120 of 120 cards in To do." ]
                                    ]
                                    html
                            )
            , test "a short column has no show more button" <|
                \_ ->
                    widget board start |> Query.fromHtml |> Query.findAll [ S.class "klar-kanban__more" ] |> Query.count (Expect.equal 0)
            , test "a card moved to the end of a long column is still drawn" <|
                \_ ->
                    let
                        moved =
                            send (handle 1) Event.click long start
                                |> Result.andThen (send (handle 1) (key "End") long)
                                |> Result.andThen
                                    (\before ->
                                        send (handle 1) (key "Enter") long before
                                            |> Result.map (\after -> ( after, Kanban.move cardIds stageIds before after ))
                                    )
                    in
                    case moved of
                        Ok ( after, Just change ) ->
                            case Kanban.applyMove cardIds stageIds .id change long of
                                Ok columns ->
                                    widget columns after
                                        |> Query.fromHtml
                                        |> Query.findAll (handle 1)
                                        |> Query.count (Expect.equal 1)

                                Err _ ->
                                    Expect.fail "move refused"

                        _ ->
                            Expect.fail "no move"
            , test "Norwegian: show more" <|
                \_ ->
                    widgetIn Locale.nb long start
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-kanban__more" ]
                        |> Query.has [ S.text "Vis 50 til", S.text "50 av 120 vist" ]
            , test "Norwegian: what was revealed" <|
                \_ ->
                    sendIn Locale.nb showMore Event.click long start
                        |> Result.map (widgetIn Locale.nb long >> Query.fromHtml >> Query.find status >> Query.has [ S.text "Viser 100 av 120 kort i To do." ])
                        |> Result.withDefault (Expect.fail "no click")
            ]
        ]
