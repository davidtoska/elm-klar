module Api.Macros exposing (Action, Macro, Preview, actionSummary, kinds, list, macro, placeholders, preview, unknownPlaceholder, valueOptions)

{-| A macro as the macro screens read it: a reply in one or two languages and an ordered
list of actions (`GET /api/macros`, `POST /api/macros/preview`).
-}

import Copy
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Klar.Locale exposing (Locale)


type alias Action =
    { kind : String, value : String }


type alias Macro =
    { id : Int
    , name : String
    , description : String
    , bodies : Dict String String
    , actions : List Action
    , queueId : Maybe Int
    , queue : String
    , active : Bool
    , usageCount : Int
    , version : Int
    , internal : Bool
    }


type alias Preview =
    { body : String }


macro : Decoder Macro
macro =
    D.succeed Macro
        |> field "id" D.int
        |> field "name" D.string
        |> field "description" D.string
        |> field "bodies" (D.dict D.string)
        |> field "actions" (D.list (D.map2 Action (D.field "kind" D.string) (D.field "value" D.string)))
        |> field "queueId" (D.nullable D.int)
        |> field "queue" D.string
        |> field "active" D.bool
        |> field "usageCount" D.int
        |> field "version" D.int
        |> field "internal" D.bool


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


list : Decoder (List Macro)
list =
    D.field "items" (D.list macro)


preview : Decoder Preview
preview =
    D.map Preview (D.field "body" D.string)


{-| The placeholders a macro text may hold; the server refuses any other.
-}
placeholders : List String
placeholders =
    [ "customer.name", "customer.firstName", "agent.name", "agent.signature", "ticket.id", "ticket.subject", "organisation.name" ]


{-| The first `{{name}}` in a text that is not a known placeholder, written as it stands.
-}
unknownPlaceholder : String -> Maybe String
unknownPlaceholder text =
    String.split "{{" text
        |> List.drop 1
        |> List.filterMap
            (\part ->
                case String.split "}}" part of
                    name :: _ :: _ ->
                        if List.member (String.trim name) placeholders then
                            Nothing

                        else
                            Just ("{{" ++ String.trim name ++ "}}")

                    _ ->
                        Nothing
            )
        |> List.head


{-| The kinds of action a macro can have, in the order of the kind select.
-}
kinds : List String
kinds =
    [ "setStatus", "setPriority", "addTag", "removeTag", "assignTo" ]


{-| The values a kind takes as (value, label) pairs; tags are given by the caller.
-}
valueOptions : Locale -> List ( String, String ) -> String -> List ( String, String )
valueOptions l tags kind =
    case kind of
        "setStatus" ->
            List.map (\s -> ( s, Copy.statusName l s )) [ "open", "pending", "solved" ]

        "setPriority" ->
            List.map (\s -> ( s, Copy.priorityName l s )) [ "low", "normal", "high", "urgent" ]

        "addTag" ->
            tags

        "removeTag" ->
            tags

        _ ->
            [ ( "me", Copy.p l "Den som bruker makroen" "Whoever applies the macro" ) ]


{-| One line for the list: "Status Solved, tag refund".
-}
actionSummary : Locale -> List ( String, String ) -> List Action -> String
actionSummary l tags actions =
    let
        label kind value =
            valueOptions l tags kind |> List.filter (\( v, _ ) -> v == value) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault value

        one a =
            case a.kind of
                "setStatus" ->
                    Copy.p l "Status " "Status " ++ label a.kind a.value

                "setPriority" ->
                    Copy.p l "Prioritet " "Priority " ++ label a.kind a.value

                "addTag" ->
                    Copy.p l "+ merke " "+ tag " ++ label a.kind a.value

                "removeTag" ->
                    Copy.p l "- merke " "- tag " ++ label a.kind a.value

                _ ->
                    Copy.p l "Tildeler til meg" "Assigns to me"
    in
    if List.isEmpty actions then
        "-"

    else
        List.map one actions |> String.join ", "
