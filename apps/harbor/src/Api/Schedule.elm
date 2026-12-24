module Api.Schedule exposing (Booking, Job, Plan, Resource, Window, backlogDecoder, planDecoder, planPath, send)

{-| The schedule's reads and commands (H29): the plan of a range of days, the work that waits for a
time, and `book`, `rebook` and `unbook` on a work item.
-}

import Api exposing (Failure)
import Api.Records exposing (Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Date as Date exposing (Date)
import Time
import Url.Builder


type alias Booking =
    { id : String
    , workItem : String
    , title : String
    , customer : String
    , revision : Int
    , resource : String
    , start : Time.Posix
    , end : Time.Posix
    , done : Bool
    }


{-| Working hours of a weekday (1 is Monday), in minutes from midnight.
-}
type alias Window =
    { weekday : Int, from : Int, to : Int }


{-| `booked` and `available` are minutes in the asked range.
-}
type alias Resource =
    { id : String, name : String, kind : String, hours : List Window, booked : Int, available : Int }


type alias Plan =
    { bookings : List Booking, resources : List Resource, holidays : List Holiday }


type alias Holiday =
    { day : Date, name : String, nameNb : String }


{-| A work item without an active booking.
-}
type alias Job =
    { id : String
    , title : String
    , revision : Int
    , hours : Int
    , orderNumber : String
    , customer : String
    , site : String
    , city : String
    , access : String
    , earliest : String
    }


planPath : { from : Date, to : Date } -> String
planPath range =
    "schedule" ++ Url.Builder.toQuery [ Url.Builder.string "from" (Date.toIso range.from), Url.Builder.string "to" (Date.toIso range.to) ]


planDecoder : Decoder Plan
planDecoder =
    D.map3 Plan
        (D.field "items" (D.list booking))
        (D.field "resources" (D.list resource))
        (D.field "holidays" (D.list (D.map3 Holiday (D.field "date" date) (D.field "name" D.string) (D.field "nameNb" D.string))))


date : Decoder Date
date =
    D.string
        |> D.andThen
            (\text ->
                case Date.fromIso text of
                    Just day ->
                        D.succeed day

                    Nothing ->
                        D.fail "not a date"
            )


booking : Decoder Booking
booking =
    D.map8 Booking
        (D.field "id" D.string)
        (D.field "workItem" D.string)
        (D.field "title" D.string)
        (D.field "customerTitle" D.string)
        (D.field "revision" D.int)
        (D.field "resource" D.string)
        (D.field "start" (D.map Time.millisToPosix D.int))
        (D.field "end" (D.map Time.millisToPosix D.int))
        |> D.andThen (\make -> D.map (\status -> make (status == "done")) (D.field "status" D.string))


resource : Decoder Resource
resource =
    D.map6 Resource
        (D.field "id" D.string)
        (D.field "name" D.string)
        (D.field "kind" D.string)
        (D.field "hours" (D.list (D.map3 Window (D.field "weekday" D.int) (D.field "from" D.int) (D.field "to" D.int))))
        (D.field "booked" D.int)
        (D.field "available" D.int)


backlogDecoder : Decoder (List Job)
backlogDecoder =
    D.field "items"
        (D.list
            (D.map8 Job
                (D.field "id" D.string)
                (D.field "title" D.string)
                (D.field "revision" D.int)
                (D.field "hours" D.int)
                (D.field "orderNumber" D.string)
                (D.field "customerTitle" D.string)
                (D.field "site" D.string)
                (D.field "city" D.string)
                |> D.andThen (\make -> D.map2 make (D.field "access" D.string) (D.field "earliest" D.string))
            )
        )


{-| `action` on a work item. `key` is the id of the command: the same key is the same command.
-}
send : (String -> String) -> { key : String, action : String, workItem : String, revision : Int, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope command toMsg =
    Api.command command.key
        (scope ("work-items/" ++ command.workItem ++ "/commands"))
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string command.action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) command.fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg
