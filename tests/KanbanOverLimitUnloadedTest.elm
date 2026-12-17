module KanbanOverLimitUnloadedTest exposing (suite)

{-| With `allowOverLimit True`, a column that is full only through its unloaded cards
(`withTotalCount`) can still be chosen as a place to move to; without it, it cannot.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Remote as Remote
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


columns : List (Kanban.Column StageId Card)
columns =
    [ Kanban.column Todo "To do" [ { id = CardId 1, title = "Order 1" } ]
    , Kanban.column Doing "In progress" [ { id = CardId 3, title = "Order 3" } ]
        |> Kanban.withTotalCount 5
        |> (\col -> Kanban.limit 5 |> Maybe.map (\cap -> Kanban.withLimit cap col) |> Maybe.withDefault col)
    ]


board : Bool -> Kanban.State -> Html Kanban.Msg
board override state =
    Kanban.view identity
        [ Kanban.allowOverLimit override ]
        { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        state


{-| The "Move to" panel of card 1 is open: the option for the full column.
-}
doingOption : Bool -> Result String (Query.Single Kanban.Msg)
doingOption override =
    board override (Kanban.init "board")
        |> Query.fromHtml
        |> Query.find [ S.id "board-move-1" ]
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> Kanban.update msg (Kanban.init "board") |> Tuple.first)
        |> Result.map (\state -> board override state |> Query.fromHtml |> Query.find [ S.tag "option", S.attribute (Attr.value "doing") ])


suite : Test
suite =
    describe "Kanban allowOverLimit with unloaded cards"
        [ test "refused without it" <|
            \_ ->
                case doingOption False of
                    Ok option ->
                        Query.has [ S.attribute (Attr.disabled True) ] option

                    Err problem ->
                        Expect.fail problem
        , test "offered with it" <|
            \_ ->
                case doingOption True of
                    Ok option ->
                        Query.hasNot [ S.attribute (Attr.disabled True) ] option

                    Err problem ->
                        Expect.fail problem
        ]
