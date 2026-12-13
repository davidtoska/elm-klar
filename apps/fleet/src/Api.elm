module Api exposing
    ( DemoUser
    , Failure
    , Order
    , Paged
    , Query
    , Tiles
    , User
    , Vehicle
    , dashboardDecoder
    , demoUsersDecoder
    , failureProblem
    , get
    , listPath
    , orderDecoder
    , pagedDecoder
    , send
    , userDecoder
    , vehicleDecoder
    )

{-| The HTTP boundary: every request and every decoder of the Fleet client.

Transport failures become one `Failure`; `failureProblem` maps it to a Klar
`Remote.Problem` once, so screens never look at status codes.

-}

import Dict exposing (Dict)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Remote as Remote
import Url.Builder


type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    }


type alias User =
    { id : Int, email : String, name : String, role : String }


type alias DemoUser =
    { email : String, name : String, role : String }


type alias Paged a =
    { items : List a, total : Int, page : Int, size : Int }


type alias Order =
    { id : Int
    , number : String
    , customer : String
    , city : String
    , depotName : String
    , status : String
    , windowStart : String
    , windowEnd : String
    , weightKg : Int
    , priority : String
    }


type alias Vehicle =
    { id : Int
    , plate : String
    , depotName : String
    , kind : String
    , capacityKg : Int
    , status : String
    , odometerKm : Int
    , nextServiceOn : String
    }


type alias Tiles =
    { openOrders : Int
    , openExceptions : Int
    , todayRoutes : Int
    , vehiclesAvailable : Int
    , vehiclesInMaintenance : Int
    , serviceDueSoon : Int
    , onTimeRate : Float
    }


{-| What a list asks the server for.
-}
type alias Query =
    { page : Int
    , size : Int
    , sort : String
    , descending : Bool
    , search : String
    , filters : List ( String, String )
    }



-- DECODERS


userDecoder : Decoder User
userDecoder =
    D.map4 User (D.field "id" D.int) (D.field "email" D.string) (D.field "name" D.string) (D.field "role" D.string)


demoUsersDecoder : Decoder (List DemoUser)
demoUsersDecoder =
    D.list (D.map3 DemoUser (D.field "email" D.string) (D.field "name" D.string) (D.field "role" D.string))


pagedDecoder : Decoder a -> Decoder (Paged a)
pagedDecoder item =
    D.map4 Paged (D.field "items" (D.list item)) (D.field "total" D.int) (D.field "page" D.int) (D.field "size" D.int)


orderDecoder : Decoder Order
orderDecoder =
    D.map8 (\id number customer city depotName status windowStart windowEnd -> { id = id, number = number, customer = customer, city = city, depotName = depotName, status = status, windowStart = windowStart, windowEnd = windowEnd })
        (D.field "id" D.int)
        (D.field "number" D.string)
        (D.field "customer" D.string)
        (D.field "city" D.string)
        (D.field "depotName" D.string)
        (D.field "status" D.string)
        (D.field "windowStart" D.string)
        (D.field "windowEnd" D.string)
        |> D.andThen
            (\partial ->
                D.map2 (\weight priority -> { id = partial.id, number = partial.number, customer = partial.customer, city = partial.city, depotName = partial.depotName, status = partial.status, windowStart = partial.windowStart, windowEnd = partial.windowEnd, weightKg = weight, priority = priority })
                    (D.field "weightKg" D.int)
                    (D.field "priority" D.string)
            )


vehicleDecoder : Decoder Vehicle
vehicleDecoder =
    D.map8 Vehicle
        (D.field "id" D.int)
        (D.field "plate" D.string)
        (D.field "depotName" D.string)
        (D.field "kind" D.string)
        (D.field "capacityKg" D.int)
        (D.field "status" D.string)
        (D.field "odometerKm" D.int)
        (D.field "nextServiceOn" D.string)


dashboardDecoder : Decoder Tiles
dashboardDecoder =
    D.field "tiles"
        (D.map7 Tiles
            (D.field "openOrders" D.int)
            (D.field "openExceptions" D.int)
            (D.field "todayRoutes" D.int)
            (D.field "vehiclesAvailable" D.int)
            (D.field "vehiclesInMaintenance" D.int)
            (D.field "serviceDueSoon" D.int)
            (D.field "onTimeRate" D.float)
        )



-- REQUESTS


{-| The address of a list, with its paging, sorting and filters.
-}
listPath : String -> Query -> String
listPath resource query =
    Url.Builder.absolute [ "api", resource ]
        ([ Url.Builder.int "page" query.page
         , Url.Builder.int "size" query.size
         , Url.Builder.string "sort" query.sort
         , Url.Builder.string "dir"
            (if query.descending then
                "desc"

             else
                "asc"
            )
         ]
            ++ (if String.isEmpty (String.trim query.search) then
                    []

                else
                    [ Url.Builder.string "q" (String.trim query.search) ]
               )
            ++ List.map (\( name, value ) -> Url.Builder.string name value) query.filters
        )


get : String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get path decoder toMsg =
    send "GET" path Nothing Nothing decoder toMsg


{-| Writes carry an Idempotency-Key. A retry of the same attempt must reuse the key.
-}
send : String -> String -> Maybe String -> Maybe E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
send method path key body decoder toMsg =
    Http.request
        { method = method
        , headers = key |> Maybe.map (\k -> [ Http.header "Idempotency-Key" k ]) |> Maybe.withDefault []
        , url = path
        , body = body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse toMsg (readResponse decoder)
        , timeout = Just 30000
        , tracker = Nothing
        }


readResponse : Decoder a -> Http.Response String -> Result Failure a
readResponse decoder response =
    case response of
        Http.GoodStatus_ _ raw ->
            D.decodeString decoder (ifEmpty raw)
                |> Result.mapError (\_ -> Failure 0 "decode" "The server reply could not be read." Dict.empty)

        Http.BadStatus_ metadata raw ->
            D.decodeString failureDecoder raw
                |> Result.withDefault (Failure metadata.statusCode "server" "The server could not complete this request." Dict.empty)
                |> (\failure -> Err { failure | status = metadata.statusCode })

        Http.Timeout_ ->
            Err (Failure 0 "timeout" "The reply timed out." Dict.empty)

        Http.NetworkError_ ->
            Err (Failure 0 "network" "The connection was interrupted." Dict.empty)

        Http.BadUrl_ _ ->
            Err (Failure 0 "url" "The request address was invalid." Dict.empty)


ifEmpty : String -> String
ifEmpty raw =
    if String.isEmpty (String.trim raw) then
        "null"

    else
        raw


{-| The server answers `{"error": {"code", "message", "fields": [{"field", "message"}]}}`.
-}
failureDecoder : Decoder Failure
failureDecoder =
    D.field "error"
        (D.map3 (Failure 0)
            (D.field "code" D.string)
            (D.field "message" D.string)
            (D.oneOf
                [ D.field "fields" (D.list (D.map2 Tuple.pair (D.field "field" D.string) (D.field "message" D.string))) |> D.map Dict.fromList
                , D.succeed Dict.empty
                ]
            )
        )


failureProblem : Failure -> Remote.Problem
failureProblem failure =
    Remote.problem
        (case failure.status of
            401 ->
                Remote.unauthorized

            403 ->
                Remote.forbidden

            404 ->
                Remote.notFound

            409 ->
                Remote.conflict

            422 ->
                Remote.validation

            429 ->
                Remote.tooManyRequests

            0 ->
                if failure.code == "timeout" then
                    Remote.timeout

                else
                    Remote.network

            _ ->
                Remote.server
        )
        |> Remote.withCode failure.code
        |> Remote.withDetail failure.message
