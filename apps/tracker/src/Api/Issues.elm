module Api.Issues exposing
    ( activityPath
    , commentsPath
    , detailByKey
    , listPath
    , postComment
    , putStatus
    , scopeParams
    )

{-| The requests of the issue list and the issue page. The types and decoders are in `Api`
until the list moves to `ServerList` (S11).
-}

import Api exposing (Comment, Failure, IssueDetail)
import Json.Encode as E
import Url.Builder


listPath :
    { sort : Maybe ( String, Bool ), page : Int, pageSize : Int, search : String }
    -> List Url.Builder.QueryParameter
    -> String
listPath request filters =
    Api.listUrl "issues" request filters


{-| The filters of the backlog's scope control: open issues, or open issues assigned to me.
-}
scopeParams : { open : Bool, mine : Bool } -> List Url.Builder.QueryParameter
scopeParams scope =
    List.filterMap identity
        [ if scope.open then
            Just (Url.Builder.string "category" "open")

          else
            Nothing
        , if scope.mine then
            Just (Url.Builder.string "assignee" "me")

          else
            Nothing
        ]


detailByKey : String -> (Result Failure IssueDetail -> msg) -> Cmd msg
detailByKey issueKey toMsg =
    Api.get ("issue-keys/" ++ issueKey) Api.issueDetailDecoder toMsg


commentsPath : Int -> String
commentsPath issueId =
    "issues/" ++ String.fromInt issueId ++ "/comments?pageSize=100"


activityPath : Int -> String
activityPath issueId =
    "issues/" ++ String.fromInt issueId ++ "/activity?pageSize=100"


postComment : Int -> String -> String -> (Result Failure Comment -> msg) -> Cmd msg
postComment issueId key body toMsg =
    Api.send
        { method = "POST"
        , path = "issues/" ++ String.fromInt issueId ++ "/comments"
        , body = Just (E.object [ ( "body", E.string body ) ])
        , key = Just key
        }
        Api.commentDecoder
        toMsg


putStatus : IssueDetail -> String -> String -> (Result Failure IssueDetail -> msg) -> Cmd msg
putStatus detail status key toMsg =
    Api.send
        { method = "PUT"
        , path = "issues/" ++ String.fromInt detail.issue.id
        , body = Just (E.object [ ( "version", E.int detail.issue.version ), ( "status", E.string status ) ])
        , key = Just key
        }
        Api.issueDetailDecoder
        toMsg
