module Api.Home exposing
    ( Activity
    , Change
    , Company
    , FirstDay
    , Flow
    , MyBlock
    , NextLeave
    , SearchLeave
    , SearchResult
    , Slice
    , Task
    , TeamRow
    , Vacation
    , activityDecoder
    , byDepartmentDecoder
    , companyDecoder
    , fetch
    , flowDecoder
    , headcountDecoder
    , myDecoder
    , search
    , teamDecoder
    )

{-| The blocks of Home (`GET /api/me/home/{part}`, one endpoint each) and the answer of
the search (`GET /api/search`), which the palette and the Search page share.
-}

import Api exposing (andMap)
import Api.Document exposing (Document)
import Api.Employee exposing (Employee)
import Json.Decode as D exposing (Decoder)
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Time
import Url.Builder


{-| One block, from its own endpoint.
-}
fetch : Locale -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
fetch locale part decoder toMsg =
    Api.get locale ("/api/me/home/" ++ part) decoder toMsg



-- My time off, tasks and scheduled changes


type alias Vacation =
    { year : Int, availableC : Int, balanceC : Int, pendingC : Int, grantedC : Int }


type alias NextLeave =
    { id : Int, kind : String, startDate : String, endDate : String, amountC : Int, status : String, open : Bool }


type alias Task =
    { id : Int, runId : Int, title : String, dueDate : String }


type alias Change =
    { kind : String, effectiveFrom : String, title : String, reason : String }


type alias FirstDay =
    { date : String, managerName : String, location : String }


type alias MyBlock =
    { today : String
    , newHire : Bool
    , firstDay : Maybe FirstDay
    , vacation : Vacation
    , nextLeave : Maybe NextLeave
    , tasks : List Task
    , tasksTotal : Int
    , tasksDone : Int
    , scheduled : List Change
    }


myDecoder : Decoder MyBlock
myDecoder =
    D.succeed MyBlock
        |> andMap (D.field "today" D.string)
        |> andMap (D.field "newHire" D.bool)
        |> andMap (D.oneOf [ D.field "firstDay" (D.map3 FirstDay (D.field "date" D.string) (D.field "managerName" D.string) (D.field "location" D.string) |> D.map Just), D.succeed Nothing ])
        |> andMap (D.field "vacation" (D.map5 Vacation (D.field "year" D.int) (D.field "availableC" D.int) (D.field "balanceC" D.int) (D.field "pendingC" D.int) (D.field "grantedC" D.int)))
        |> andMap (D.field "nextLeave" (D.nullable (D.map7 NextLeave (D.field "id" D.int) (D.field "type" D.string) (D.field "startDate" D.string) (D.field "endDate" D.string) (D.field "amountC" D.int) (D.field "status" D.string) (D.field "open" D.bool))))
        |> andMap (D.field "tasks" (D.list (D.map4 Task (D.field "id" D.int) (D.field "runId" D.int) (D.field "title" D.string) (D.field "dueDate" D.string))))
        |> andMap (D.field "tasksTotal" D.int)
        |> andMap (D.field "tasksDone" D.int)
        |> andMap (D.field "scheduled" (D.list (D.map4 Change (D.field "kind" D.string) (D.field "effectiveFrom" D.string) (D.field "title" D.string) (D.field "reason" D.string))))



-- My team


type alias TeamRow =
    { id : Int
    , name : String
    , title : String
    , state : String
    , awayUntil : String
    , awayOpen : Bool
    , vacationLeftC : Int
    , reviewStatus : String
    , probationEnd : String
    }


teamDecoder : Decoder (List TeamRow)
teamDecoder =
    D.field "items"
        (D.list
            (D.succeed TeamRow
                |> andMap (D.field "id" D.int)
                |> andMap (D.field "name" D.string)
                |> andMap (D.field "title" D.string)
                |> andMap (D.field "state" D.string)
                |> andMap (D.field "awayUntil" D.string)
                |> andMap (D.field "awayOpen" D.bool)
                |> andMap (D.field "vacationLeftC" D.int)
                |> andMap (D.field "reviewStatus" D.string)
                |> andMap (D.field "probationEnd" D.string)
            )
        )



-- Company


type alias Company =
    { today : String
    , headcount : Int
    , headcountPrev : Int
    , hiresThisMonth : Int
    , leaversThisMonth : Int
    , sickRate : Float
    , sickRatePrevYear : Float
    , awayToday : Int
    , requestsWaiting : Int
    }


companyDecoder : Decoder Company
companyDecoder =
    D.succeed Company
        |> andMap (D.field "today" D.string)
        |> andMap (D.field "headcount" D.int)
        |> andMap (D.field "headcountPrev" D.int)
        |> andMap (D.field "hiresThisMonth" D.int)
        |> andMap (D.field "leaversThisMonth" D.int)
        |> andMap (D.field "sickRate" D.float)
        |> andMap (D.field "sickRatePrevYear" D.float)
        |> andMap (D.field "awayToday" D.int)
        |> andMap (D.field "requestsWaiting" D.int)


headcountDecoder : Decoder (List ( String, Int ))
headcountDecoder =
    D.field "items" (D.list (D.map2 Tuple.pair (D.field "month" D.string) (D.field "value" D.int)))


type alias Flow =
    { month : String, hires : Int, leavers : Int }


flowDecoder : Decoder (List Flow)
flowDecoder =
    D.field "items" (D.list (D.map3 Flow (D.field "month" D.string) (D.field "hires" D.int) (D.field "leavers" D.int)))


type alias Slice =
    { id : Int, name : String, value : Int }


byDepartmentDecoder : Decoder (List Slice)
byDepartmentDecoder =
    D.field "items" (D.list (D.map3 Slice (D.field "id" D.int) (D.field "name" D.string) (D.field "value" D.int)))


type alias Activity =
    { id : Int, at : Time.Posix, actor : String, action : String, entity : String, entityId : Int, summary : String }


activityDecoder : Decoder (List Activity)
activityDecoder =
    D.field "items"
        (D.list
            (D.succeed Activity
                |> andMap (D.field "id" D.int)
                |> andMap (D.field "at" Api.moment)
                |> andMap (D.field "actor" D.string)
                |> andMap (D.field "action" D.string)
                |> andMap (D.field "entity" D.string)
                |> andMap (D.field "entityId" D.int)
                |> andMap (D.field "summary" D.string)
            )
        )



-- Search


type alias SearchLeave =
    { id : Int, employeeId : Int, employeeName : String, kind : String, startDate : String, endDate : String, status : String, open : Bool }


type alias SearchResult =
    { people : List Employee, departments : List Api.Department, leave : List SearchLeave, documents : List Document }


searchDecoder : Decoder SearchResult
searchDecoder =
    D.map4 SearchResult
        (D.field "people" (D.list Api.Employee.employeeDecoder))
        (D.field "departments" (D.list Api.departmentDecoder))
        (D.field "leave"
            (D.list
                (D.succeed SearchLeave
                    |> andMap (D.field "id" D.int)
                    |> andMap (D.field "employeeId" D.int)
                    |> andMap (D.field "employeeName" D.string)
                    |> andMap (D.field "type" D.string)
                    |> andMap (D.field "startDate" D.string)
                    |> andMap (D.field "endDate" D.string)
                    |> andMap (D.field "status" D.string)
                    |> andMap (D.field "open" D.bool)
                )
            )
        )
        (D.field "documents" (D.list Api.Document.decoder))


{-| Ask the search; the text comes back with the answer so that an old answer can be told.
-}
search : Locale -> String -> (String -> Result Remote.Problem SearchResult -> msg) -> Cmd msg
search locale text toMsg =
    Api.get locale (Url.Builder.absolute [ "api", "search" ] [ Url.Builder.string "q" text ]) searchDecoder (toMsg text)
