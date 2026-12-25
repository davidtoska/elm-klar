module Billing.TenantScope exposing (address, fromQuery, tenantOf)

{-| "The invoices of this organisation" as a condition of the list's rule, so that it is a chip in the
filter bar that says so and that can be removed, also by Clear all. The server's own form
(`?tenant=12`) is read too and becomes that condition.
-}

import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Rule as Rule exposing (Rule)
import Url


{-| The query of the invoice list for one organisation, and for these statuses when some are given.
-}
address : Int -> List String -> String
address tenant statuses =
    "rule="
        ++ written
            (Rule.allOf
                (Rule.is "tenant" (String.fromInt tenant)
                    :: (if List.isEmpty statuses then
                            []

                        else
                            [ Rule.isAnyOf "status" statuses ]
                       )
                )
            )


written : Rule -> String
written rule =
    Url.percentEncode (Encode.encode 0 (Rule.encode rule))


{-| `tenant=12` moved into the rule of the query; any other query as it is.
-}
fromQuery : String -> String
fromQuery query =
    let
        parts =
            (if String.startsWith "?" query then
                String.dropLeft 1 query

             else
                query
            )
                |> String.split "&"

        valueOf name =
            parts
                |> List.filter (String.startsWith (name ++ "="))
                |> List.head
                |> Maybe.map (String.dropLeft (String.length name + 1))

        rule =
            valueOf "rule"
                |> Maybe.andThen Url.percentDecode
                |> Maybe.andThen (Decode.decodeString Rule.decoder >> Result.toMaybe)
                |> Maybe.withDefault (Rule.allOf [])
    in
    case Maybe.andThen String.toInt (valueOf "tenant") of
        Just tenant ->
            ("rule=" ++ written (Rule.setConditionOn "tenant" (Just (Rule.is "tenant" (String.fromInt tenant))) rule))
                :: List.filter (\part -> not (String.startsWith "tenant=" part || String.startsWith "rule=" part)) parts
                |> List.filter (String.isEmpty >> not)
                |> String.join "&"

        Nothing ->
            query


{-| The organisation a rule is limited to.
-}
tenantOf : Rule -> Maybe String
tenantOf rule =
    -- a text field takes any value; a choice field would only know the ones it lists
    Rule.conditionsOn [ Rule.textField "tenant" "" (\() -> "") |> Rule.withOperators [ Rule.Is ] ] "tenant" rule
        |> List.head
        |> Maybe.andThen (.values >> List.head)
