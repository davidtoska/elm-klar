module Api exposing
    ( AuditEntry
    , DemoUser
    , Depot
    , Driver
    , DriverDetail
    , Exception
    , Hit
    , Order
    , OrderDetail
    , Paged
    , PodFile
    , QueueException
    , RouteDetail
    , RouteStop
    , RouteSummary
    , StopInfo
    , User
    , Vehicle
    , auditDecoder
    , demoUsersDecoder
    , depotsDecoder
    , driverDecoder
    , driverDetailDecoder
    , exportUrl
    , get
    , hitsDecoder
    , itemsDecoder
    , listUrl
    , orderDecoder
    , orderDetailDecoder
    , pagedDecoder
    , paramValue
    , queueExceptionDecoder
    , routeDetailDecoder
    , userDecoder
    , vehicleDecoder
    , withParam
    , write
    , writeAnew
    )

{-| The records the screens share, their decoders, and the two ways a page asks the server: `get` and
`write`. `Klar.Api` makes the requests and reads every answer, so a failure is a Klar `Remote.Problem`
from the start; `Transport` sends them.
-}

import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import StatusRule
import Time
import Transport
import Url.Builder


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
    , failedArea : String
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
        |> D.map2 (|>) (D.maybe (D.field "failedArea" D.string) |> D.map (Maybe.withDefault ""))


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



-- REQUESTS


{-| The address of a list for a `ServerList` request: the page, the search and the sort, the statuses of
the rule, and the page's own parameters (`window`, `depot`).
-}
listUrl : String -> ServerList.Request -> String
listUrl resource request =
    Url.Builder.absolute [ "api", resource ] (KlarApi.listParams (StatusRule.params >> strings) request)


{-| The same list as a CSV file: the whole answer of the query, without paging.
-}
exportUrl : String -> Table.Query -> List ( String, String ) -> String
exportUrl resource query params =
    Url.Builder.absolute [ "api", resource, "export.csv" ] (KlarApi.queryParams query ++ strings params)


strings : List ( String, String ) -> List Url.Builder.QueryParameter
strings =
    List.map (\( name, value ) -> Url.Builder.string name value)


{-| A load. The server words what it says in the language the person has stored.
-}
get : String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get path decoder =
    Transport.sendPlain (KlarApi.get path decoder)


{-| One write in the person's language, with its `Idempotency-Key`. The answer is a `KlarApi.Reply`,
which the page takes in with `KlarApi.settle`.
-}
write : Locale -> { method : String, url : String, body : Maybe E.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
write locale what decoder toMsg keys =
    KlarApi.write what decoder keys
        |> Tuple.mapSecond (\request -> Transport.send locale request toMsg)


{-| As `write`, but every press is a new one: for a button that means "whatever there is to do now" ("Confirm
shifts", "Copy last week"), whose body does not say what has changed since. Only for a write that is safe to do
twice.
-}
writeAnew : Locale -> { method : String, url : String, body : Maybe E.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
writeAnew locale what decoder toMsg keys =
    KlarApi.writeAnew what decoder keys
        |> Tuple.mapSecond (\request -> Transport.send locale request toMsg)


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
