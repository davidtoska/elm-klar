module StatusRule exposing (field, params, status, withStatus)

{-| The status of the orders list lives in the list's rule, so a saved view keeps it. The server
takes one parameter per field (`status=new,planned`): these functions read the rule into that
parameter and put the status control's choice into the rule.
-}

import Klar.Rule as Rule exposing (Rule)


statuses : List String
statuses =
    [ "new", "planned", "dispatched", "out", "delivered", "failed", "returned", "on_hold", "cancelled", "draft", "published", "loading", "completed", "open", "acknowledged", "resolved" ]


{-| The only field of the rule (the statuses of orders, routes and exceptions in one list). Its label is not drawn: the page has no filter bar.
-}
field : Rule.Field a
field =
    Rule.choiceField "status" "Status" (List.map (\value -> { value = value, label = value }) statuses) (\_ -> "")


{-| The statuses the rule limits the list to, for the request.
-}
values : Rule -> Maybe (List String)
values rule =
    Rule.valuesOf [ field ] "status" rule


status : Rule -> Maybe String
status rule =
    values rule |> Maybe.andThen List.head


params : Rule -> List ( String, String )
params rule =
    case values rule of
        Just list ->
            [ ( "status", String.join "," list ) ]

        Nothing ->
            []


{-| The rule with its status condition set, or taken away.
-}
withStatus : Maybe String -> Rule -> Rule
withStatus value rule =
    Rule.setConditionOn "status" (Maybe.map (Rule.is "status") value) rule
