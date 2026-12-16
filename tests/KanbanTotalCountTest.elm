module KanbanTotalCountTest exposing (suite)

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
import Test.Html.Selector as S


type CardId
    = CardId Int


type StageId
    = Todo
    | Doing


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
        )
        [ Todo, Doing ]


first : Card
first =
    { id = CardId 1, title = "Order 1" }


second : Card
second =
    { id = CardId 2, title = "Order 2" }


widgetIn : Locale -> List (Kanban.Column StageId Card) -> Kanban.State -> Html Kanban.Msg
widgetIn loc columns state =
    Kanban.view identity
        [ Kanban.settings (Settings.withLocale loc Settings.default) ]
        { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        state


widget : List (Kanban.Column StageId Card) -> Html Kanban.Msg
widget columns =
    widgetIn Locale.en columns (Kanban.init "board")


{-| The section of the In progress column.
-}
doing : Html msg -> Query.Single msg
doing html =
    html |> Query.fromHtml |> Query.find [ S.class "klar-kanban__column", S.containing [ S.text "In progress" ] ]


cut : Int -> List Card -> Kanban.Column StageId Card
cut total items =
    Kanban.column Doing "In progress" items |> Kanban.withTotalCount total


third : Card
third =
    { id = CardId 3, title = "Order 3" }


capped : Int -> Kanban.Column StageId Card -> Kanban.Column StageId Card
capped maximum col =
    Kanban.limit maximum |> Maybe.map (\cap -> Kanban.withLimit cap col) |> Maybe.withDefault col


send : List S.Selector -> ( String, Encode.Value ) -> List (Kanban.Column StageId Card) -> Kanban.State -> Result String Kanban.State
send selectors event columns state =
    widgetIn Locale.en columns state |> Query.fromHtml |> Query.find selectors |> Event.simulate event |> Event.toResult |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)


inputAt : Int -> String -> List (Kanban.Column StageId Card) -> Kanban.State -> Result String Kanban.State
inputAt index value columns state =
    widgetIn Locale.en columns state |> Query.fromHtml |> Query.findAll [ S.tag "select" ] |> Query.index index |> Event.simulate (Event.input value) |> Event.toResult |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)


{-| Moves card `card` to `target` at position `at` through the "Move to…" panel and applies the move.
-}
moveCard : Int -> String -> Int -> List (Kanban.Column StageId Card) -> Result String (List (Kanban.Column StageId Card))
moveCard card target at columns =
    send [ S.id ("board-move-" ++ String.fromInt card) ] Event.click columns (Kanban.init "board")
        |> Result.andThen (inputAt 0 target columns)
        |> Result.andThen (inputAt 1 (String.fromInt at) columns)
        |> Result.andThen
            (\before ->
                send [ S.tag "button", S.containing [ S.text "Move here" ] ] Event.click columns before
                    |> Result.andThen (\after -> Kanban.move cardIds stageIds before after |> Result.fromMaybe "No move request")
            )
        |> Result.andThen (\change -> Kanban.applyMove cardIds stageIds .id change columns |> Result.mapError (Kanban.problemText Locale.en))


{-| The In progress column after the result, checked by the expectations.
-}
doingAfter : List (Query.Single Kanban.Msg -> Expect.Expectation) -> Result String (List (Kanban.Column StageId Card)) -> Expect.Expectation
doingAfter checks result =
    case result of
        Ok columns ->
            widget columns |> doing |> Expect.all checks

        Err problem ->
            Expect.fail problem


suite : Test
suite =
    describe "Kanban.withTotalCount"
        [ test "the header count is the server's total and the column ends with how many more there are" <|
            \_ ->
                widget [ Kanban.column Todo "To do" [], cut 40 [ second ] ]
                    |> doing
                    |> Expect.all
                        [ Query.find [ S.class "klar-kanban__count" ] >> Query.has [ S.text "40" ]
                        , Query.find [ S.class "klar-kanban__unloaded" ] >> Query.has [ S.text "39 more cards not loaded (1 of 40 loaded)" ]
                        ]
        , test "one card not loaded is said in the singular" <|
            \_ ->
                widget [ Kanban.column Todo "To do" [], cut 2 [ second ] ]
                    |> doing
                    |> Query.find [ S.class "klar-kanban__unloaded" ]
                    |> Query.has [ S.text "1 more card not loaded (1 of 2 loaded)" ]
        , test "a card moved out of a cut column lowers its count by one; the cards not loaded stay the same" <|
            \_ ->
                moveCard 1 "todo" 0 [ Kanban.column Todo "To do" [], cut 40 [ first, second ] ]
                    |> doingAfter
                        [ Query.find [ S.class "klar-kanban__count" ] >> Query.has [ S.text "39" ]
                        , Query.find [ S.class "klar-kanban__unloaded" ] >> Query.has [ S.text "38 more cards not loaded (1 of 39 loaded)" ]
                        ]
        , test "a card moved into a cut column raises its count, and the WIP limit then refuses the next" <|
            \_ ->
                let
                    after =
                        moveCard 1 "doing" 0 [ Kanban.column Todo "To do" [ first, second ], cut 4 [ third ] |> capped 5 ]
                in
                Expect.all
                    [ doingAfter
                        [ Query.find [ S.class "klar-kanban__count" ] >> Query.has [ S.text "5 / 5" ]
                        , Query.has [ S.text "WIP limit reached" ]
                        , Query.find [ S.class "klar-kanban__unloaded" ] >> Query.has [ S.text "3 more cards not loaded (2 of 5 loaded)" ]
                        ]
                    , \result ->
                        case result |> Result.andThen (\columns -> send [ S.id "board-move-2" ] Event.click columns (Kanban.init "board") |> Result.map (\state -> widgetIn Locale.en columns state)) of
                            Ok html ->
                                html |> Query.fromHtml |> Query.find [ S.tag "option", S.attribute (Attr.value "doing") ] |> Query.has [ S.attribute (Attr.disabled True) ]

                            Err problem ->
                                Expect.fail problem
                    ]
                    after
        , test "Norwegian" <|
            \_ ->
                widgetIn Locale.nb [ Kanban.column Todo "To do" [], cut 40 [ second ] ] (Kanban.init "board")
                    |> doing
                    |> Query.find [ S.class "klar-kanban__unloaded" ]
                    |> Query.has [ S.text "39 kort til er ikke lastet (1 av 40 lastet)" ]
        , test "a total at or below the cards given says nothing" <|
            \_ ->
                widget [ Kanban.column Todo "To do" [], cut 1 [ second ] ]
                    |> doing
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-kanban__unloaded" ] >> Query.count (Expect.equal 0)
                        , Query.find [ S.class "klar-kanban__count" ] >> Query.has [ S.text "1" ]
                        ]
        , test "a cut column with no cards given says how many there are, not \"No cards\"" <|
            \_ ->
                widget [ Kanban.column Todo "To do" [], cut 3 [] ]
                    |> doing
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-kanban__empty" ] >> Query.count (Expect.equal 0)
                        , Query.find [ S.class "klar-kanban__unloaded" ] >> Query.has [ S.text "3 more cards not loaded (0 of 3 loaded)" ]
                        ]
        , test "a column still loading shows no count and no line" <|
            \_ ->
                widget [ Kanban.column Todo "To do" [], Kanban.remoteColumn Doing "In progress" Remote.Loading |> Kanban.withTotalCount 40 ]
                    |> doing
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-kanban__unloaded" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ S.class "klar-kanban__count" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the total counts against the WIP limit: the column is full and refuses a card" <|
            \_ ->
                let
                    columns =
                        [ Kanban.column Todo "To do" [ first ]
                        , Kanban.limit 5 |> Maybe.map (\cap -> cut 5 [ second ] |> Kanban.withLimit cap) |> Maybe.withDefault (cut 5 [ second ])
                        ]
                in
                case widget columns |> Query.fromHtml |> Query.find [ S.id "board-move-1" ] |> Event.simulate Event.click |> Event.toResult of
                    Ok msg ->
                        widgetIn Locale.en columns (Kanban.update msg (Kanban.init "board") |> Tuple.first)
                            |> Query.fromHtml
                            |> Expect.all
                                [ Query.find [ S.class "klar-kanban__column", S.containing [ S.text "In progress" ] ] >> Query.has [ S.text "WIP limit reached" ]
                                , Query.find [ S.tag "option", S.attribute (Attr.value "doing") ] >> Query.has [ S.attribute (Attr.disabled True) ]
                                ]

                    Err problem ->
                        Expect.fail problem
        ]
