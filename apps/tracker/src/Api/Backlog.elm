module Api.Backlog exposing
    ( Answer
    , Row
    , answerDecoder
    , capacityBody
    )

{-| The backlog of a project (`GET /api/projects/<id>/backlog`: triaged open issues in rank order)
and the body of the capacity write (`PUT /api/sprints/<id>/capacity`).
-}

import Api
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Row =
    { issue : Api.Issue
    , rank : Int
    }


type alias Answer =
    { items : List Row
    , total : Int
    , points : Int
    , truncated : Bool
    , velocity : Int
    }


answerDecoder : Decoder Answer
answerDecoder =
    D.map5 Answer
        (D.field "items" (D.list rowDecoder))
        (D.field "total" D.int)
        (D.field "points" D.int)
        (D.field "truncated" D.bool)
        (D.field "velocity" D.int)


rowDecoder : Decoder Row
rowDecoder =
    D.map2 Row Api.issueDecoder (D.field "rank" D.int)


{-| `{members: [{user, points}]}`.
-}
capacityBody : List ( Int, Int ) -> E.Value
capacityBody members =
    E.object
        [ ( "members"
          , E.list (\( user, points ) -> E.object [ ( "user", E.int user ), ( "points", E.int points ) ]) members
          )
        ]
