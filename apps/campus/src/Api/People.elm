module Api.People exposing
    ( Child
    , Detail
    , Group
    , GuardianRef
    , SectionRow
    , Student
    , StudentRow
    , Trail
    , TrailChange
    , balanceDecoder
    , childrenDecoder
    , groupsDecoder
    , sectionRowDecoder
    , studentDecoder
    , studentRowDecoder
    , tileDecoder
    , trailDecoder
    )

{-| The types and decoders of students, guardians' children, groups and the teacher's sections.
-}

import Api.Json exposing (maybeInt, maybeString, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money as Money exposing (Money)


{-| One row of the students list. `full` is false for a limited row (a teacher who does not
teach the student): then there is no email.
-}
type alias StudentRow =
    { id : Int
    , number : String
    , firstName : String
    , lastName : String
    , yearLevel : Int
    , group : String
    , status : String
    , full : Bool
    , email : Maybe String
    , primaryGuardian : Maybe String
    , attendanceBp : Maybe Int
    , balance : Maybe Money
    }


{-| One row of the audit trail of a record, with the fields it changed.
-}
type alias Trail =
    { id : Int
    , at : Int
    , user : String
    , summary : String
    , changes : List TrailChange
    }


type alias TrailChange =
    { field : String, from : String, to : String }


type alias GuardianRef =
    { id : Int
    , name : String
    , relation : String
    , isPrimary : Bool
    , isBilling : Bool
    , email : String
    , phone : String
    , receivesMessages : Bool
    , portalAccess : Bool
    }


{-| What only a full view carries.
-}
type alias Detail =
    { email : String
    , phone : String
    , dateOfBirth : String
    , enrolledOn : String
    , leftOn : Maybe String
    , address : String
    , postalCode : String
    , city : String
    , notes : String
    , medicalNote : Maybe String
    , guardians : List GuardianRef
    , billingCurrency : String
    }


type alias Student =
    { id : Int
    , number : String
    , firstName : String
    , lastName : String
    , yearLevel : Int
    , group : String
    , status : String
    , version : Int
    , groupId : Maybe Int
    , detail : Maybe Detail
    , trail : List Trail
    }


type alias Group =
    { id : Int, name : String, yearLevel : Int }


type alias Child =
    { id : Int
    , number : String
    , firstName : String
    , lastName : String
    , yearLevel : Int
    , group : String
    }


type alias SectionRow =
    { id : Int
    , name : String
    , block : String
    , courseTitle : String
    , room : String
    , enrolled : Int
    , capacity : Int
    }


studentRowDecoder : Decoder StudentRow
studentRowDecoder =
    Decode.succeed StudentRow
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "yearLevel" Decode.int
        |> req "group" Decode.string
        |> req "status" Decode.string
        |> req "view" (Decode.map (\view -> view == "full") Decode.string)
        |> Decode.andThen (\build -> Decode.map build (maybeString "email"))
        |> Decode.andThen (\build -> Decode.map build (maybeString "primaryGuardian"))
        |> Decode.andThen (\build -> Decode.map build (maybeInt "attendanceBp"))
        |> Decode.map2 (|>) (Decode.maybe (Decode.field "balance" balanceDecoder))


{-| What a student or guardian has open: `{ minor, currency }`.
-}
balanceDecoder : Decoder Money
balanceDecoder =
    Decode.field "currency" Decode.string
        |> Decode.andThen (Money.currency >> Maybe.map Decode.succeed >> Maybe.withDefault (Decode.fail "unknown currency"))
        |> Decode.andThen (\unit -> Decode.field "minor" (Money.minorDecoder unit))


{-| The trail of a record: `[{ id, at, user, action, summary, detail }]` where `detail` is the
text of `{"changes":[{field, from, to}]}`.
-}
trailDecoder : Decoder (List Trail)
trailDecoder =
    Decode.oneOf
        [ Decode.field "trail" (Decode.list trailRow)
        , Decode.succeed []
        ]


trailRow : Decoder Trail
trailRow =
    Decode.map5 Trail
        (Decode.field "id" Decode.int)
        (Decode.field "at" Decode.int)
        (Decode.field "user" Decode.string)
        (Decode.field "summary" Decode.string)
        (Decode.field "detail" Decode.string
            |> Decode.map
                (\text ->
                    Decode.decodeString (Decode.field "changes" (Decode.list changeDecoder)) text
                        |> Result.withDefault []
                )
        )


changeDecoder : Decoder TrailChange
changeDecoder =
    Decode.map3 TrailChange
        (Decode.field "field" Decode.string)
        (Decode.field "from" (Decode.map scalar Decode.value))
        (Decode.field "to" (Decode.map scalar Decode.value))


scalar : Decode.Value -> String
scalar value =
    Decode.decodeValue (Decode.oneOf [ Decode.string, Decode.map String.fromInt Decode.int, Decode.map (\_ -> "") (Decode.null ()) ]) value
        |> Result.withDefault ""


studentDecoder : Decoder Student
studentDecoder =
    Decode.succeed Student
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "yearLevel" Decode.int
        |> req "group" Decode.string
        |> req "status" Decode.string
        |> req "version" Decode.int
        |> Decode.andThen (\build -> Decode.map build (maybeInt "groupId"))
        |> Decode.andThen
            (\build ->
                Decode.field "view" Decode.string
                    |> Decode.andThen
                        (\view ->
                            if view == "full" then
                                Decode.map2 (\detail trail -> build (Just detail) trail) detailDecoder trailDecoder

                            else
                                Decode.succeed (build Nothing [])
                        )
            )


detailDecoder : Decoder Detail
detailDecoder =
    Decode.succeed Detail
        |> req "email" Decode.string
        |> req "phone" Decode.string
        |> req "dateOfBirth" Decode.string
        |> req "enrolledOn" Decode.string
        |> Decode.andThen (\build -> Decode.map build (maybeString "leftOn"))
        |> req "address" Decode.string
        |> req "postalCode" Decode.string
        |> req "city" Decode.string
        |> req "notes" Decode.string
        |> Decode.andThen (\build -> Decode.map build (maybeString "medicalNote"))
        |> req "guardians" (Decode.list guardianDecoder)
        |> req "billingCurrency" Decode.string


guardianDecoder : Decoder GuardianRef
guardianDecoder =
    Decode.succeed GuardianRef
        |> req "id" Decode.int
        |> Decode.andThen
            (\build ->
                Decode.map2 (\first last -> build (first ++ " " ++ last))
                    (Decode.field "firstName" Decode.string)
                    (Decode.field "lastName" Decode.string)
            )
        |> req "relation" Decode.string
        |> req "isPrimary" Decode.bool
        |> req "isBilling" Decode.bool
        |> req "email" Decode.string
        |> req "phone" Decode.string
        |> req "receivesMessages" Decode.bool
        |> req "portalAccess" Decode.bool


groupsDecoder : Decoder (List Group)
groupsDecoder =
    Decode.list
        (Decode.map3 Group
            (Decode.field "id" Decode.int)
            (Decode.field "name" Decode.string)
            (Decode.field "yearLevel" Decode.int)
        )


childrenDecoder : Decoder (List Child)
childrenDecoder =
    Api.Json.listDecoder
        (Decode.succeed Child
            |> req "id" Decode.int
            |> req "number" Decode.string
            |> req "firstName" Decode.string
            |> req "lastName" Decode.string
            |> req "yearLevel" Decode.int
            |> req "group" Decode.string
        )


sectionRowDecoder : Decoder SectionRow
sectionRowDecoder =
    Decode.succeed SectionRow
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> req "block" Decode.string
        |> req "courseTitle" Decode.string
        |> req "room" Decode.string
        |> req "enrolled" Decode.int
        |> req "capacity" Decode.int


{-| `GET /api/dashboard/{tile}` answers `{ tile, value }`.
-}
tileDecoder : Decoder Int
tileDecoder =
    Decode.field "value" Decode.int
