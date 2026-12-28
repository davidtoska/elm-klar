module Api.Tickets exposing
    ( Allow
    , Brief
    , Detail
    , Draft
    , Duplicate
    , Follower
    , History
    , LinkedArticle
    , Macro
    , MacroPreview
    , Message
    , MessagePage
    , NewActivity
    , Presence
    , QueueInfo
    , Tag
    , Ticket
    , Topic
    , allow
    , change
    , detail
    , draftSaved
    , macro
    , macroPreview
    , messagePage
    , newActivityOf
    , presence
    , queue
    , snoozeUntil
    , tags
    , ticket
    , topics
    )

{-| The tickets of the API: a ticket as the list shows it, the detail with its
conversation, and what a ticket refers to (tags, queues, macros).
-}

import Api exposing (Customer, maybeMoment, moment)
import Api.Attachments as Attachments exposing (Attachment)
import Api.Changes as Changes exposing (Change)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Sla exposing (Sla)
import Time


type alias Tag =
    { id : Int, name : String, color : String }


type alias Ticket =
    { id : Int
    , subject : String
    , status : String
    , priority : String
    , queueId : Int
    , queue : String
    , assigneeId : Maybe Int
    , assignee : Maybe String
    , customerId : Int
    , customer : String
    , orgId : Int
    , org : String
    , channel : String
    , tags : List Tag
    , createdAt : Time.Posix
    , updatedAt : Time.Posix
    , firstResponseDueAt : Time.Posix
    , resolutionDueAt : Time.Posix
    , firstRespondedAt : Maybe Time.Posix
    , resolvedAt : Maybe Time.Posix
    , version : Int
    , csat : Maybe Int
    , csatComment : String
    , sla : String
    , slaInfo : Sla
    , waitingOn : String
    , topicId : Maybe Int
    , topic : String
    , topicNb : String
    , mergedInto : Maybe Int
    , problemId : Maybe Int
    , followUpOf : Maybe Int
    , kind : String
    }


{-| A contact reason, or a product area when `parentId` is Nothing. `offered` is False when it or
its area is archived: lists still name it, a ticket cannot be given it.
-}
type alias Topic =
    { id : Int, parentId : Maybe Int, name : String, nameNb : String, offered : Bool }


{-| Whether I may do this to the ticket now, and why not.
-}
allow : String -> Detail -> Allow
allow action { allowed } =
    Dict.get action allowed |> Maybe.withDefault { ok = False, reason = "" }


{-| `bodyNb` is the Norwegian text of a line the app wrote itself, and empty for what people wrote.
-}
type alias Message =
    { id : Int, authorKind : String, authorName : String, internal : Bool, body : String, bodyNb : String, createdAt : Time.Posix, via : String, attachments : List Attachment }


type alias Brief =
    { id : Int, subject : String, status : String, createdAt : Time.Posix }


{-| A colleague who follows the ticket.
-}
type alias Follower =
    { id : Int, name : String }


brief : Decoder Brief
brief =
    D.map4 Brief (D.field "id" D.int) (D.field "subject" D.string) (D.field "status" D.string) (D.field "createdAt" moment)


type alias History =
    { at : Time.Posix, actor : String, action : String, summary : String, changes : List Change }


type alias Detail =
    { ticket : Ticket
    , messages : List Message
    , customer : Customer
    , related : List Brief
    , orgRelated : List Brief
    , followers : List Follower
    , history : List History
    , earlier : Int
    , allowed : Dict String Allow
    , draft : Maybe Draft
    , possibleDuplicate : Maybe Duplicate
    , problem : Maybe Brief
    , incidents : List Brief
    , incidentCount : Int
    , followUpOf : Maybe Brief
    , followUps : List Brief
    , articles : List LinkedArticle
    , unsent : List Attachment
    , snoozedUntil : Maybe Time.Posix
    }


{-| A knowledge-base article linked in a reply of the ticket.
-}
type alias LinkedArticle =
    { id : Int, title : String }


{-| The duplicate hint: another active ticket of the same customer and reason, `minutes` apart.
-}
type alias Duplicate =
    { id : Int, subject : String, minutes : Int, earlier : Bool }


{-| Whether the person may take an action on the ticket (reply, note, macro, update), and why not.
-}
type alias Allow =
    { ok : Bool, reason : String }


type alias Draft =
    { body : String, internal : Bool, updatedAt : Time.Posix }


{-| Earlier messages of a ticket: up to 50, oldest first, and how many come before them.
-}
type alias MessagePage =
    { items : List Message, earlier : Int }


{-| A macro rendered for one ticket, nothing written: the reply and what it changes.
-}
type alias MacroPreview =
    { macroId : Int, body : String, internal : Bool, customerLanguage : String, status : String, priority : String, tag : String, fallback : Bool }


type alias Macro =
    { id : Int, name : String, body : String, setStatus : String, setPriority : String }


type alias QueueInfo =
    { id : Int, name : String, open : Int }


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


tag : Decoder Tag
tag =
    D.map3 Tag (D.field "id" D.int) (D.field "name" D.string) (D.field "color" D.string)


tags : Decoder (List Tag)
tags =
    D.field "items" (D.list tag)


ticket : Decoder Ticket
ticket =
    D.succeed Ticket
        |> field "id" D.int
        |> field "subject" D.string
        |> field "status" D.string
        |> field "priority" D.string
        |> field "queueId" D.int
        |> field "queue" D.string
        |> field "assigneeId" (D.nullable D.int)
        |> field "assignee" (D.nullable D.string)
        |> field "customerId" D.int
        |> field "customer" D.string
        |> field "orgId" D.int
        |> field "org" D.string
        |> field "channel" D.string
        |> field "tags" (D.list tag)
        |> field "createdAt" moment
        |> field "updatedAt" moment
        |> field "firstResponseDueAt" moment
        |> field "resolutionDueAt" moment
        |> field "firstRespondedAt" maybeMoment
        |> field "resolvedAt" maybeMoment
        |> field "version" D.int
        |> field "csat" (D.nullable D.int)
        |> field "csatComment" D.string
        |> field "sla" (D.field "state" D.string)
        |> field "sla" Sla.decoder
        |> field "waitingOn" D.string
        |> field "topicId" (D.nullable D.int)
        |> field "topic" D.string
        |> field "topicNb" D.string
        |> D.map2 (|>) (D.oneOf [ D.field "mergedIntoId" (D.nullable D.int), D.succeed Nothing ])
        |> D.map2 (|>) (D.oneOf [ D.field "problemId" (D.nullable D.int), D.succeed Nothing ])
        |> D.map2 (|>) (D.oneOf [ D.field "followUpOf" (D.nullable D.int), D.succeed Nothing ])
        |> D.map2 (|>) (D.oneOf [ D.field "type" D.string, D.succeed "question" ])


topics : Decoder (List Topic)
topics =
    D.field "items"
        (D.list
            (D.map5 Topic (D.field "id" D.int) (D.field "parentId" (D.nullable D.int)) (D.field "name" D.string) (D.field "nameNb" D.string) (D.field "offered" D.bool))
        )


message : Decoder Message
message =
    D.succeed Message
        |> field "id" D.int
        |> field "authorKind" D.string
        |> field "authorName" D.string
        |> field "internal" D.bool
        |> field "body" D.string
        |> D.map2 (|>) (D.oneOf [ D.field "bodyNb" D.string, D.succeed "" ])
        |> field "createdAt" moment
        |> field "via" D.string
        |> D.map2 (|>) (D.oneOf [ D.field "attachments" (D.list Attachments.decoder), D.succeed [] ])


detail : Decoder Detail
detail =
    D.succeed Detail
        |> field "ticket" ticket
        |> field "messages" (D.list message)
        |> field "customer" Api.customer
        |> field "related" (D.list brief)
        |> field "orgRelated" (D.list brief)
        |> field "followers" (D.list (D.map2 Follower (D.field "id" D.int) (D.field "name" D.string)))
        |> field "history" (D.list (D.map5 History (D.field "at" moment) (D.field "user" D.string) (D.field "action" D.string) (D.field "summary" D.string) (D.field "detail" Changes.decoder)))
        |> field "earlier" D.int
        |> field "allowed" (D.dict (D.map2 Allow (D.field "ok" D.bool) (D.field "reason" D.string)))
        |> field "draft" (D.nullable draft)
        |> field "possibleDuplicate" (D.oneOf [ D.nullable (D.map4 Duplicate (D.field "id" D.int) (D.field "subject" D.string) (D.field "minutes" D.int) (D.field "earlier" D.bool)), D.succeed Nothing ])
        |> field "problem" (D.oneOf [ D.nullable brief, D.succeed Nothing ])
        |> field "incidents" (D.oneOf [ D.list brief, D.succeed [] ])
        |> field "incidentCount" (D.oneOf [ D.int, D.succeed 0 ])
        |> field "followUpOf" (D.oneOf [ D.nullable brief, D.succeed Nothing ])
        |> field "followUps" (D.oneOf [ D.list brief, D.succeed [] ])
        |> field "articles" (D.list (D.map2 LinkedArticle (D.field "id" D.int) (D.field "title" D.string)))
        |> field "unsent" (D.list Attachments.decoder)
        |> field "snoozedUntilAt" maybeMoment


draft : Decoder Draft
draft =
    D.map3 Draft (D.field "body" D.string) (D.field "internal" D.bool) (D.field "updatedAt" moment)


{-| The answer of PUT /tickets/{id}/draft: the kept draft, or null when it was deleted.
-}
draftSaved : Decoder (Maybe Draft)
draftSaved =
    D.field "draft" (D.nullable draft)


messagePage : Decoder MessagePage
messagePage =
    D.map2 MessagePage (D.field "items" (D.list message)) (D.field "earlier" D.int)


macroPreview : Decoder MacroPreview
macroPreview =
    D.succeed MacroPreview
        |> field "macroId" D.int
        |> field "body" D.string
        |> field "internal" D.bool
        |> field "customerLanguage" D.string
        |> D.map2 (|>) (D.at [ "changes", "status" ] D.string)
        |> D.map2 (|>) (D.at [ "changes", "priority" ] D.string)
        |> D.map2 (|>) (D.at [ "changes", "tag" ] D.string)
        |> D.map2 (|>) (D.field "fallback" D.bool)


macro : Decoder (List Macro)
macro =
    D.field "items"
        (D.list
            (D.map5 Macro (D.field "id" D.int) (D.field "name" D.string) (D.field "body" D.string) (D.field "setStatus" D.string) (D.field "setPriority" D.string))
        )


queue : Decoder (List QueueInfo)
queue =
    D.field "items" (D.list (D.map3 QueueInfo (D.field "id" D.int) (D.field "name" D.string) (D.field "open" D.int)))


{-| Someone else on the ticket: what they are doing, and when their draft was saved.
-}
type alias Presence =
    { userId : Int, name : String, mode : String, draftAt : Maybe Time.Posix }


{-| The answer of GET /tickets/{id}/presence: the others.
-}
presence : Decoder (List Presence)
presence =
    D.field "items"
        (D.list
            (D.map4 Presence
                (D.field "userId" D.int)
                (D.field "name" D.string)
                (D.field "mode" D.string)
                (D.field "draftAt" maybeMoment)
            )
        )


{-| The `current` of a 409 `newActivity`: what others wrote since, and the message id to send next.
-}
type alias NewActivity =
    { messages : List Message, lastMessageId : Int }


newActivityOf : Remote.Problem -> Maybe NewActivity
newActivityOf error =
    if KlarApi.code error == "newActivity" then
        Remote.extension "current" newActivity error

    else
        Nothing


newActivity : Decoder NewActivity
newActivity =
    D.map2 NewActivity (D.field "messages" (D.list message)) (D.field "lastMessageId" D.int)


{-| A day from now, for a snooze. Pressed again after a lost answer it is the time of the first press, so
that the server finds the ticket snoozed already and writes no second change; ten minutes later it is a new
wish. `asked` is the ticket and the time of the last press.
-}
snoozeUntil : Settings -> Int -> Maybe ( Int, Int ) -> Int
snoozeUntil settings id asked =
    let
        day =
            Time.posixToMillis (Maybe.withDefault (Time.millisToPosix 0) (Settings.now settings)) + 24 * 3600 * 1000
    in
    case asked of
        Just ( before, until ) ->
            if before == id && day - until < 10 * 60 * 1000 then
                until

            else
                day

        Nothing ->
            day


{-| The body of a change of who has the ticket, its status and whom it waits for: the rest stays
as it is.
-}
change : Ticket -> { assignee : Maybe Int, status : String, waitingOn : Maybe String } -> E.Value
change t wanted =
    E.object
        ([ ( "subject", E.string t.subject )
         , ( "status", E.string wanted.status )
         , ( "priority", E.string t.priority )
         , ( "queueId", E.int t.queueId )
         , ( "assigneeId", Maybe.map E.int wanted.assignee |> Maybe.withDefault E.null )
         , ( "tags", E.list (.id >> E.int) t.tags )
         , ( "version", E.int t.version )
         ]
            ++ (case wanted.waitingOn of
                    Just whom ->
                        [ ( "waitingOn", E.string whom ) ]

                    Nothing ->
                        []
               )
        )
