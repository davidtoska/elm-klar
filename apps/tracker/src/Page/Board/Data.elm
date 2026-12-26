module Page.Board.Data exposing (Lane, Loaded, Meta, Req, columnsOf, findCard, firstOf, limitsOn, moveBody, neighbourOf, orElse, setColumns, toLoaded)

{-| What the board holds after a load: the columns with their limits, the people and the blocked cards, and the
place a moved card goes to.
-}

import Api exposing (Issue)
import Json.Encode as E
import Klar.Kanban as Kanban
import Reports exposing (Board)


type alias Meta =
    { key : String, name : String, limit : Maybe Int, count : Int, shown : Int }


type alias Loaded =
    { metas : List Meta
    , columns : List (Kanban.Column String Issue)
    , scope : String
    , hasActive : Bool
    , filtered : Bool
    , people : List Reports.BoardPerson
    , blocked : List Int
    , lanes : List Lane
    , done : List String
    }


{-| One person's cards in the same columns. They have no component limit: a limit counts the whole
column, and the server guards it.
-}
type alias Lane =
    { key : String, name : String, count : Int, columns : List (Kanban.Column String Issue) }


{-| The columns of a lane; the whole board has the key "".
-}
columnsOf : String -> Loaded -> List (Kanban.Column String Issue)
columnsOf lane loaded =
    if lane == "" then
        loaded.columns

    else
        firstOf (\l -> l.key == lane) loaded.lanes |> Maybe.map .columns |> Maybe.withDefault []


setColumns : String -> List (Kanban.Column String Issue) -> Loaded -> Loaded
setColumns lane columns loaded =
    if lane == "" then
        { loaded | columns = columns }

    else
        { loaded
            | lanes =
                List.map
                    (\l ->
                        if l.key == lane then
                            { l | columns = columns }

                        else
                            l
                    )
                    loaded.lanes
        }


{-| A move on its way: the card as it was, the status it goes to and the neighbour it goes next to
("before" or "after" this card id).
-}
type alias Req =
    { card : Issue, target : String, neighbour : Maybe ( String, Int ) }


firstOf : (a -> Bool) -> List a -> Maybe a
firstOf test items =
    List.filter test items |> List.head


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback first =
    case first of
        Just _ ->
            first

        Nothing ->
            fallback


{-| The component limit is on only where the server counts the same way: the default scope (the
active sprint, or the whole project when there is none) and no filter.
-}
limitsOn : Board -> Bool
limitsOn board =
    not board.filtered && (board.scope == "sprint" || not board.hasActiveSprint)


toLoaded : Board -> Loaded
toLoaded board =
    let
        nameOf key =
            firstOf (\c -> c.key == key) board.columns |> Maybe.map .name |> Maybe.withDefault key

        laneOf lane =
            { key = lane.key
            , name = lane.name
            , count = lane.count
            , columns = List.map (\c -> Kanban.column c.key (nameOf c.key) c.items |> Kanban.withTotalCount c.count) lane.columns
            }

        withLimit column limit =
            case Maybe.andThen Kanban.limit limit of
                Just l ->
                    Kanban.withLimit l column

                Nothing ->
                    column
    in
    { metas = List.map (\c -> { key = c.key, name = c.name, limit = c.limit, count = c.count, shown = List.length c.items }) board.columns
    , columns =
        List.map
            (\c ->
                withLimit (Kanban.column c.key c.name c.items |> Kanban.withTotalCount c.count)
                    (if limitsOn board then
                        c.limit

                     else
                        Nothing
                    )
            )
            board.columns
    , scope = board.scope
    , hasActive = board.hasActiveSprint
    , filtered = board.filtered
    , people = board.people
    , blocked = board.blocked
    , lanes = List.map laneOf board.lanes
    , done = List.filter (\c -> c.category == "done") board.columns |> List.map .key
    }


findCard : Int -> List (Kanban.Column String Issue) -> Maybe Issue
findCard id columns =
    columns
        |> List.concatMap Kanban.cards
        |> List.filter (\card -> card.id == id)
        |> List.head


{-| The card after (else before) the moved one in its column: the place the server ranks it at.
-}
neighbourOf : Int -> String -> Loaded -> List (Kanban.Column String Issue) -> Maybe ( String, Int )
neighbourOf id target loaded columns =
    List.map2 Tuple.pair loaded.metas columns
        |> firstOf (\( meta, _ ) -> meta.key == target)
        |> Maybe.map (\( _, column ) -> List.map .id (Kanban.cards column))
        |> Maybe.andThen
            (\ids ->
                let
                    ahead =
                        List.filter (always True) (takeUntil id ids)

                    rest =
                        List.drop 1 (dropUntil id ids)
                in
                case List.head rest of
                    Just next ->
                        Just ( "before", next )

                    Nothing ->
                        List.head (List.reverse ahead) |> Maybe.map (\previous -> ( "after", previous ))
            )


takeUntil : Int -> List Int -> List Int
takeUntil id ids =
    case ids of
        [] ->
            []

        first :: more ->
            if first == id then
                []

            else
                first :: takeUntil id more


dropUntil : Int -> List Int -> List Int
dropUntil id ids =
    case ids of
        [] ->
            []

        first :: more ->
            if first == id then
                ids

            else
                dropUntil id more


{-| What a move sends: the card on its version, the column, the card beside it, and the reason of a move past the
limit.
-}
moveBody : Req -> Maybe String -> E.Value
moveBody req reason =
    E.object
        (List.concat
            [ [ ( "issue", E.int req.card.id ), ( "version", E.int req.card.version ), ( "status", E.string req.target ) ]
            , case req.neighbour of
                Just ( side, id ) ->
                    [ ( side, E.int id ) ]

                Nothing ->
                    []
            , case reason of
                Just text ->
                    [ ( "override", E.bool True ), ( "reason", E.string text ) ]

                Nothing ->
                    []
            ]
        )
