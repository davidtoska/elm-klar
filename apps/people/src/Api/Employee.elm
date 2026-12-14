module Api.Employee exposing (Detail, Employee, EmployeeOption, HistoryEntry, SearchResult, detailDecoder, employeeDecoder, employeeOptionsDecoder, employeePageDecoder, historyPageDecoder, searchDecoder)

{-| The employee types of the server and their decoders.
-}

import Api exposing (Department, Page, andMap, departmentDecoder, moment, optional, pageDecoder)
import Json.Decode as D exposing (Decoder)
import Time


type alias Employee =
    { id : Int
    , number : String
    , firstName : String
    , lastName : String
    , email : String
    , phone : String
    , title : String
    , departmentId : Int
    , departmentName : String
    , managerId : Int
    , managerName : String
    , status : String
    , location : String
    , employmentType : String
    , hireDate : String
    , state : String
    , level : Int
    }


type alias Detail =
    { employee : Employee
    , birthDate : Maybe String
    , address : Maybe String
    , emergencyName : Maybe String
    , emergencyPhone : Maybe String
    , emergencyRelation : Maybe String
    , salaryMinor : Maybe Int
    , currency : Maybe String
    , bonusPercent : Maybe Int
    , version : Int
    , updatedAt : Time.Posix
    , seesPersonal : Bool
    , seesCompensation : Bool
    , canEdit : Bool
    }


type alias HistoryEntry =
    { id : Int, at : Time.Posix, actor : String, field : String, old : String, new : String }


type alias EmployeeOption =
    { id : Int, name : String, number : String, title : String }


employeeDecoder : Decoder Employee
employeeDecoder =
    D.succeed Employee
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "firstName" D.string)
        |> andMap (D.field "lastName" D.string)
        |> andMap (D.field "email" D.string)
        |> andMap (D.field "phone" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "departmentId" D.int)
        |> andMap (D.field "departmentName" D.string)
        |> andMap (D.field "managerId" D.int)
        |> andMap (D.field "managerName" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "location" D.string)
        |> andMap (D.field "employmentType" D.string)
        |> andMap (D.field "hireDate" D.string)
        |> andMap (D.oneOf [ D.field "state" D.string, D.succeed "" ])
        |> andMap (D.oneOf [ D.field "level" D.int, D.succeed 0 ])


detailDecoder : Decoder Detail
detailDecoder =
    D.succeed Detail
        |> andMap employeeDecoder
        |> andMap (optional "birthDate" D.string)
        |> andMap (optional "address" D.string)
        |> andMap (optional "emergencyName" D.string)
        |> andMap (optional "emergencyPhone" D.string)
        |> andMap (optional "emergencyRelation" D.string)
        |> andMap (optional "salaryMinor" D.int)
        |> andMap (optional "currency" D.string)
        |> andMap (optional "bonusPercent" D.int)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "updatedAt" moment)
        |> andMap (D.at [ "access", "personal" ] D.string |> D.map (\level -> level /= "none"))
        |> andMap (D.at [ "access", "compensation" ] D.string |> D.map (\level -> level /= "none"))
        |> andMap (D.at [ "access", "personal" ] D.string |> D.map (\level -> level == "edit"))


employeePageDecoder : Decoder (Page Employee)
employeePageDecoder =
    pageDecoder employeeDecoder


historyPageDecoder : Decoder (Page HistoryEntry)
historyPageDecoder =
    pageDecoder
        (D.map6 HistoryEntry (D.field "id" D.int) (D.field "at" moment) (D.field "actor" D.string) (D.field "field" D.string) (D.field "old" D.string) (D.field "new" D.string))


employeeOptionsDecoder : Decoder (List EmployeeOption)
employeeOptionsDecoder =
    D.field "items" (D.list (D.map4 EmployeeOption (D.field "id" D.int) (D.field "name" D.string) (D.field "number" D.string) (D.field "title" D.string)))


type alias SearchResult =
    { employees : List Employee, departments : List Department }


{-| The answer of the search used by the command palette.
-}
searchDecoder : Decoder SearchResult
searchDecoder =
    D.map2 SearchResult
        (D.field "employees" (D.list employeeDecoder))
        (D.field "departments" (D.list departmentDecoder))
