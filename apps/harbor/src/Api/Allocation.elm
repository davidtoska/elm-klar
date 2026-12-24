module Api.Allocation exposing (Claim, Lane, Options, Place, claimDecoder, optionsDecoder, send)

{-| Transfers and allocation (H39): what a transfer of a product may choose between, and what each open
order wants and holds of it.
-}

import Api exposing (Failure)
import Api.Records exposing (Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


{-| `free` is 0 for a warehouse that is only a destination.
-}
type alias Place =
    { id : String, title : String, free : Int }


type alias Lane =
    { from : String, to : String, days : Int, arrives : String }


type alias Options =
    { id : String, title : String, revision : Int, from : List Place, to : List Place, lanes : List Lane }


{-| `movable` is what is reserved and not behind a planned delivery, `next` what the free stock would
give the order now.
-}
type alias Claim =
    { id : String
    , number : String
    , party : String
    , status : String
    , revision : Int
    , due : String
    , open : Int
    , reserved : Int
    , movable : Int
    , missing : Int
    , next : Int
    }


optionsDecoder : Decoder Options
optionsDecoder =
    D.map6 Options
        (D.field "id" D.string)
        (D.field "title" D.string)
        (D.field "revision" D.int)
        (D.field "from" (D.list (D.map3 Place (D.field "id" D.string) (D.field "title" D.string) (D.field "free" D.int))))
        (D.field "to" (D.list (D.map3 Place (D.field "id" D.string) (D.field "title" D.string) (D.succeed 0))))
        (D.field "lanes" (D.list (D.map4 Lane (D.field "from" D.string) (D.field "to" D.string) (D.field "days" D.int) (D.field "arrives" D.string))))


claimDecoder : Decoder Claim
claimDecoder =
    let
        andMap =
            D.map2 (|>)
    in
    D.succeed Claim
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "party" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "revision" D.int)
        |> andMap (D.field "due" D.string)
        |> andMap (D.field "open" D.int)
        |> andMap (D.field "reserved" D.int)
        |> andMap (D.field "movable" D.int)
        |> andMap (D.field "missing" D.int)
        |> andMap (D.field "next" D.int)


{-| One business action; the key is the command id and the Idempotency-Key.
-}
send : (String -> String) -> { key : String, kind : String, id : String, revision : Int, action : String, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope command toMsg =
    Api.command command.key
        (scope (command.kind ++ "/" ++ command.id ++ "/commands"))
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string command.action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) command.fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg
