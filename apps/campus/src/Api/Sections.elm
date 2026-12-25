module Api.Sections exposing
    ( Alternative
    , Candidate
    , Consequences
    , Event
    , Promotion
    , Roster
    , RosterRow
    , Section
    , SectionRow
    , StudentEnrolment
    , Term
    , candidatesDecoder
    , consequencesDecoder
    , promotionsDecoder
    , rosterDecoder
    , sectionDecoder
    , sectionRowDecoder
    , studentEnrolmentsDecoder
    , termsDecoder
    )

{-| The types and decoders of sections and their rosters (S6). No transport here.
-}

import Api.Json exposing (req)
import Api.Timetable exposing (Meeting)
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
    , termStatus : String
    , group : String
    , capacity : Int
    , enrolled : Int
    , waiting : Int
    , status : String
    , room : String
    , version : Int
    , teachers : List Teacher
    , meetings : List Meeting
    , openLessons : Int
    }


type alias RosterRow =
    { id : Int
    , version : Int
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
    { version : Int
    , acceptsChanges : Bool
    , enrolled : List RosterRow
    , waiting : List RosterRow
    , events : List Event
    }


{-| One student who could be added to a section, with the server's verdict (outcome `enrol`, `wait` or
`blocked`) and the columns of the roster editor.
-}
type alias Candidate =
    { studentId : Int
    , name : String
    , number : String
    , groupId : Int
    , group : String
    , load : Int
    , outcome : String
    , position : Maybe Int
    , reasons : List String
    , messages : List String
    , overridable : Bool
    }


type alias Alternative =
    { sectionId : Int, name : String, block : String, capacity : Int, enrolled : Int }


type alias StudentEnrolment =
    { id : Int
    , version : Int
    , sectionId : Int
    , section : String
    , block : String
    , term : String
    , termStatus : String
    , status : String
    , position : Int
    , finalMark : Maybe String
    , alternatives : List Alternative
    }


{-| What dropping, moving or withdrawing promoted from a waiting list.
-}
type alias Promotion =
    { name : String, skipped : Bool }


type alias Consequences =
    { student : String, consequences : List String }


candidatesDecoder : Decoder (List Candidate)
candidatesDecoder =
    Decode.field "items" (Decode.list candidateDecoder)


candidateDecoder : Decoder Candidate
candidateDecoder =
    Decode.succeed Candidate
        |> req "studentId" Decode.int
        |> req "name" Decode.string
        |> opt "number" Decode.string ""
        |> opt "groupId" Decode.int 0
        |> opt "group" Decode.string ""
        |> opt "load" Decode.int 0
        |> req "outcome" Decode.string
        |> Decode.map2 (|>) (Api.Json.maybeInt "position")
        |> req "reasons" (Decode.list Decode.string)
        |> req "messages" (Decode.list Decode.string)
        |> req "overridable" Decode.bool


opt : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
opt name decoder fallback =
    Decode.map2 (|>) (Decode.oneOf [ Decode.field name decoder, Decode.succeed fallback ])


studentEnrolmentsDecoder : Decoder (List StudentEnrolment)
studentEnrolmentsDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.succeed StudentEnrolment
                |> req "id" Decode.int
                |> req "version" Decode.int
                |> req "sectionId" Decode.int
                |> req "section" Decode.string
                |> req "block" Decode.string
                |> req "term" Decode.string
                |> req "termStatus" Decode.string
                |> req "status" Decode.string
                |> req "position" Decode.int
                |> Decode.map2 (|>) (Decode.maybe (Decode.field "finalMark" Decode.string))
                |> req "alternatives"
                    (Decode.list
                        (Decode.succeed Alternative
                            |> req "sectionId" Decode.int
                            |> req "name" Decode.string
                            |> req "block" Decode.string
                            |> req "capacity" Decode.int
                            |> req "enrolled" Decode.int
                        )
                    )
            )
        )


promotionsDecoder : Decoder (List Promotion)
promotionsDecoder =
    Decode.field "promoted"
        (Decode.list
            (Decode.map2 Promotion
                (Decode.field "name" Decode.string)
                (Decode.field "skipped" Decode.bool)
            )
        )


consequencesDecoder : Decoder Consequences
consequencesDecoder =
    Decode.map2 Consequences
        (Decode.field "student" Decode.string)
        (Decode.field "consequences" (Decode.list Decode.string))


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
        |> req "termStatus" Decode.string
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
        |> req "meetings" (Decode.list Api.Timetable.meetingDecoder)
        |> req "openLessons" Decode.int


rosterRowDecoder : Decoder RosterRow
rosterRowDecoder =
    Decode.succeed (\id version sid number first last group position medical override mark -> RosterRow id version sid number (first ++ " " ++ last) group position medical override mark)
        |> req "id" Decode.int
        |> req "version" Decode.int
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
        |> req "version" Decode.int
        |> req "acceptsChanges" Decode.bool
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
