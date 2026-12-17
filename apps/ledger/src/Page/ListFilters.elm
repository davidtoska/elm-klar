module Page.ListFilters exposing (Param, hasRule, legacyRule, paramsOf)

{-| What the journal and the customer list share about their filter bar: the filters are the
bar's `Rule` (it lives in the address as `rule=`), the server takes one plain parameter for each
filter, and an address written before the bar (`/journal?source=manual`) still opens the list
with that filter on.
-}

import Klar.Rule as Rule
import Url


{-| A parameter of the server and the field of the bar that carries it (same name).
`accepts` is what the server takes; anything else is not asked.
-}
type alias Param =
    { name : String
    , accepts : String -> Bool
    }


{-| The rule's conditions as parameters: the first value of each field's `is` condition.
Reading does not need the choices of the fields, so every field is read as text.
-}
paramsOf : List Param -> Rule.Rule -> List ( String, String )
paramsOf params rule =
    let
        known =
            List.map (\p -> readField p.name) params

        first p =
            Rule.conditionsOn known p.name rule
                |> List.head
                |> Maybe.andThen (.values >> List.head)
                |> Maybe.map String.trim
                |> Maybe.andThen
                    (\value ->
                        if value /= "" && p.accepts value then
                            Just ( p.name, value )

                        else
                            Nothing
                    )
    in
    List.filterMap first params


readField : String -> Rule.Field ()
readField name =
    Rule.textField name name (\_ -> "") |> Rule.withOperators [ Rule.Is ]


{-| Does the address carry a rule (so it is a current one, not an old one)?
-}
hasRule : String -> Bool
hasRule query =
    List.any (String.startsWith "rule=") (String.split "&" query)


{-| The rule an old address says: one `is` condition for each parameter it carries; `Nothing`
when it carries none.
-}
legacyRule : List Param -> String -> Maybe Rule.Rule
legacyRule params query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Url.percentDecode value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )

        condition p =
            pairs
                |> List.filter (\( n, v ) -> n == p.name && v /= "" && p.accepts v)
                |> List.head
                |> Maybe.map (\( n, v ) -> Rule.is n v)
    in
    case List.filterMap condition params of
        [] ->
            Nothing

        conditions ->
            Just (Rule.allOf conditions)
