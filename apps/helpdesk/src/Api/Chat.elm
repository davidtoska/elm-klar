module Api.Chat exposing (Message, Piece, Started, history, message, piece, started)

{-| The assistant's chat of the API (S39): `GET` and `POST /api/tickets/{id}/assist`, and
the pieces of `GET /api/assist/runs/{id}?after=`.
-}

import Json.Decode as D exposing (Decoder)


type alias Message =
    { id : Int
    , fromMe : Bool
    , body : String
    , intent : String
    , tickets : List { id : Int, title : String }
    , stopped : Bool
    }


{-| The stored question, and the run that answers it.
-}
type alias Started =
    { question : Message, runId : Int }


{-| The next piece of an answer. `after` is how many pieces I have now; the finished
message comes with the last one.
-}
type alias Piece =
    { chunk : String, after : Int, finished : Maybe Message }


message : Decoder Message
message =
    D.map6 Message
        (D.field "id" D.int)
        (D.field "role" (D.map ((==) "user") D.string))
        (D.field "body" D.string)
        (D.field "intent" D.string)
        (D.field "tickets" (D.list (D.map2 (\id title -> { id = id, title = title }) (D.field "id" D.int) (D.field "title" D.string))))
        (D.field "stopped" D.bool)


history : Decoder (List Message)
history =
    D.field "items" (D.list message)


started : Decoder Started
started =
    D.map2 Started (D.field "question" message) (D.field "runId" D.int)


piece : Decoder Piece
piece =
    D.map3 Piece
        (D.field "chunk" D.string)
        (D.field "after" D.int)
        (D.field "message" (D.nullable message))
