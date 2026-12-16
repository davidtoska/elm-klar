module Page.Board.Data exposing (Loaded, Meta, Req, findCard, firstOf, limitsOn, neighbourOf, orElse, toLoaded)

{-| What the board holds after a load: the columns with their limits, the people and the blocked cards, and the
place a moved card goes to.
-}

import Api exposing (Issue)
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
