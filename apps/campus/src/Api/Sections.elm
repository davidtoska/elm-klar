module Api.Sections exposing
    ( Event
    , Roster
    , RosterRow
    , Section
    , SectionRow
    , Term
    , rosterDecoder
    , sectionDecoder
    , sectionRowDecoder
    , termsDecoder
    )

{-| The types and decoders of sections and their rosters (S6). No transport here.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)
import Time


type alias Term =
    { id : Int, name : String, status : String }


type alias SectionRow =
    { id : Int
    , name : String
    , block : String
    , courseCode : String
    , courseTitle : String
    , yearLevel : Int
    , capacity : Int
    , enrolled : Int
    , waiting : Int
    , status : String
    , room : String
    , teachers : String
    }


type alias Teacher =
    { staffId : Int, name : String, role : String }


type alias Section =
    { id : Int
    , name : String
    , block : String
    , courseId : Int
    , courseCode : String
    , courseTitle : String
    , yearLevel : Int
    , term : String
    , group : String
    , capacity : Int
    , enrolled : Int
    , waiting : Int
    , status : String
    , room : String
    , version : Int
    , teachers : List Teacher
    }


type alias RosterRow =
    { id : Int
    , studentId : Int
    , number : String
    , name : String
    , group : String
    , position : Maybe Int
    , medical : Bool
    , overrideReason : String
    , finalMark : String
    }


type alias Event =
    { id : Int, at : Time.Posix, kind : String, note : String, student : String, actor : String }


type alias Roster =
    { enrolled : List RosterRow
    , waiting : List RosterRow
    , events : List Event
    }


termsDecoder : Decoder (List Term)
termsDecoder =
    Decode.list
        (Decode.succeed Term
            |> req "id" Decode.int
            |> req "name" Decode.string
            |> req "status" Decode.string
        )


sectionRowDecoder : Decoder SectionRow
sectionRowDecoder =
    Decode.succeed SectionRow
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> req "block" Decode.string
        |> req "courseCode" Decode.string
        |> req "courseTitle" Decode.string
        |> req "yearLevel" Decode.int
        |> req "capacity" Decode.int
        |> req "enrolled" Decode.int
        |> req "waiting" Decode.int
        |> req "status" Decode.string
        |> req "room" Decode.string
        |> req "teachers" Decode.string


sectionDecoder : Decoder Section
sectionDecoder =
    Decode.succeed Section
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> req "block" Decode.string
        |> req "courseId" Decode.int
        |> req "courseCode" Decode.string
        |> req "courseTitle" Decode.string
        |> req "yearLevel" Decode.int
        |> req "term" Decode.string
        |> req "group" Decode.string
        |> req "capacity" Decode.int
        |> req "enrolled" Decode.int
        |> req "waiting" Decode.int
        |> req "status" Decode.string
        |> req "room" Decode.string
        |> req "version" Decode.int
        |> req "teachers"
            (Decode.list
                (Decode.succeed (\id first last role -> Teacher id (first ++ " " ++ last) role)
                    |> req "staffId" Decode.int
                    |> req "firstName" Decode.string
                    |> req "lastName" Decode.string
                    |> req "role" Decode.string
                )
            )


rosterRowDecoder : Decoder RosterRow
rosterRowDecoder =
    Decode.succeed (\id sid number first last group position medical override mark -> RosterRow id sid number (first ++ " " ++ last) group position medical override mark)
        |> req "id" Decode.int
        |> req "studentId" Decode.int
        |> req "number" Decode.string
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "group" Decode.string
        |> Decode.map2 (|>) (Api.Json.maybeInt "position")
        |> Decode.map2 (|>) (Decode.oneOf [ Decode.field "medical" Decode.bool, Decode.succeed False ])
        |> req "overrideReason" Decode.string
        |> req "finalMark" Decode.string


rosterDecoder : Decoder Roster
rosterDecoder =
    Decode.succeed Roster
        |> req "enrolled" (Decode.list rosterRowDecoder)
        |> req "waiting" (Decode.list rosterRowDecoder)
        |> req "events"
            (Decode.list
                (Decode.succeed Event
                    |> req "id" Decode.int
                    |> req "at" (Decode.map Time.millisToPosix Decode.int)
                    |> req "kind" Decode.string
                    |> req "note" Decode.string
                    |> req "student" Decode.string
                    |> req "actor" Decode.string
                )
            )
