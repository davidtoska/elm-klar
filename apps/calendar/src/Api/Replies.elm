module Api.Replies exposing (Inbox, Invitation, answers, key, list, respond, respondMany)

{-| Invitations and replies (N15a): `GET api/invitations` (one row per event with its next
occurrence, unanswered first), `POST api/events/<cal>/<id>/respond` and
`POST api/invitations/respond` (up to a hundred, all or nothing).
-}

import Api exposing (Failure)
import Api.Delegates as Delegates
import Api.Occurrences as Served exposing (Occurrence)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Url.Builder as Builder


type alias Invitation =
    { occurrence : Occurrence
    , organizerName : String
    , comment : String
    , description : String
    , rooms : List String
    , clashes : Int
    }


type alias Inbox =
    { items : List Invitation
    , total : Int
    , waiting : Int
    , actsFor : List Delegates.Person
    }


{-| `actsFor` are the people whose invitations the caller may answer too. The first argument of the
requests is such a person's address, or empty for the caller.
-}
type alias For =
    String


{-| The three answers, as the server names them.
-}
answers : List String
answers =
    [ "accepted", "tentative", "declined" ]


{-| One invitation: the event, not the date (a series is one invitation).
-}
key : Invitation -> String
key invitation =
    invitation.occurrence.calendarId ++ "/" ++ invitation.occurrence.eventId


decoder : Decoder Inbox
decoder =
    Decode.map4 Inbox
        (Decode.field "items" (Decode.list invitationDecoder))
        (Decode.field "total" Decode.int)
        (Decode.field "waiting" Decode.int)
        (Decode.field "actsFor" (Decode.list Delegates.person))


invitationDecoder : Decoder Invitation
invitationDecoder =
    Decode.map6 Invitation
        Served.occurrenceDecoder
        (Decode.field "organizerName" Decode.string)
        (Decode.field "comment" Decode.string)
        (Decode.field "description" Decode.string)
        (Decode.field "rooms" (Decode.list Decode.string))
        (Decode.field "clashes" Decode.int)


list : For -> Int -> (Result Failure Inbox -> msg) -> Cmd msg
list person page =
    Api.call
        { method = "GET"
        , path = Builder.relative [ "api", "invitations" ] [ Builder.int "page" page, Builder.int "pageSize" 50, Builder.string "for" person ]
        , key = Nothing
        , body = Nothing
        }
        decoder


{-| Answers one event; `at` names one occurrence of a series, `Nothing` answers all of it.
-}
respond : For -> { calendarId : String, eventId : String } -> { response : String, comment : String, at : Maybe Int } -> { path : String, body : Encode.Value }
respond person event answer =
    { path = Builder.relative [ "api", "events", event.calendarId, event.eventId, "respond" ] []
    , body =
        Encode.object
            ([ ( "response", Encode.string answer.response )
             , ( "comment", Encode.string answer.comment )
             , ( "for", Encode.string person )
             ]
                ++ (case answer.at of
                        Just ms ->
                            [ ( "scope", Encode.string "this" ), ( "originalStartMs", Encode.int ms ) ]

                        Nothing ->
                            [ ( "scope", Encode.string "all" ) ]
                   )
            )
    }


respondMany : For -> String -> String -> List Invitation -> { path : String, body : Encode.Value }
respondMany person response comment invitations =
    { path = "api/invitations/respond"
    , body =
        Encode.object
            [ ( "comment", Encode.string comment )
            , ( "for", Encode.string person )
            , ( "items"
              , Encode.list
                    (\i ->
                        Encode.object
                            [ ( "calendarId", Encode.string i.occurrence.calendarId )
                            , ( "eventId", Encode.string i.occurrence.eventId )
                            , ( "response", Encode.string response )
                            ]
                    )
                    invitations
              )
            ]
    }
