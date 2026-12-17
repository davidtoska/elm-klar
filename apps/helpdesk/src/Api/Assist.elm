module Api.Assist exposing (Answer, Source, Suggestion, answer, decisionsBody, pending)

{-| The simulated assistant's proposals (S35): the answer of `GET` and `POST
/api/tickets/{id}/suggestions` and the body of the decisions.
-}

import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Source =
    { kind : String, id : Int, title : String, excerpt : String }


type alias Suggestion =
    { id : Int
    , revision : Int
    , kind : String
    , before : String
    , after : String
    , rationale : String
    , sources : List Source
    , decidedBy : Maybe String
    , approved : Maybe Bool
    , reason : String
    }


{-| `revision` is the ticket's version now: a proposal made at another one is stale.
`hint` is the one line the inbox shows ("" when the assistant has nothing to say).
-}
type alias Answer =
    { revision : Int, items : List Suggestion, hint : String }


{-| The proposals nobody has decided yet.
-}
pending : Answer -> List Suggestion
pending a =
    List.filter (\s -> s.decidedBy == Nothing) a.items


answer : Decoder Answer
answer =
    D.map3 Answer
        (D.field "revision" D.int)
        (D.field "items" (D.list suggestion))
        (D.field "hint" D.string)


suggestion : Decoder Suggestion
suggestion =
    D.map8 (\id revision kind before after rationale sources decidedBy -> Suggestion id revision kind before after rationale sources decidedBy)
        (D.field "id" D.int)
        (D.field "revision" D.int)
        (D.field "kind" D.string)
        (D.field "before" D.string)
        (D.field "after" D.string)
        (D.field "rationale" D.string)
        (D.field "sources" (D.list source))
        (D.field "decidedBy" (D.nullable D.string))
        |> D.andThen
            (\partial ->
                D.map2 (\approved reason -> partial approved reason)
                    (D.field "approved" (D.nullable D.bool))
                    (D.field "reason" D.string)
            )


source : Decoder Source
source =
    D.map4 Source
        (D.field "kind" D.string)
        (D.field "id" D.int)
        (D.field "title" D.string)
        (D.field "excerpt" D.string)


{-| The request body: `{ id, revision, approved, reason }` for each decision.
-}
decisionsBody : List { id : Int, revision : Int, approved : Bool, reason : String } -> E.Value
decisionsBody decisions =
    E.object
        [ ( "decisions"
          , E.list
                (\d ->
                    E.object [ ( "id", E.int d.id ), ( "revision", E.int d.revision ), ( "approved", E.bool d.approved ), ( "reason", E.string d.reason ) ]
                )
                decisions
          )
        ]
