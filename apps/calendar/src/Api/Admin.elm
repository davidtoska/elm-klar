module Api.Admin exposing (Access, NewPerson, Plan, access, change, create, offboard, plan)

{-| What an administrator does with the people of the company (N13b): a new person, a role, a manager,
leaving the company, and the table of roles and permissions.
-}

import Api exposing (Failure)
import Api.People as People exposing (Person)
import Api.Write exposing (Request)
import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Url.Builder as Builder


type alias NewPerson =
    { name : String, email : String, title : String, department : String, site : String, role : String, manager : String }


{-| What a person still organises for others: meetings, how many of them repeat and hold a room, and
who could take them over.
-}
type alias Plan =
    { person : Person, meetings : Int, series : Int, rooms : Int, manager : Maybe String }


{-| The roles, and for each permission the roles that hold it.
-}
type alias Access =
    { roles : List String, table : Dict String (List String) }


item : Decoder a -> Decoder a
item =
    Decode.field "item"


create : NewPerson -> Request Person
create new =
    { method = "POST"
    , path = "api/people"
    , body =
        Encode.object
            [ ( "name", Encode.string new.name )
            , ( "email", Encode.string new.email )
            , ( "title", Encode.string new.title )
            , ( "department", Encode.string new.department )
            , ( "site", Encode.string new.site )
            , ( "role", Encode.string new.role )
            , ( "manager", Encode.string new.manager )
            ]
    , decoder = item People.personDecoder
    }


{-| Changes some fields of a person, at the version they were read at.
-}
change : Person -> List ( String, Encode.Value ) -> Request Person
change person fields =
    { method = "PATCH"
    , path = Builder.relative [ "api", "people", person.email ] []
    , body = Encode.object (( "version", Encode.int person.version ) :: fields)
    , decoder = item People.personDecoder
    }


plan : String -> (Result Failure Plan -> msg) -> Cmd msg
plan email =
    Api.call { method = "GET", path = Builder.relative [ "api", "people", email, "offboard" ] [], key = Nothing, body = Nothing }
        (item
            (Decode.map5 Plan
                (Decode.field "person" People.personDecoder)
                (Decode.field "meetings" Decode.int)
                (Decode.field "series" Decode.int)
                (Decode.field "rooms" Decode.int)
                (Decode.field "manager" (Decode.nullable (Decode.field "name" Decode.string)))
            )
        )


offboard : Person -> { meetings : String, note : String } -> Request Person
offboard person how =
    { method = "POST"
    , path = Builder.relative [ "api", "people", person.email, "offboard" ] []
    , body = Encode.object [ ( "meetings", Encode.string how.meetings ), ( "note", Encode.string how.note ), ( "version", Encode.int person.version ) ]
    , decoder = item People.personDecoder
    }


access : (Result Failure Access -> msg) -> Cmd msg
access =
    Api.call { method = "GET", path = "api/permissions", key = Nothing, body = Nothing }
        (Decode.map2 Access
            (Decode.field "roles" (Decode.list Decode.string))
            (Decode.field "table" (Decode.dict (Decode.list Decode.string)))
        )
