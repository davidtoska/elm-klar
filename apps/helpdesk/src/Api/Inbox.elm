module Api.Inbox exposing (Item, Took, counts, item, took)

{-| The inbox of the API: a row of `GET /api/inbox`, the answer of `POST /api/inbox/next`
and the tab counts of `GET /api/counts`.
-}

import Api exposing (maybeMoment)
import Api.Tickets as Api
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Time


{-| A ticket as an inbox row: the ticket, whose turn it is, the last customer message,
whether I have a draft on it, and its snooze.
-}
type alias Item =
    { ticket : Api.Ticket
    , awaiting : String
    , preview : String
    , hasDraft : Bool
    , snoozedUntil : Maybe Time.Posix
    }


item : Decoder Item
item =
    D.map5 Item
        Api.ticket
        (D.field "awaiting" D.string)
        (D.field "preview" D.string)
        (D.field "hasDraft" D.bool)
        (D.field "snoozedUntilAt" maybeMoment)


{-| The ticket "Take next" assigned, or Nothing when none was left.
-}
type alias Took =
    Maybe Api.Ticket


took : Decoder Took
took =
    D.field "ticket" (D.nullable Api.ticket)


counts : Decoder (Dict String Int)
counts =
    D.dict D.int
