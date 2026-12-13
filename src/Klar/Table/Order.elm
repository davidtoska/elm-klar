module Klar.Table.Order exposing (arrange, clean)

{-| The order of a table's columns that the user chose. Pure, so that the rule can
be tested without a table.
-}

import Set


{-| The ids in the order given, each once.
-}
clean : List String -> List String
clean ids =
    ids
        |> List.foldl
            (\colId ( seen, acc ) ->
                if Set.member colId seen then
                    ( seen, acc )

                else
                    ( Set.insert colId seen, colId :: acc )
            )
            ( Set.empty, [] )
        |> Tuple.second
        |> List.reverse


{-| The columns in the chosen order: those the order names first, in its order,
then those it does not name (added since the order was chosen) in the order they
are declared. Ids of columns the table does not have are ignored. An empty order
is the declared order.
-}
arrange : List String -> List { a | id : String } -> List { a | id : String }
arrange order columns =
    if List.isEmpty order then
        columns

    else
        let
            named =
                List.filterMap (\colId -> List.filter (\col -> col.id == colId) columns |> List.head) order

            namedIds =
                Set.fromList (List.map .id named)
        in
        named ++ List.filter (\col -> not (Set.member col.id namedIds)) columns
