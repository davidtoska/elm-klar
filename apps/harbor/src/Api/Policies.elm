module Api.Policies exposing (Limits, Message, Policies, Policy, countDecoder, countPath, fields, limitsDecoder, messageDecoder, messagesDecoder, policiesDecoder, putLimits, send, targets)

{-| The approval policies (H32): the rules and what the editor offers, the count of a rule, the
commands; and the outbox with the limits of the invoice matching. `fields` is the client's copy of
`policyFacts` in `server/policies.go`, with only the operators the server knows.
-}

import Api exposing (Failure)
import Api.Records exposing (Outcome)
import Copy.Policies as T
import Copy.Sales
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule exposing (Operator(..), Rule)
import Klar.ServerList as ServerList
import Url.Builder


type alias Policy =
    { id : String, title : String, revision : Int, enabled : Bool, target : String, role : String, quorum : String, rule : Rule }


{-| `roles`: the roles that may approve a target.
-}
type alias Policies =
    { items : List Policy, roles : List ( String, List String ), segments : List String, suppliers : List Rule.Choice }


targets : List String
targets =
    [ "quotation", "purchase", "credit", "price change" ]


policiesDecoder : Decoder Policies
policiesDecoder =
    D.map4 Policies
        (D.field "items"
            (D.list
                (D.map8 Policy
                    (D.field "id" D.string)
                    (D.field "title" D.string)
                    (D.field "revision" D.int)
                    (D.field "enabled" D.bool)
                    (D.field "target" D.string)
                    (D.field "role" D.string)
                    (D.field "quorum" D.string)
                    (D.field "rule" Rule.decoder)
                )
            )
        )
        (D.field "roles" (D.keyValuePairs (D.list D.string)))
        (D.field "segments" (D.list D.string))
        (D.field "suppliers" (D.list (D.map2 Rule.Choice (D.field "id" D.string) (D.field "label" D.string))))


{-| The facts of a target. The rules run on the server, so no row is read here.
-}
fields : Locale -> Policies -> String -> List (Rule.Field ())
fields locale policies target =
    let
        number id label =
            Rule.bareField id (label locale) Rule.numberKind
                |> Rule.withOperators [ GreaterThan, GreaterOrEqual, LessThan, LessOrEqual, Between, NotBetween, Is, IsNot ]

        yesNo id label =
            Rule.bareField id (label locale) Rule.booleanKind |> Rule.withOperators [ IsTrue, IsFalse ]

        choice id label choices =
            Rule.bareField id (label locale) (Rule.choiceKind choices) |> Rule.withOperators [ Is, IsNot, IsAnyOf, IsNoneOf ]
    in
    case target of
        "quotation" ->
            [ number "total" T.total
            , number "discount" T.discount
            , number "margin" T.margin
            , yesNo "underFloor" T.underFloor
            , choice "segment" T.segment (List.map (\s -> { value = s, label = Copy.Sales.segmentName locale s }) policies.segments)
            , yesNo "customerOnHold" T.customerOnHold
            , number "lines" T.lines
            ]

        "purchase" ->
            [ number "total" T.total, choice "supplier" T.supplier policies.suppliers, yesNo "late" T.late ]

        "credit" ->
            [ number "total" T.total ]

        _ ->
            [ number "decrease" T.decrease, number "total" T.total, number "margin" T.margin ]


countPath : String -> String -> String
countPath target rule =
    "policies/count" ++ Url.Builder.toQuery [ Url.Builder.string "target" target, Url.Builder.string "rule" rule ]


countDecoder : Decoder ( Int, Int )
countDecoder =
    D.map2 Tuple.pair (D.field "matched" D.int) (D.field "total" D.int)


{-| A command on a policy; an empty `id` is a new one.
-}
send : (String -> String) -> { key : String, id : String, action : String, revision : Int, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope command toMsg =
    Api.command command.key
        (scope
            (if command.id == "" then
                "policies"

             else
                "policies/" ++ command.id ++ "/commands"
            )
        )
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string command.action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) command.fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg


{-| A row of the outbox.
-}
type alias Message =
    { id : String, title : String, status : String, updated : String }


messagesDecoder : Decoder (ServerList.Answer Message)
messagesDecoder =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "items"
            (D.list
                (D.map4 Message
                    (D.field "id" D.string)
                    (D.field "title" D.string)
                    (D.field "status" D.string)
                    (D.field "updated" D.string)
                )
            )
        )
        (D.field "total" D.int)


{-| What a message says, in the server's words for the reader.
-}
messageDecoder : Decoder (List { label : String, value : String })
messageDecoder =
    D.field "facts" (D.list (D.map2 (\label value -> { label = label, value = value }) (D.field "label" D.string) (D.field "value" D.string)))


{-| The limits of the matching: basis points and NOK minor units. Revision 0 is the built-in limits.
-}
type alias Limits =
    { percentBp : Int, amount : Int, freight : Int, revision : Int }


limitsDecoder : Decoder Limits
limitsDecoder =
    D.map4 Limits (D.field "pricePercentBp" D.int) (D.field "amountMinor" D.int) (D.field "freightMinor" D.int) (D.field "revision" D.int)


putLimits : (String -> String) -> String -> Limits -> (Result Failure Limits -> msg) -> Cmd msg
putLimits scope key limits toMsg =
    Api.change key
        "PUT"
        (scope "settings/matching")
        (Just
            (E.object
                [ ( "pricePercentBp", E.int limits.percentBp )
                , ( "amountMinor", E.int limits.amount )
                , ( "freightMinor", E.int limits.freight )
                , ( "revision", E.int limits.revision )
                ]
            )
        )
        limitsDecoder
        toMsg
