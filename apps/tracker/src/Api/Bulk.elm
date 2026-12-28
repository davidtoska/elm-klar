module Api.Bulk exposing
    ( Answer
    , Skip
    , Target(..)
    , Undone
    , apply
    , body
    , deleteIssue
    , preview
    , restoreIssue
    , undo
    )

{-| The requests of bulk edit (plan 5.5): a target (ticked ids, or the filters of the list with the
rows taken out), the fields to set, a preview that writes nothing, the apply that does, and the undo of
one operation. The body is `{ target, set, dryRun }`; the old `{ ids, patch }` is refused by the server.
-}

import Api exposing (IssueDetail)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Remote as Remote


{-| What the bulk edit works on. `Matching` carries the server's list parameters (the filter bar's
rule as `Api.Issues.ruleParams` makes them, and the search text) and the ids the person took out.
-}
type Target
    = Ids (List Int)
    | Matching (List ( String, String )) (List Int)


type alias Skip =
    { reason : String, count : Int, sampleKeys : List String }


type alias Answer =
    { willChange : Int
    , unchanged : Int
    , skipped : List Skip
    , singleProject : Bool
    , total : Int
    , operationId : Int
    }


type alias Undone =
    { undone : Int, skipped : List Skip }


targetJson : Target -> E.Value
targetJson target =
    case target of
        Ids ids ->
            E.object [ ( "ids", E.list E.int ids ) ]

        Matching params except ->
            E.object
                [ ( "matching", E.object (List.map (\( k, v ) -> ( k, E.string v )) params) )
                , ( "except", E.list E.int except )
                ]


{-| The request body.
-}
body : Target -> List ( String, E.Value ) -> Bool -> E.Value
body target set dryRun =
    E.object [ ( "target", targetJson target ), ( "set", E.object set ), ( "dryRun", E.bool dryRun ) ]


skipDecoder : D.Decoder Skip
skipDecoder =
    D.map3 Skip (D.field "reason" D.string) (D.field "count" D.int) (D.field "sampleKeys" (D.list D.string))


answerDecoder : D.Decoder Answer
answerDecoder =
    D.map6 Answer
        (D.field "willChange" D.int)
        (D.field "unchanged" D.int)
        (D.field "skipped" (D.list skipDecoder))
        (D.field "singleProject" D.bool)
        (D.field "total" D.int)
        (D.field "operationId" D.int)


{-| What would change, with nothing written: a query, so it takes no key.
-}
preview : Target -> List ( String, E.Value ) -> (Result Remote.Problem Answer -> msg) -> Cmd msg
preview target set =
    Api.query "issues/bulk/preview" (body target set True) answerDecoder


{-| Change the issues. The answer names the operation that can be undone, so the same change sent again
keeps its key and gets that answer.
-}
apply : Target -> List ( String, E.Value ) -> (KlarApi.Reply Answer -> msg) -> Api.Write model msg
apply target set =
    Api.write { method = "POST", path = "issues/bulk", body = Just (body target set False) } answerDecoder


undo : Int -> (KlarApi.Reply Undone -> msg) -> Api.Write model msg
undo operation =
    Api.write
        { method = "POST", path = "bulk/" ++ String.fromInt operation ++ "/undo", body = Nothing }
        (D.map2 Undone (D.field "undone" D.int) (D.field "skipped" (D.list skipDecoder)))


deleteIssue : Int -> (KlarApi.Reply () -> msg) -> Api.Write model msg
deleteIssue id =
    Api.write { method = "DELETE", path = "issues/" ++ String.fromInt id, body = Nothing } (D.succeed ())


restoreIssue : Int -> (KlarApi.Reply IssueDetail -> msg) -> Api.Write model msg
restoreIssue id =
    Api.write { method = "POST", path = "issues/" ++ String.fromInt id ++ "/restore", body = Nothing } Api.issueDetailDecoder
