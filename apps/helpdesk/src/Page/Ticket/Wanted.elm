module Page.Ticket.Wanted exposing (Fields, Values, Wanted, encode, fields, form, keepLater, keepOwnStatus, unlessStatusMoved, wantedOf)

{-| What a save of the ticket's properties asks for, and the fields it comes from.
-}

import Api.Tickets as Api
import Copy
import Copy.Properties as Props
import Copy.Session as Copy
import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)


{-| What a save asks for: the fields a person can change on the page.
-}
type alias Wanted =
    { status : String
    , waitingOn : String
    , priority : String
    , queue : Int
    , assignee : Maybe Int
    , tags : List Int
    , topic : Maybe Int
    }


type alias Fields =
    { priority : Form.Field (Maybe String)
    , queue : Form.Field (Maybe Int)
    , assignee : Form.Field (Maybe Int)
    , tags : Form.Field (List Int)
    , followers : Form.Field (List Int)
    }


type alias Values =
    { priority : String
    , queue : Int
    , assignee : Maybe Int
    , tags : List Int
    , followers : List Int
    }


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "ticket-props" Fields Values
        |> Spec.with (Spec.choice Ids.string (Copy.priority l) |> Spec.required |> Spec.serverKey "priority")
        |> Spec.with (Spec.choice Ids.int (Copy.queue l) |> Spec.required |> Spec.serverKey "queueId")
        |> Spec.with (Spec.choice Ids.int (Copy.assigneeLabel l) |> Spec.serverKey "assigneeId")
        |> Spec.with (Spec.choices Ids.int (Copy.tags l) |> Spec.serverKey "tags")
        |> Spec.with (Spec.choices Ids.int (Props.followers l) |> Spec.serverKey "userIds")
        |> Spec.build


fields : Locale -> Fields
fields l =
    Form.fields (form l)


wantedOf : Api.Ticket -> Wanted
wantedOf ticket =
    { status = ticket.status
    , waitingOn = ticket.waitingOn
    , priority = ticket.priority
    , queue = ticket.queueId
    , assignee = ticket.assigneeId
    , tags = List.map .id ticket.tags |> List.sort
    , topic = ticket.topicId
    }


{-| The fields changed after the save went out (`now` against `sent`) keep the person's value, the
others take `base`.
-}
keepLater : { sent : Wanted, now : Wanted } -> Wanted -> Wanted
keepLater { sent, now } base =
    let
        later field =
            if field now == field sent then
                field base

            else
                field now
    in
    { base
        | priority = later .priority
        , queue = later .queue
        , assignee = later .assignee
        , tags = later .tags
        , topic = later .topic
    }


{-| A change that did not move the status must not carry the old status back later: the
server may have opened a new ticket meanwhile. An empty status means "the ticket's own".
-}
unlessStatusMoved : Wanted -> Wanted -> Wanted
unlessStatusMoved wanted before =
    if wanted.status == before.status then
        { before | status = "", waitingOn = "" }

    else
        before


{-| The change as asked, without a status the person did not move.
-}
keepOwnStatus : Wanted -> Wanted -> Wanted
keepOwnStatus wanted before =
    if wanted.status == before.status then
        { wanted | status = "", waitingOn = "" }

    else
        wanted


encode : Api.Ticket -> Wanted -> E.Value
encode ticket wanted =
    E.object
        [ ( "subject", E.string ticket.subject )
        , ( "status", E.string wanted.status )
        , ( "waitingOn"
          , if wanted.status == "pending" then
                E.string
                    (if wanted.waitingOn == "" then
                        "customer"

                     else
                        wanted.waitingOn
                    )

            else
                E.string ""
          )
        , ( "priority", E.string wanted.priority )
        , ( "queueId", E.int wanted.queue )
        , ( "assigneeId", Maybe.map E.int wanted.assignee |> Maybe.withDefault E.null )
        , ( "tags", E.list E.int wanted.tags )
        , ( "topicId", Maybe.map E.int wanted.topic |> Maybe.withDefault E.null )
        , ( "version", E.int ticket.version )
        ]
