module Api.Messages exposing
    ( Choices
    , Count
    , Group
    , InboxItem
    , Message
    , MessageRow
    , Node
    , Recipient
    , Section
    , TabItem
    , choicesDecoder
    , countDecoder
    , day
    , draftBody
    , inboxDecoder
    , inboxItemDecoder
    , messageDecoder
    , messageRowDecoder
    , nodeText
    , recipientsDecoder
    , tabDecoder
    )

{-| The types and decoders of messages to guardians (S25): the rows of the list, one message,
the choices of an audience, the guardian's inbox and the Messages tabs. No transport here.
-}

import Api.Json exposing (maybeInt, req)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Time


{-| One part of an audience: the whole school (`school`), a year, a group or a section.
-}
type alias Node =
    { kind : String, id : Int, label : String }


type alias MessageRow =
    { id : Int
    , version : Int
    , subject : String
    , sender : String
    , status : String
    , audience : List Node
    , createdAt : Int
    , sentAt : Maybe Int
    , recipientCount : Int
    , readCount : Int
    }


type alias Message =
    { row : MessageRow
    , body : String
    , subjectNb : String
    , bodyNb : String
    }


type alias Group =
    { id : Int, name : String, yearLevel : Int }


type alias Section =
    { id : Int, name : String }


{-| What the sender may address: `office` the whole tree, `teacher` the own homeroom and sections.
-}
type alias Choices =
    { scope : String, years : List Int, groups : List Group, sections : List Section }


type alias Count =
    { guardians : Int, norwegian : Int, english : Int }


type alias Recipient =
    { guardianId : Int
    , guardian : String
    , language : String
    , studentId : Int
    , student : String
    , readAt : Maybe Int
    }


type alias InboxItem =
    { id : Int
    , subject : String
    , body : String
    , sender : String
    , sentAt : Int
    , student : String
    , readAt : Maybe Int
    , norwegian : Bool
    }


{-| A row of a Messages tab on a student or a guardian.
-}
type alias TabItem =
    { id : Int
    , subject : String
    , sender : String
    , sentAt : Int
    , recipientCount : Int
    , readCount : Int
    , read : Bool
    }


nodeDecoder : Decoder Node
nodeDecoder =
    Decode.map3 Node (Decode.field "kind" Decode.string) (Decode.oneOf [ Decode.field "id" Decode.int, Decode.succeed 0 ]) (Decode.field "label" Decode.string)


messageRowDecoder : Decoder MessageRow
messageRowDecoder =
    Decode.succeed MessageRow
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "subject" Decode.string
        |> req "sender" Decode.string
        |> req "status" Decode.string
        |> req "audience" (Decode.list nodeDecoder)
        |> req "createdAt" Decode.int
        |> Decode.andThen (\f -> Decode.map f (maybeInt "sentAt"))
        |> req "recipientCount" Decode.int
        |> req "readCount" Decode.int


messageDecoder : Decoder Message
messageDecoder =
    Decode.map4 Message
        messageRowDecoder
        (Decode.field "body" Decode.string)
        (Decode.field "subjectNb" Decode.string)
        (Decode.field "bodyNb" Decode.string)


choicesDecoder : Decoder Choices
choicesDecoder =
    Decode.map4 Choices
        (Decode.field "scope" Decode.string)
        (Decode.field "years" (Decode.list Decode.int))
        (Decode.field "groups" (Decode.list (Decode.map3 Group (Decode.field "id" Decode.int) (Decode.field "name" Decode.string) (Decode.field "yearLevel" Decode.int))))
        (Decode.field "sections" (Decode.list (Decode.map2 Section (Decode.field "id" Decode.int) (Decode.field "name" Decode.string))))


countDecoder : Decoder Count
countDecoder =
    Decode.map3 Count (Decode.field "guardians" Decode.int) (Decode.field "norwegian" Decode.int) (Decode.field "english" Decode.int)


recipientsDecoder : Decoder (List Recipient)
recipientsDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.succeed Recipient
                |> req "guardianId" Decode.int
                |> req "guardian" Decode.string
                |> req "language" Decode.string
                |> req "studentId" Decode.int
                |> req "student" Decode.string
                |> Decode.andThen (\f -> Decode.map f (maybeInt "readAt"))
            )
        )


inboxItemDecoder : Decoder InboxItem
inboxItemDecoder =
    Decode.succeed InboxItem
        |> req "id" Decode.int
        |> req "subject" Decode.string
        |> Decode.andThen (\f -> Decode.map f (Decode.oneOf [ Decode.field "body" Decode.string, Decode.succeed "" ]))
        |> req "sender" Decode.string
        |> req "sentAt" Decode.int
        |> req "student" Decode.string
        |> Decode.andThen (\f -> Decode.map f (maybeInt "readAt"))
        |> req "norwegian" Decode.bool


{-| The inbox: the items and how many are unread.
-}
inboxDecoder : Decoder ( List InboxItem, Int )
inboxDecoder =
    Decode.map2 Tuple.pair (Decode.field "items" (Decode.list inboxItemDecoder)) (Decode.field "unread" Decode.int)


tabDecoder : Decoder (List TabItem)
tabDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.succeed TabItem
                |> req "id" Decode.int
                |> req "subject" Decode.string
                |> req "sender" Decode.string
                |> req "sentAt" Decode.int
                |> req "recipientCount" Decode.int
                |> req "readCount" Decode.int
                |> req "read" Decode.bool
            )
        )


{-| The body of a draft, to create (version 0) or to change.
-}
draftBody :
    { version : Int, subject : String, body : String, subjectNb : String, bodyNb : String, audience : List Node }
    -> Encode.Value
draftBody draft =
    Encode.object
        [ ( "version", Encode.int draft.version )
        , ( "subject", Encode.string draft.subject )
        , ( "body", Encode.string draft.body )
        , ( "subjectNb", Encode.string draft.subjectNb )
        , ( "bodyNb", Encode.string draft.bodyNb )
        , ( "audience", Encode.list nodeBody draft.audience )
        ]


nodeBody : Node -> Encode.Value
nodeBody node =
    Encode.object [ ( "kind", Encode.string node.kind ), ( "id", Encode.int node.id ) ]


{-| "Group 10A, Year 10": the audience of a row in words (labels come from the server in the
language of the sender when it was saved).
-}
nodeText : List Node -> String
nodeText nodes =
    String.join ", " (List.map .label nodes)


{-| The calendar day (`2026-12-14`) of a moment.
-}
day : Int -> String
day millis =
    let
        posix =
            Time.millisToPosix millis

        month =
            case Time.toMonth Time.utc posix of
                Time.Jan ->
                    1

                Time.Feb ->
                    2

                Time.Mar ->
                    3

                Time.Apr ->
                    4

                Time.May ->
                    5

                Time.Jun ->
                    6

                Time.Jul ->
                    7

                Time.Aug ->
                    8

                Time.Sep ->
                    9

                Time.Oct ->
                    10

                Time.Nov ->
                    11

                Time.Dec ->
                    12

        pad n =
            if n < 10 then
                "0" ++ String.fromInt n

            else
                String.fromInt n
    in
    String.fromInt (Time.toYear Time.utc posix) ++ "-" ++ pad month ++ "-" ++ pad (Time.toDay Time.utc posix)
