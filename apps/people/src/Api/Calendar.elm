module Api.Calendar exposing
    ( Absence
    , Calendar
    , Coverage
    , Delegation
    , Holiday
    , Person
    , calendarDecoder
    , calendarPath
    , delegationDecoder
    , delegationsDecoder
    )

{-| The absence calendar and the deputies of the server. A period is at most 62 days and
60 people; an absence of a private type has no type for a person who may not see it.
-}

import Json.Decode as D exposing (Decoder)
import Url.Builder


type alias Person =
    { id : Int, name : String, departmentId : Int, departmentName : String, country : String }


type alias Absence =
    { requestId : Int
    , employeeId : Int
    , kind : String
    , private : Bool
    , startDate : String
    , endDate : String
    , status : String
    , open : Bool
    }


type alias Holiday =
    { country : String, day : String, name : String }


type alias Coverage =
    { departmentId : Int, name : String, days : List String }


type alias Calendar =
    { from : String
    , to : String
    , scope : String
    , total : Int
    , people : List Person
    , absences : List Absence
    , holidays : List Holiday
    , coverage : List Coverage
    }


type alias Delegation =
    { id : Int
    , managerName : String
    , delegateId : Int
    , delegateName : String
    , fromDate : String
    , toDate : String
    , active : Bool
    , mine : Bool
    }


{-| `scope` is "team", "department" (the person's own) or a department id; a month is
its first day. Without a month the server shows the one of its own date.
-}
calendarPath : { scope : String, department : Maybe Int, month : Maybe ( String, String ) } -> String
calendarPath query =
    Url.Builder.absolute [ "api", "leave", "calendar" ]
        (Url.Builder.string "scope" query.scope
            :: (query.department |> Maybe.map (\id -> [ Url.Builder.int "department" id ]) |> Maybe.withDefault [])
            ++ (query.month |> Maybe.map (\( from, to ) -> [ Url.Builder.string "from" from, Url.Builder.string "to" to ]) |> Maybe.withDefault [])
        )


list : Decoder a -> Decoder (List a)
list item =
    D.oneOf [ D.list item, D.null [] ]


calendarDecoder : Decoder Calendar
calendarDecoder =
    D.map8 Calendar
        (D.field "from" D.string)
        (D.field "to" D.string)
        (D.field "scope" D.string)
        (D.field "total" D.int)
        (D.field "people" (list personDecoder))
        (D.field "absences" (list absenceDecoder))
        (D.field "holidays" (list holidayDecoder))
        (D.field "coverage" (list coverageDecoder))


personDecoder : Decoder Person
personDecoder =
    D.map5 Person
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "departmentId" D.int)
        (D.field "departmentName" D.string)
        (D.field "country" D.string)


absenceDecoder : Decoder Absence
absenceDecoder =
    D.map8 Absence
        (D.field "requestId" D.int)
        (D.field "employeeId" D.int)
        (D.field "type" D.string)
        (D.field "private" D.bool)
        (D.field "startDate" D.string)
        (D.field "endDate" D.string)
        (D.field "status" D.string)
        (D.field "open" D.bool)


holidayDecoder : Decoder Holiday
holidayDecoder =
    D.map3 Holiday (D.field "country" D.string) (D.field "day" D.string) (D.field "name" D.string)


coverageDecoder : Decoder Coverage
coverageDecoder =
    D.map3 Coverage (D.field "departmentId" D.int) (D.field "name" D.string) (D.field "days" (list D.string))


delegationsDecoder : Decoder (List Delegation)
delegationsDecoder =
    D.list delegationDecoder


delegationDecoder : Decoder Delegation
delegationDecoder =
    D.map8 Delegation
        (D.field "id" D.int)
        (D.field "managerName" D.string)
        (D.field "delegateId" D.int)
        (D.field "delegateName" D.string)
        (D.field "fromDate" D.string)
        (D.field "toDate" D.string)
        (D.field "active" D.bool)
        (D.field "mine" D.bool)
