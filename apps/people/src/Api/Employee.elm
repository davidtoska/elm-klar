module Api.Employee exposing (Abilities, Access, ChainLink, Contact, Detail, Employee, EmployeeOption, HistoryEntry, JobRecord, PayBand, PayRecord, Records, Report, TrailEntry, Viewing, accessLogDecoder, canEdit, detailDecoder, employeeDecoder, employeeOptionsDecoder, employeePageDecoder, historyPageDecoder, recordsDecoder, reportsDecoder, seesPersonal, trailPageDecoder)

{-| The employee types of the server and their decoders.
-}

import Api exposing (Page, andMap, moment, optional, pageDecoder)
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


{-| One employee as the server gives it to this viewer. A group the viewer may not
see is absent from the JSON: its fields are `Nothing` and `access` says why.
-}
type alias Detail =
    { employee : Employee
    , country : String
    , birthDate : Maybe String
    , address : Maybe String
    , privatePhone : Maybe String
    , nationalId : Maybe String
    , bankAccount : Maybe String
    , contacts : Maybe (List Contact)
    , jobFamily : Maybe String
    , ftePercent : Maybe Int
    , probationEnd : Maybe String
    , noticeMonths : Maybe Int
    , salaryMinor : Maybe Int
    , currency : Maybe String
    , bonusPercent : Maybe Int
    , version : Int
    , updatedAt : Time.Posix
    , access : Access
    , chain : List ChainLink
    , can : Abilities
    , terminationDate : String
    }


{-| What the server lets this viewer open or start from the record. A tab, a button or a form
that it would refuse is not offered.
-}
type alias Abilities =
    { leave : Bool, reviews : Bool, activity : Bool, reportAbsence : Bool, proposeChange : Bool, confirmPrinted : Bool }


{-| The level of each field group for this viewer: "none", "limited", "view" or "edit".
-}
type alias Access =
    { personal : String, employment : String, compensation : String }


type alias Contact =
    { position : Int, name : String, relation : String, phone : String }


type alias ChainLink =
    { id : Int, name : String }


seesPersonal : Detail -> Bool
seesPersonal d =
    d.access.personal /= "none"


canEdit : Detail -> Bool
canEdit d =
    d.access.personal == "edit"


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
        |> andMap (D.oneOf [ D.field "country" D.string, D.succeed "" ])
        |> andMap (optional "birthDate" D.string)
        |> andMap (optional "address" D.string)
        |> andMap (optional "privatePhone" D.string)
        |> andMap (optional "nationalId" D.string)
        |> andMap (optional "bankAccount" D.string)
        |> andMap (optional "contacts" (D.list contactDecoder))
        |> andMap (optional "jobFamily" D.string)
        |> andMap (optional "ftePercent" D.int)
        |> andMap (optional "probationEnd" D.string)
        |> andMap (optional "noticeMonths" D.int)
        |> andMap (optional "salaryMinor" D.int)
        |> andMap (optional "currency" D.string)
        |> andMap (optional "bonusPercent" D.int)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "updatedAt" moment)
        |> andMap
            (D.field "access"
                (D.map3 Access (D.field "personal" D.string) (D.field "employment" D.string) (D.field "compensation" D.string))
            )
        |> andMap (D.oneOf [ D.field "chain" (D.list (D.map2 ChainLink (D.field "id" D.int) (D.field "name" D.string))), D.succeed [] ])
        |> andMap
            (D.field "can"
                (D.map6 Abilities
                    (D.field "leave" D.bool)
                    (D.field "reviews" D.bool)
                    (D.field "activity" D.bool)
                    (D.field "reportAbsence" D.bool)
                    (D.field "proposeChange" D.bool)
                    (D.field "confirmPrinted" D.bool)
                )
            )
        |> andMap (D.oneOf [ D.field "terminationDate" D.string, D.succeed "" ])


contactDecoder : Decoder Contact
contactDecoder =
    D.map4 Contact (D.field "position" D.int) (D.field "name" D.string) (D.field "relation" D.string) (D.field "phone" D.string)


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


{-| A job or pay record of `/records`, as far as the record page shows it.
-}
type alias JobRecord =
    { id : Int, effectiveFrom : String, effectiveTo : Maybe String, title : String, departmentName : String, managerName : String, location : String, level : Int, ftePercent : Int, reason : String, state : String }


type alias PayRecord =
    { id : Int, effectiveFrom : String, effectiveTo : Maybe String, salaryMinor : Int, currency : String, bonusPercent : Int, reason : String, state : String }


{-| The salary band of the person's job family and level, in the currency of the salary (pay
group only). `convertedFrom` is the currency the band was made in when that is another one.
-}
type alias PayBand =
    { minMinor : Int, midMinor : Int, maxMinor : Int, currency : String, convertedFrom : String }


{-| Job records need the employment group, pay records the compensation group: a
group the viewer may not see is `Nothing`.
-}
type alias Records =
    { job : Maybe (List JobRecord), pay : Maybe (List PayRecord), band : Maybe PayBand }


recordsDecoder : Decoder Records
recordsDecoder =
    let
        job =
            D.succeed JobRecord
                |> andMap (D.field "id" D.int)
                |> andMap (D.field "effectiveFrom" D.string)
                |> andMap (D.field "effectiveTo" (D.nullable D.string))
                |> andMap (D.field "title" D.string)
                |> andMap (D.field "departmentName" D.string)
                |> andMap (D.field "managerName" D.string)
                |> andMap (D.field "location" D.string)
                |> andMap (D.field "level" D.int)
                |> andMap (D.field "ftePercent" D.int)
                |> andMap (D.field "reason" D.string)
                |> andMap (D.field "state" D.string)

        pay =
            D.succeed PayRecord
                |> andMap (D.field "id" D.int)
                |> andMap (D.field "effectiveFrom" D.string)
                |> andMap (D.field "effectiveTo" (D.nullable D.string))
                |> andMap (D.field "salaryMinor" D.int)
                |> andMap (D.field "currency" D.string)
                |> andMap (D.field "bonusPercent" D.int)
                |> andMap (D.field "reason" D.string)
                |> andMap (D.field "state" D.string)
    in
    D.map3 Records
        (optional "job" (D.list job))
        (optional "pay" (D.list pay))
        (optional "band" (D.map5 PayBand (D.field "minMinor" D.int) (D.field "midMinor" D.int) (D.field "maxMinor" D.int) (D.field "currency" D.string) (D.field "convertedFrom" D.string)))


type alias Report =
    { id : Int
    , name : String
    , title : String
    , departmentName : String
    , reportCount : Int
    , belowCount : Int
    , status : String
    , noSuccessor : Bool
    }


reportsDecoder : Decoder (List Report)
reportsDecoder =
    D.field "items"
        (D.list
            (D.succeed Report
                |> andMap (D.field "id" D.int)
                |> andMap (D.field "name" D.string)
                |> andMap (D.field "title" D.string)
                |> andMap (D.field "departmentName" D.string)
                |> andMap (D.field "reportCount" D.int)
                |> andMap (D.field "belowCount" D.int)
                |> andMap (D.field "status" D.string)
                |> andMap (D.field "noSuccessor" D.bool)
            )
        )


{-| A line of the trail: an audit row or the creation of a job or pay record.
-}
type alias TrailEntry =
    { at : Time.Posix, kind : String, actor : String, summary : String }


trailPageDecoder : Decoder (Page TrailEntry)
trailPageDecoder =
    pageDecoder (D.map4 TrailEntry (D.field "at" moment) (D.field "kind" D.string) (D.field "actor" D.string) (D.field "summary" D.string))


{-| One line of "Who has seen my data".
-}
type alias Viewing =
    { viewer : String, group : String, day : String }


accessLogDecoder : Decoder (List Viewing)
accessLogDecoder =
    D.field "items" (D.list (D.map3 Viewing (D.field "viewer" D.string) (D.field "group" D.string) (D.field "day" D.string)))
