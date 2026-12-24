module Api.Organisations exposing (Detail, OpenTicket, PlanChange, blank, detail, planChange)

{-| `POST /api/organisations`, `GET` and `PUT /api/organisations/{id}` (screen 12) and the question the form asks
before a save: how many active tickets another plan moves.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Klar.Money as Money


type alias OpenTicket =
    { id : Int
    , subject : String
    , status : String
    , priority : String
    , queue : String
    , slaPlan : String
    , assignee : String
    }


type alias Detail =
    { organisation : Api.Organisation
    , notes : String
    , version : Int
    , slaPlans : List String
    , months : List ( String, Int )
    , openTickets : List OpenTicket
    , canEdit : Bool
    , moved : Int
    }


{-| What the form for a new organisation starts from.
-}
blank : Detail
blank =
    { organisation =
        { id = 0, name = "", plan = "standard", domain = "", customers = 0, tickets = 0, open = 0, mrr = Money.zero Money.nok, breached = 0, csat = Nothing, accountManagerId = Nothing, accountManager = Nothing }
    , notes = ""
    , version = 0
    , slaPlans = []
    , months = []
    , openTickets = []
    , canEdit = True
    , moved = 0
    }


detail : Decoder Detail
detail =
    D.map8 Detail
        Api.organisation
        (D.field "notes" D.string)
        (D.field "version" D.int)
        (D.field "slaPlans" (D.list D.string))
        (D.field "months" (D.list (D.map2 Tuple.pair (D.field "key" D.string) (D.field "tickets" D.int))))
        (D.field "openTickets" (D.list openTicket))
        (D.at [ "allowed", "edit" ] D.bool)
        (D.field "slaPlanChanges" D.int)


openTicket : Decoder OpenTicket
openTicket =
    D.map7 OpenTicket
        (D.field "id" D.int)
        (D.field "subject" D.string)
        (D.field "status" D.string)
        (D.field "priority" D.string)
        (D.field "queue" D.string)
        (D.field "slaPlan" D.string)
        (D.field "assignee" D.string)


type alias PlanChange =
    { moved : Int, slaPlans : List String }


planChange : Decoder PlanChange
planChange =
    D.map2 PlanChange (D.field "slaPlanChanges" D.int) (D.field "slaPlans" (D.list D.string))
