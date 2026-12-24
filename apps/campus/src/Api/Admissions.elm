module Api.Admissions exposing
    ( Application
    , Board
    , Detail
    , Document
    , Event
    , Intake
    , Intakes
    , Stage
    , Year
    , boardDecoder
    , detailDecoder
    , hasContact
    , intakesDecoder
    , legal
    , name
    , placed
    )

{-| Admissions (S28, S29): the board of one intake year and year level, one application with its
documents and history, and the places. The rules that only decide what to offer the person live here
too; the server has the same rules and the last word. No transport here.
-}

import Api.Json exposing (maybeInt, maybeString, req)
import Json.Decode as Decode exposing (Decoder)


type alias Application =
    { id : Int
    , version : Int
    , number : String
    , intakeYearId : Int
    , yearLevel : Int
    , firstName : String
    , lastName : String
    , dateOfBirth : Maybe String
    , currentSchool : String
    , stage : String
    , daysInStage : Int
    , guardianName : String
    , guardianEmail : String
    , guardianPhone : String
    , interviewAt : Maybe String
    , score : Maybe Int
    , offerExpiresOn : Maybe String
    , lapsed : Bool
    , decisionNote : String
    , source : String
    , siblingOf : Maybe Int
    , sibling : String
    , studentId : Maybe Int
    , documents : Int
    }


type alias Stage =
    { stage : String, total : Int, cards : List Application }


type alias Board =
    { intakeYearId : Int
    , yearLevel : Int
    , places : Int
    , intakeVersion : Int
    , taken : Int
    , interviewLimit : Int
    , stages : List Stage
    }


type alias Document =
    { kind : String, receivedOn : Maybe String }


type alias Event =
    { id : Int, at : Int, actor : String, from : String, to : String, note : String }


type alias Detail =
    { application : Application, documents : List Document, events : List Event }


type alias Year =
    { id : Int, name : String }


type alias Intake =
    { yearId : Int, yearLevel : Int, places : Int, taken : Int, applications : Int }


type alias Intakes =
    { years : List Year, items : List Intake }


name : Application -> String
name a =
    a.firstName ++ " " ++ a.lastName


{-| The stages whose applicants hold a place.
-}
placed : String -> Bool
placed stage =
    List.member stage [ "offered", "accepted", "enrolled" ]


{-| Applied and every stage after it need a date of birth and a way to reach a guardian.
-}
hasContact : Application -> Bool
hasContact a =
    a.dateOfBirth /= Nothing && a.guardianName /= "" && (a.guardianEmail /= "" || a.guardianPhone /= "")


{-| May an application go from the first stage to the second? The state machine of the server.
-}
legal : String -> String -> Bool
legal from to =
    if from == "enrolled" || from == "withdrawn" then
        False

    else if to == "withdrawn" || to == "declined" then
        from /= "declined"

    else
        List.member ( from, to )
            [ ( "inquiry", "applied" )
            , ( "applied", "reviewing" )
            , ( "reviewing", "interview" )
            , ( "reviewing", "waitlisted" )
            , ( "interview", "offered" )
            , ( "interview", "waitlisted" )
            , ( "waitlisted", "offered" )
            , ( "offered", "accepted" )
            , ( "accepted", "enrolled" )
            , ( "declined", "reviewing" )
            ]


applicationDecoder : Decoder Application
applicationDecoder =
    Decode.succeed Application
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "number" Decode.string
        |> req "intakeYearId" Decode.int
        |> req "yearLevel" Decode.int
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> optional (maybeString "dateOfBirth")
        |> req "currentSchool" Decode.string
        |> req "stage" Decode.string
        |> req "daysInStage" Decode.int
        |> req "guardianName" Decode.string
        |> req "guardianEmail" Decode.string
        |> req "guardianPhone" Decode.string
        |> optional (maybeString "interviewAt")
        |> optional (maybeInt "score")
        |> optional (maybeString "offerExpiresOn")
        |> req "lapsed" Decode.bool
        |> req "decisionNote" Decode.string
        |> req "source" Decode.string
        |> optional (maybeInt "siblingOf")
        |> req "sibling" Decode.string
        |> optional (maybeInt "studentId")
        |> req "documents" Decode.int


optional : Decoder a -> Decoder (a -> b) -> Decoder b
optional decoder =
    Decode.map2 (|>) decoder


boardDecoder : Decoder Board
boardDecoder =
    Decode.map7 Board
        (Decode.field "intakeYearId" Decode.int)
        (Decode.field "yearLevel" Decode.int)
        (Decode.field "places" Decode.int)
        (Decode.field "intakeVersion" Decode.int)
        (Decode.field "taken" Decode.int)
        (Decode.field "interviewLimit" Decode.int)
        (Decode.field "stages"
            (Decode.list
                (Decode.map3 Stage
                    (Decode.field "stage" Decode.string)
                    (Decode.field "total" Decode.int)
                    (Decode.field "cards" (Decode.list applicationDecoder))
                )
            )
        )


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map3 Detail
        (Decode.field "application" applicationDecoder)
        (Decode.field "documents" (Decode.list (Decode.map2 Document (Decode.field "kind" Decode.string) (maybeString "receivedOn"))))
        (Decode.field "events"
            (Decode.list
                (Decode.map6 Event
                    (Decode.field "id" Decode.int)
                    (Decode.field "at" Decode.int)
                    (Decode.field "actor" Decode.string)
                    (Decode.field "from" Decode.string)
                    (Decode.field "to" Decode.string)
                    (Decode.field "note" Decode.string)
                )
            )
        )


intakesDecoder : Decoder Intakes
intakesDecoder =
    Decode.map2 Intakes
        (Decode.field "years" (Decode.list (Decode.map2 Year (Decode.field "id" Decode.int) (Decode.field "name" Decode.string))))
        (Decode.field "items"
            (Decode.list
                (Decode.map5 Intake
                    (Decode.field "yearId" Decode.int)
                    (Decode.field "yearLevel" Decode.int)
                    (Decode.field "places" Decode.int)
                    (Decode.field "taken" Decode.int)
                    (Decode.field "applications" Decode.int)
                )
            )
        )
