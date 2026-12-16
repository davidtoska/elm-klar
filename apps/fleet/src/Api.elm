module Api exposing
    ( AuditEntry
    , DemoUser
    , Depot
    , Driver
    , DriverDetail
    , Exception
    , Failure
    , Hit
    , Maintenance
    , Order
    , OrderDetail
    , Paged
    , PodFile
    , QueueException
    , RouteDetail
    , RouteStop
    , RouteSummary
    , StopInfo
    , Tiles
    , User
    , Vehicle
    , VehicleDetail
    , auditDecoder
    , dashboardDecoder
    , demoUsersDecoder
    , depotsDecoder
    , driverDecoder
    , driverDetailDecoder
    , exportUrl
    , failureProblem
    , get
    , hitsDecoder
    , itemsDecoder
    , listUrl
    , maintenanceListDecoder
    , orderDecoder
    , orderDetailDecoder
    , pagedDecoder
    , paramValue
    , queueExceptionDecoder
    , routeDetailDecoder
    , routeSummaryDecoder
    , send
    , submissionError
    , upload
    , userDecoder
    , vehicleDecoder
    , vehicleDetailDecoder
    , withParam
    )

{-| The HTTP boundary: every request and every decoder of the Fleet client.

Transport failures become one `Failure`; `failureProblem` maps it to a Klar
`Remote.Problem` once, so screens never look at status codes.

-}

import Dict exposing (Dict)
import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Time
import Url.Builder


type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    }


{-| The signed-in person and what the server says about the session: named permissions
(the client only hides or disables controls with them), the saved preferences (the COMMON
1.14 object, applied with `Settings.preferencesDecoder`), Fleet's own interface text, the
zone as the arguments of `Time.customZone`, and the server's clock in Unix milliseconds.
-}
type alias User =
    { id : Int
    , email : String
    , name : String
    , role : String
    , driverId : Maybe Int
    , depotIds : List Int
    , permissions : List String
    , preferences : D.Value
    , ui : String
    , zone : Time.Zone
    , now : Time.Posix
    , demo : Bool
    }


type alias DemoUser =
    { email : String, name : String, role : String }


type alias Paged a =
    { items : List a
    , total : Int
    , page : Int
    , pageSize : Int
    , windowDays : Int
    , windowFrom : Maybe String
    }


type alias Order =
    { id : Int
    , number : String
    , customer : String
    , city : String
    , postalCode : String
    , depotId : Int
    , depotName : String
    , service : String
    , status : String
    , dueOn : String
    , windowFromMin : Int
    , windowToMin : Int
    , priority : String
    , weightG : Int
    , parcels : Int
    , version : Int
    , routeId : Maybe Int
    , routeCode : Maybe String
    }


type alias StopInfo =
    { id : Int
    , seq : Int
    , status : String
    , completedAt : Maybe String
    , onTime : Maybe Bool
    , note : String
    }


type alias Exception =
    { id : Int
    , kind : String
    , status : String
    , note : String
    , resolution : String
    , reportedBy : String
    , createdAt : String
    , resolvedAt : Maybe String
    }


{-| One row of the exception queue (an exception with its order).
-}
type alias QueueException =
    { id : Int
    , orderId : Int
    , orderNumber : String
    , customer : String
    , kind : String
    , status : String
    , note : String
    , resolution : String
    , reportedBy : String
    , createdAt : String
    , resolvedAt : Maybe String
    }


type alias AuditEntry =
    { id : Int
    , at : String
    , userName : String
    , role : String
    , action : String
    , entity : String
    , entityId : Maybe Int
    , detail : String
    }


{-| One hit of the command palette search.
-}
type alias Hit =
    { kind : String, id : Int, title : String, hint : String }


type alias PodFile =
    { id : Int
    , filename : String
    , contentType : String
    , size : Int
    , uploadedBy : String
    , createdAt : String
    }


type alias OrderDetail =
    { order : Order
    , stop : Maybe StopInfo
    , exceptions : List Exception
    , files : List PodFile
    }


type alias Vehicle =
    { id : Int
    , plate : String
    , depotId : Int
    , depotName : String
    , kind : String
    , model : String
    , capacityG : Int
    , status : String
    , odometerKm : Int
    , nextDueOn : Maybe String
    , version : Int
    }


type alias Maintenance =
    { id : Int
    , kind : String
    , dueOn : String
    , doneOn : Maybe String
    , note : String
    }


type alias RouteSummary =
    { id : Int
    , code : String
    , depotName : String
    , driverId : Int
    , driverName : String
    , vehicleId : Int
    , plate : String
    , plannedOn : String
    , status : String
    , capacityKg : Int
    , stops : Int
    , doneStops : Int
    , loadKg : Int
    , version : Int
    }


type alias VehicleDetail =
    { vehicle : Vehicle
    , maintenance : List Maintenance
    , routes : List RouteSummary
    }


type alias RouteStop =
    { stopId : Int
    , seq : Int
    , status : String
    , completedAt : Maybe String
    , onTime : Maybe Bool
    , orderId : Int
    , number : String
    , customer : String
    , address : String
    , city : String
    , windowStart : String
    , windowEnd : String
    , weightKg : Int
    }


type alias RouteDetail =
    { route : RouteSummary
    , stops : List RouteStop
    }


type alias Driver =
    { id : Int
    , name : String
    , licence : String
    , phone : String
    , depotName : String
    , active : Bool
    }


type alias DriverDetail =
    { driver : Driver
    , routes : List RouteSummary
    }


type alias Depot =
    { id : Int, code : String, name : String, city : String }


type alias Tiles =
    { openOrders : Int
    , openExceptions : Int
    , todayRoutes : Int
    , vehiclesAvailable : Int
    , vehiclesInMaintenance : Int
    , serviceDueSoon : Int
    , onTimeRate : Float
    }



-- DECODERS


{-| Pipeline step: the next argument of a record constructor comes from this field.
-}
required : String -> Decoder a -> Decoder (a -> b) -> Decoder b
required name decoder =
    D.map2 (|>) (D.field name decoder)


userDecoder : Decoder User
userDecoder =
    D.succeed User
        |> required "id" D.int
        |> required "email" D.string
        |> required "name" D.string
        |> required "role" D.string
        |> required "driverId" (D.nullable D.int)
        |> required "depotIds" (D.list D.int)
        |> required "permissions" (D.list D.string)
        |> required "preferences" D.value
        |> required "ui" D.string
        |> required "zone" zoneDecoder
        |> required "now" (D.map Time.millisToPosix D.int)
        |> required "demo" D.bool


{-| `{ offset, eras : [{ start, offset }] }`, minutes, the arguments of `Time.customZone`.
-}
zoneDecoder : Decoder Time.Zone
zoneDecoder =
    D.map2 Time.customZone
        (D.field "offset" D.int)
        (D.field "eras" (D.list (D.map2 (\start offset -> { start = start, offset = offset }) (D.field "start" D.int) (D.field "offset" D.int))))


demoUsersDecoder : Decoder (List DemoUser)
demoUsersDecoder =
    D.list (D.map3 DemoUser (D.field "email" D.string) (D.field "name" D.string) (D.field "role" D.string))


itemsDecoder : Decoder a -> Decoder (List a)
itemsDecoder item =
    D.field "items" (D.list item)


pagedDecoder : Decoder a -> Decoder (Paged a)
pagedDecoder item =
    D.succeed Paged
        |> required "items" (D.list item)
        |> required "total" D.int
        |> required "page" D.int
        |> required "pageSize" D.int
        |> required "windowDays" D.int
        |> D.map2 (|>) (D.maybe (D.field "windowFrom" D.string))


orderDecoder : Decoder Order
orderDecoder =
    D.succeed Order
        |> required "id" D.int
        |> required "number" D.string
        |> required "customer" D.string
        |> required "city" D.string
        |> required "postalCode" D.string
        |> required "depotId" D.int
        |> required "depotName" D.string
        |> required "service" D.string
        |> required "status" D.string
        |> required "dueOn" D.string
        |> required "windowFromMin" D.int
        |> required "windowToMin" D.int
        |> required "priority" D.string
        |> required "weightG" D.int
        |> required "parcels" D.int
        |> required "version" D.int
        |> required "routeId" (D.nullable D.int)
        |> required "routeCode" (D.nullable D.string)


stopInfoDecoder : Decoder StopInfo
stopInfoDecoder =
    D.succeed StopInfo
        |> required "id" D.int
        |> required "seq" D.int
        |> required "status" D.string
        |> required "completedAt" (D.nullable D.string)
        |> required "onTime" (D.nullable D.bool)
        |> required "note" D.string


exceptionDecoder : Decoder Exception
exceptionDecoder =
    D.succeed Exception
        |> required "id" D.int
        |> required "kind" D.string
        |> required "status" D.string
        |> required "note" D.string
        |> required "resolution" D.string
        |> required "reportedBy" D.string
        |> required "createdAt" D.string
        |> required "resolvedAt" (D.nullable D.string)


queueExceptionDecoder : Decoder QueueException
queueExceptionDecoder =
    D.succeed QueueException
        |> required "id" D.int
        |> required "orderId" D.int
        |> required "orderNumber" D.string
        |> required "customer" D.string
        |> required "kind" D.string
        |> required "status" D.string
        |> required "note" D.string
        |> required "resolution" D.string
        |> required "reportedBy" D.string
        |> required "createdAt" D.string
        |> required "resolvedAt" (D.nullable D.string)


auditDecoder : Decoder AuditEntry
auditDecoder =
    D.succeed AuditEntry
        |> required "id" D.int
        |> required "at" D.string
        |> required "userName" D.string
        |> required "role" D.string
        |> required "action" D.string
        |> required "entity" D.string
        |> required "entityId" (D.nullable D.int)
        |> required "detail" D.string


hitsDecoder : Decoder (List Hit)
hitsDecoder =
    D.field "items"
        (D.list
            (D.map4 Hit (D.field "kind" D.string) (D.field "id" D.int) (D.field "title" D.string) (D.field "hint" D.string))
        )


podFileDecoder : Decoder PodFile
podFileDecoder =
    D.succeed PodFile
        |> required "id" D.int
        |> required "filename" D.string
        |> required "contentType" D.string
        |> required "size" D.int
        |> required "uploadedBy" D.string
        |> required "createdAt" D.string


orderDetailDecoder : Decoder OrderDetail
orderDetailDecoder =
    D.map4 OrderDetail
        orderDecoder
        (D.field "stop" (D.nullable stopInfoDecoder))
        (D.field "exceptions" (D.list exceptionDecoder))
        (D.field "files" (D.list podFileDecoder))


vehicleDecoder : Decoder Vehicle
vehicleDecoder =
    D.succeed Vehicle
        |> required "id" D.int
        |> required "plate" D.string
        |> required "depotId" D.int
        |> required "depotName" D.string
        |> required "kind" D.string
        |> required "model" D.string
        |> required "capacityG" D.int
        |> required "status" D.string
        |> required "odometerKm" D.int
        |> required "nextDueOn" (D.nullable D.string)
        |> required "version" D.int


maintenanceDecoder : Decoder Maintenance
maintenanceDecoder =
    D.succeed Maintenance
        |> required "id" D.int
        |> required "kind" D.string
        |> required "dueOn" D.string
        |> required "doneOn" (D.nullable D.string)
        |> required "note" D.string


maintenanceListDecoder : Decoder (List Maintenance)
maintenanceListDecoder =
    D.field "items" (D.list maintenanceDecoder)


routeSummaryDecoder : Decoder RouteSummary
routeSummaryDecoder =
    D.succeed RouteSummary
        |> required "id" D.int
        |> required "code" D.string
        |> required "depotName" D.string
        |> required "driverId" D.int
        |> required "driverName" D.string
        |> required "vehicleId" D.int
        |> required "plate" D.string
        |> required "plannedOn" D.string
        |> required "status" D.string
        |> required "capacityKg" D.int
        |> required "stops" D.int
        |> required "doneStops" D.int
        |> required "loadKg" D.int
        |> required "version" D.int


vehicleDetailDecoder : Decoder VehicleDetail
vehicleDetailDecoder =
    D.map3 VehicleDetail
        vehicleDecoder
        (D.field "maintenance" (D.list maintenanceDecoder))
        (D.field "routes" (D.list routeSummaryDecoder))


routeStopDecoder : Decoder RouteStop
routeStopDecoder =
    D.succeed RouteStop
        |> required "stopId" D.int
        |> required "seq" D.int
        |> required "status" D.string
        |> required "completedAt" (D.nullable D.string)
        |> required "onTime" (D.nullable D.bool)
        |> required "orderId" D.int
        |> required "number" D.string
        |> required "customer" D.string
        |> required "address" D.string
        |> required "city" D.string
        |> required "windowStart" D.string
        |> required "windowEnd" D.string
        |> required "weightKg" D.int


routeDetailDecoder : Decoder RouteDetail
routeDetailDecoder =
    D.map2 RouteDetail
        (D.field "route" routeSummaryDecoder)
        (D.field "stops" (D.list routeStopDecoder))


driverDecoder : Decoder Driver
driverDecoder =
    D.succeed Driver
        |> required "id" D.int
        |> required "name" D.string
        |> required "licence" D.string
        |> required "phone" D.string
        |> required "depotName" D.string
        |> required "active" D.bool


driverDetailDecoder : Decoder DriverDetail
driverDetailDecoder =
    D.map2 DriverDetail
        (D.field "driver" driverDecoder)
        (D.field "routes" (D.list routeSummaryDecoder))


depotsDecoder : Decoder (List Depot)
depotsDecoder =
    D.field "items"
        (D.list
            (D.map4 Depot (D.field "id" D.int) (D.field "code" D.string) (D.field "name" D.string) (D.field "city" D.string))
        )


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


{-| A rejected save: 422 keeps the server's per-field messages for the form's fields,
everything else (a 409 included) is a problem of the whole save.
-}
submissionError : Failure -> Submission.Error
submissionError failure =
    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
        Submission.Rejected (Dict.toList failure.fields |> List.map (\( field, message ) -> { field = field, message = message }))

    else
        Submission.Failed (failureProblem failure)



-- REQUESTS


{-| The address of a list for a `ServerList` request. `ServerList.Request` says `page` and
`pageSize` in its query; the server says `page`, `pageSize`, `sort`, `dir` and `q`. The page's own
parameters (`status`, `window`) go through as they are. This is the one place of the mapping.
-}
listUrl : String -> ServerList.Request -> String
listUrl resource request =
    Url.Builder.absolute [ "api", resource ]
        (Url.Builder.int "page" request.query.page
            :: Url.Builder.int "pageSize" request.query.pageSize
            :: queryParts request.query request.params
        )


{-| The same list as a CSV file: the whole answer of the query, without paging.
-}
exportUrl : String -> Table.Query -> List ( String, String ) -> String
exportUrl resource query params =
    Url.Builder.absolute [ "api", resource, "export.csv" ] (queryParts query params)


queryParts : Table.Query -> List ( String, String ) -> List Url.Builder.QueryParameter
queryParts query params =
    List.concat
        [ case query.sort of
            ( column, direction ) :: _ ->
                [ Url.Builder.string "sort" (Table.columnName column)
                , Url.Builder.string "dir"
                    (if direction == Table.Descending then
                        "desc"

                     else
                        "asc"
                    )
                ]

            [] ->
                []
        , if String.isEmpty (String.trim query.search) then
            []

          else
            [ Url.Builder.string "q" (String.trim query.search) ]
        , List.map (\( name, value ) -> Url.Builder.string name value) params
        ]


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


{-| One file as multipart `file`, tracked for progress and cancel; a retry reuses the key.
-}
upload : String -> String -> String -> File -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
upload path key tracker file decoder toMsg =
    Http.request
        { method = "POST"
        , headers = [ Http.header "Idempotency-Key" key ]
        , url = path
        , body = Http.multipartBody [ Http.filePart "file" file ]
        , expect = Http.expectStringResponse toMsg (readResponse decoder)
        , timeout = Just 60000
        , tracker = Just tracker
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


{-| The server answers the flat Problem `{"code", "message", "fields": {"name": "text"}}`
(COMMON 1.11); a `conflict` also carries `current`, which no screen reads yet.
-}
failureDecoder : Decoder Failure
failureDecoder =
    D.map3 (Failure 0)
        (D.field "code" D.string)
        (D.field "message" D.string)
        (D.oneOf
            [ D.field "fields" (D.dict D.string)
            , D.succeed Dict.empty
            ]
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


{-| The page's own parameters of a list with one set or taken away.
-}
withParam : String -> Maybe String -> List ( String, String ) -> List ( String, String )
withParam name value params =
    List.filter (\( other, _ ) -> other /= name) params
        ++ (case value of
                Just text ->
                    [ ( name, text ) ]

                Nothing ->
                    []
           )


paramValue : String -> List ( String, String ) -> Maybe String
paramValue name params =
    List.filter (\( other, _ ) -> other == name) params |> List.head |> Maybe.map Tuple.second
