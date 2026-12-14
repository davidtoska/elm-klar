module Api.Employee exposing (Detail, Employee, EmployeeOption, HistoryEntry, SearchResult, detailDecoder, employeeDecoder, employeeOptionsDecoder, employeePageDecoder, historyPageDecoder, searchDecoder, unchangedJobFields)

{-| The employee types of the server and their decoders.
-}

import Api exposing (Department, Page, andMap, departmentDecoder, moment, optional, pageDecoder)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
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
    }


type alias Detail =
    { employee : Employee
    , birthDate : Maybe String
    , address : Maybe String
    , emergencyName : Maybe String
    , emergencyPhone : Maybe String
    , emergencyRelation : Maybe String
    , salary : Maybe Int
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


detailDecoder : Decoder Detail
detailDecoder =
    D.succeed Detail
        |> andMap employeeDecoder
        |> andMap (optional "birthDate" D.string)
        |> andMap (optional "address" D.string)
        |> andMap (optional "emergencyName" D.string)
        |> andMap (optional "emergencyPhone" D.string)
        |> andMap (optional "emergencyRelation" D.string)
        |> andMap (optional "salary" D.int)
        |> andMap (optional "currency" D.string)
        |> andMap (optional "bonusPercent" D.int)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "updatedAt" moment)
        |> andMap (D.at [ "access", "seesPersonal" ] D.bool)
        |> andMap (D.at [ "access", "seesCompensation" ] D.bool)
        |> andMap (D.at [ "access", "canEdit" ] D.bool)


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


{-| The job and pay fields of a record as the server's update still asks for them,
unchanged: the edit form of S4a changes personal details only (S5 refuses these
fields and S7 brings job and pay edits back).
-}
unchangedJobFields : Detail -> List ( String, E.Value )
unchangedJobFields d =
    let
        e =
            d.employee
    in
    [ ( "title", E.string e.title )
    , ( "departmentId", E.int e.departmentId )
    , ( "managerId", E.int e.managerId )
    , ( "status", E.string e.status )
    , ( "location", E.string e.location )
    , ( "employmentType", E.string e.employmentType )
    , ( "hireDate", E.string e.hireDate )
    , ( "salary", E.int (Maybe.withDefault 0 d.salary) )
    , ( "currency", E.string (Maybe.withDefault "NOK" d.currency) )
    , ( "bonusPercent", E.int (Maybe.withDefault 0 d.bonusPercent) )
    ]
