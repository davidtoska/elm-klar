module Api.Admin exposing
    ( Note
    , OutboxRow
    , Settings
    , Staff
    , StaffData
    , notesDecoder
    , outboxDecoder
    , settingsDecoder
    , settingsEncode
    , staffDataDecoder
    , staffDecoder
    )

{-| Outbox, staff, platform settings and internal notes (E3): the types and decoders.
-}

import Api.Json as Json
import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Time


type alias OutboxRow =
    { id : Int
    , tenantId : Int
    , tenantName : String
    , to : String
    , kind : String
    , subject : String
    , body : String
    , at : Time.Posix
    }


outboxDecoder : Decoder OutboxRow
outboxDecoder =
    Decode.map8 OutboxRow
        (Decode.field "id" Decode.int)
        (Decode.field "tenantId" Decode.int)
        (Decode.field "tenantName" Decode.string)
        (Decode.field "to" Decode.string)
        (Decode.field "kind" Decode.string)
        (Decode.field "subject" Decode.string)
        (Decode.field "body" Decode.string)
        (Decode.field "at" Json.momentOr)


type alias Staff =
    { id : Int
    , name : String
    , email : String
    , role : String
    , active : Bool
    , mfa : String
    , lastSeenAt : Maybe Time.Posix
    , version : Int
    }


staffDecoder : Decoder Staff
staffDecoder =
    Decode.map8 Staff
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "email" Decode.string)
        (Decode.field "role" Decode.string)
        (Decode.field "active" Decode.bool)
        (Decode.field "mfa" Decode.string)
        (Decode.field "lastSeenAt" (Decode.nullable Json.moment))
        (Decode.field "version" Decode.int)


{-| The staff list with the fixed role table: for each role the platform permissions it holds.
-}
type alias StaffData =
    { items : List Staff
    , roles : List { role : String, permissions : List String }
    , permissions : List String
    }


staffDataDecoder : Decoder StaffData
staffDataDecoder =
    Decode.map3 StaffData
        (Decode.field "items" (Decode.list staffDecoder))
        (Decode.field "roles"
            (Decode.list
                (Decode.map2 (\role permissions -> { role = role, permissions = permissions })
                    (Decode.field "role" Decode.string)
                    (Decode.field "permissions" (Decode.list Decode.string))
                )
            )
        )
        (Decode.field "permissions" (Decode.list Decode.string))


type alias Settings =
    { sellerName : String
    , sellerAddress : String
    , sellerOrgNumber : String
    , dunningDays : List Int
    , paymentTermsDays : Int
    , templates : Dict String { subject : String, body : String }
    , templateKinds : List String
    , version : Int
    }


settingsDecoder : Decoder Settings
settingsDecoder =
    Decode.map8 Settings
        (Decode.field "sellerName" Decode.string)
        (Decode.field "sellerAddress" Decode.string)
        (Decode.field "sellerOrgNumber" Decode.string)
        (Decode.field "dunningDays" (Decode.list Decode.int))
        (Decode.field "paymentTermsDays" Decode.int)
        (Decode.field "templates"
            (Decode.dict
                (Decode.map2 (\subject body -> { subject = subject, body = body })
                    (Decode.field "subject" Decode.string)
                    (Decode.field "body" Decode.string)
                )
            )
        )
        (Decode.field "templateKinds" (Decode.list Decode.string))
        (Decode.field "version" Decode.int)


settingsEncode : Settings -> Encode.Value
settingsEncode s =
    Encode.object
        [ ( "sellerName", Encode.string s.sellerName )
        , ( "sellerAddress", Encode.string s.sellerAddress )
        , ( "sellerOrgNumber", Encode.string s.sellerOrgNumber )
        , ( "dunningDays", Encode.list Encode.int s.dunningDays )
        , ( "paymentTermsDays", Encode.int s.paymentTermsDays )
        , ( "templates"
          , Encode.dict identity
                (\x -> Encode.object [ ( "subject", Encode.string x.subject ), ( "body", Encode.string x.body ) ])
                s.templates
          )
        , ( "version", Encode.int s.version )
        ]


type alias Note =
    { id : Int
    , parentId : Int
    , authorName : String
    , body : String
    , at : Time.Posix
    , editedAt : Maybe Time.Posix
    , resolved : Bool
    }


noteDecoder : Decoder Note
noteDecoder =
    Decode.map7 Note
        (Decode.field "id" Decode.int)
        (Decode.field "parentId" Decode.int)
        (Decode.field "authorName" Decode.string)
        (Decode.field "body" Decode.string)
        (Decode.field "at" Json.momentOr)
        (Decode.field "editedAt" (Decode.nullable Json.moment))
        (Decode.field "resolved" Decode.bool)


notesDecoder : Decoder (List Note)
notesDecoder =
    Decode.field "items" (Decode.list noteDecoder)
