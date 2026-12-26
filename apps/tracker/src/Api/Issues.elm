module Api.Issues exposing
    ( Summary
    , activityPath
    , addLink
    , assignTo
    , commentsPath
    , conditions
    , deleteComment
    , deleteLink
    , detailByKey
    , editComment
    , exportPath
    , patch
    , patchOverride
    , postComment
    , requestPath
    , ruleParams
    , searchIssues
    , summaryDecoder
    , summaryPath
    , triage
    , undo
    , unsupported
    , watch
    )

{-| The requests of the issue list and the issue page. The list is a `ServerList`: its request
becomes the address of `GET /api/issues` here and nowhere else (`limit` is the server's
`pageSize`), and the filter bar's rule becomes the server's one-parameter-per-field filters.
-}

import Api exposing (Comment, Failure, IssueDetail)
import Api.Paging
import Json.Decode as D
import Json.Encode as E
import Klar.Date as Date exposing (Date)
import Klar.Rule as Rule exposing (Combinator(..), Operator(..), Rule(..))
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder


{-| The address of one page of the list for a `ServerList` request. The list asks for `limit`
rows from `offset`; the server pages by `pageSize` and `page`.
-}
requestPath : List ( String, String ) -> ServerList.Request -> String
requestPath ruleParts request =
    Api.Paging.listUrl "issues"
        { sort =
            List.head request.query.sort
                |> Maybe.map (\( column, direction ) -> ( Table.columnName column, direction == Table.Ascending ))
        , page = request.offset // max 1 request.limit + 1
        , pageSize = request.limit
        , search = request.query.search
        }
        (List.map (\( name, value ) -> Url.Builder.string name value) (ruleParts ++ request.params))


{-| The address of the CSV of everything the list matches: the same parameters, no paging (the cookie
authenticates a plain link).
-}
exportPath : List ( String, String ) -> String
exportPath params =
    Api.basePath ++ "issues/export.csv" ++ Url.Builder.toQuery (List.map (\( name, value ) -> Url.Builder.string name value) params)


{-| The filters of a request without paging or sorting: what `/api/issues/summary` takes.
-}
summaryPath : List ( String, String ) -> ServerList.Request -> String
summaryPath ruleParts request =
    Url.Builder.relative [ "issues", "summary" ]
        (List.map (\( name, value ) -> Url.Builder.string name value) (ruleParts ++ request.params)
            ++ (if request.query.search == "" then
                    []

                else
                    [ Url.Builder.string "q" request.query.search ]
               )
        )


type alias Summary =
    { total : Int, points : Int, unestimated : Int, open : Int, overdue : Int }


summaryDecoder : D.Decoder Summary
summaryDecoder =
    D.map5 Summary
        (D.field "total" D.int)
        (D.field "points" D.int)
        (D.field "unestimated" D.int)
        (D.field "open" D.int)
        (D.field "overdue" D.int)


{-| The conditions of a rule that the list can send: the top group's conditions, and a group of
conditions on one field (read by `Rule.valuesOf`).
-}
conditions : Rule -> List Rule.Condition
conditions rule =
    case rule of
        ConditionRule condition ->
            [ condition ]

        GroupRule group ->
            List.concatMap
                (\child ->
                    case child of
                        ConditionRule condition ->
                            [ condition ]

                        GroupRule inner ->
                            List.concatMap conditions inner.children
                )
                group.children


{-| A rule the filter bar cannot make but a stored view may hold: a negated group, an "any of"
across fields, or groups inside groups. The list ignores that part and says so.
-}
unsupported : Rule -> Bool
unsupported rule =
    case rule of
        ConditionRule _ ->
            False

        GroupRule group ->
            group.negated
                || (group.combinator == Any && List.length group.children > 1)
                || List.any
                    (\child ->
                        case child of
                            ConditionRule _ ->
                                False

                            GroupRule inner ->
                                inner.negated
                                    || inner.combinator
                                    /= Any
                                    || List.any
                                        (\grandchild ->
                                            case grandchild of
                                                GroupRule _ ->
                                                    True

                                                ConditionRule _ ->
                                                    False
                                        )
                                        inner.children
                                    || (List.map (\c -> c.field) (conditions child) |> uniqueCount)
                                    > 1
                    )
                    group.children


uniqueCount : List String -> Int
uniqueCount names =
    List.foldl
        (\name seen ->
            if List.member name seen then
                seen

            else
                name :: seen
        )
        []
        names
        |> List.length


choiceFields : List String
choiceFields =
    [ "project", "type", "priority", "assignee", "status", "sprint", "release", "label" ]


{-| The server's parameters for a rule. Choice fields read with `Rule.valuesOf` ("is" and "is any
of" give `status=a,b`); "is not" and "is none of" give `statusNot=a,b`; the conditions of dates and
empty values are walked here. Dates are resolved against `today`.
-}
ruleParams : Date -> List (Rule.Field row) -> Rule -> List ( String, String )
ruleParams today fields rule =
    let
        all =
            conditions rule

        positive id =
            case Rule.valuesOf fields id rule of
                Just (first :: rest) ->
                    [ ( id, String.join "," (first :: rest) ) ]

                _ ->
                    []

        negative id =
            case
                List.concatMap
                    (\c ->
                        if c.field == id && (c.operator == IsNot || c.operator == IsNoneOf) then
                            c.values

                        else
                            []
                    )
                    all
            of
                [] ->
                    []

                values ->
                    [ ( id ++ "Not", String.join "," values ) ]

        emptyOn id =
            if List.any (\c -> c.field == id && c.operator == IsEmpty) all then
                [ ( id, "none" ) ]

            else
                []

        flag id =
            List.concatMap
                (\c ->
                    if c.field == id then
                        case c.operator of
                            IsTrue ->
                                [ ( id, "1" ) ]

                            IsFalse ->
                                [ ( id, "0" ) ]

                            _ ->
                                []

                    else
                        []
                )
                all
    in
    List.concatMap (\id -> positive id ++ negative id) choiceFields
        ++ emptyOn "assignee"
        ++ emptyOn "sprint"
        ++ emptyOn "release"
        ++ flag "blocked"
        ++ flag "overdue"
        ++ flag "triaged"
        ++ categoryParam all
        ++ List.concatMap (dueParams today) (List.filter (\c -> c.field == "due") all)


categoryParam : List Rule.Condition -> List ( String, String )
categoryParam all =
    case List.filter (\c -> c.field == "category" && c.operator == Is) all of
        c :: _ ->
            List.map (\v -> ( "category", v )) (List.take 1 c.values)

        [] ->
            []


dueParams : Date -> Rule.Condition -> List ( String, String )
dueParams today c =
    let
        date value =
            Date.fromIso value

        from =
            Maybe.map (\d -> ( "dueFrom", Date.toIso d ))

        to =
            Maybe.map (\d -> ( "dueTo", Date.toIso d ))

        number =
            List.head c.values |> Maybe.andThen String.toInt
    in
    List.filterMap identity
        (case ( c.operator, c.values ) of
            ( OnOrAfter, v :: _ ) ->
                [ date v |> from ]

            ( After, v :: _ ) ->
                [ date v |> Maybe.map (Date.addDays 1) |> from ]

            ( OnOrBefore, v :: _ ) ->
                [ date v |> to ]

            ( Before, v :: _ ) ->
                [ date v |> Maybe.map (Date.addDays -1) |> to ]

            ( Between, a :: b :: _ ) ->
                [ date a |> from, date b |> to ]

            ( InLastDays, _ ) ->
                [ number |> Maybe.map (\n -> Date.addDays -n today) |> from, Just ( "dueTo", Date.toIso today ) ]

            ( InNextDays, _ ) ->
                [ Just ( "dueFrom", Date.toIso today ), number |> Maybe.map (\n -> Date.addDays n today) |> to ]

            _ ->
                []
        )


detailByKey : String -> (Result Failure IssueDetail -> msg) -> Cmd msg
detailByKey issueKey toMsg =
    Api.get ("issue-keys/" ++ issueKey) Api.issueDetailDecoder toMsg


commentsPath : Int -> Int -> String
commentsPath issueId page =
    "issues/" ++ String.fromInt issueId ++ "/comments?pageSize=100&page=" ++ String.fromInt page


activityPath : Int -> String
activityPath issueId =
    "issues/" ++ String.fromInt issueId ++ "/activity?pageSize=100"


postComment : Int -> String -> String -> Maybe Int -> (Result Failure Comment -> msg) -> Cmd msg
postComment issueId key body parent toMsg =
    Api.send
        { method = "POST"
        , path = "issues/" ++ String.fromInt issueId ++ "/comments"
        , body =
            Just
                (E.object
                    (( "body", E.string body )
                        :: (case parent of
                                Just id ->
                                    [ ( "parent", E.int id ) ]

                                Nothing ->
                                    []
                           )
                    )
                )
        , key = Just key
        }
        Api.commentDecoder
        toMsg


{-| Change the text of one own comment, from the version the page last read.
-}
editComment : Int -> Int -> String -> String -> (Result Failure Comment -> msg) -> Cmd msg
editComment commentId version body key toMsg =
    Api.send
        { method = "PUT"
        , path = "comments/" ++ String.fromInt commentId
        , body = Just (E.object [ ( "body", E.string body ), ( "version", E.int version ) ])
        , key = Just key
        }
        Api.commentDecoder
        toMsg


{-| Remove a comment; its place and replies stay and the body goes.
-}
deleteComment : Int -> Int -> String -> (Result Failure Comment -> msg) -> Cmd msg
deleteComment commentId version key toMsg =
    Api.send
        { method = "DELETE"
        , path = "comments/" ++ String.fromInt commentId ++ "?version=" ++ String.fromInt version
        , body = Nothing
        , key = Just key
        }
        Api.commentDecoder
        toMsg


{-| Link this issue to another: `kind` is blocks, blockedBy, duplicates or relates and `target` the
other issue's key. The answer is the issue with its links.
-}
addLink : Int -> String -> String -> String -> (Result Failure IssueDetail -> msg) -> Cmd msg
addLink issueId kind target key toMsg =
    Api.send
        { method = "POST"
        , path = "issues/" ++ String.fromInt issueId ++ "/links"
        , body = Just (E.object [ ( "kind", E.string kind ), ( "target", E.string target ) ])
        , key = Just key
        }
        Api.issueDetailDecoder
        toMsg


{-| Remove a relation of this issue, whichever end it is. The answer is this issue without it.
-}
deleteLink : Int -> Int -> String -> (Result Failure IssueDetail -> msg) -> Cmd msg
deleteLink issueId linkId key toMsg =
    Api.send
        { method = "DELETE"
        , path = "issues/" ++ String.fromInt issueId ++ "/links/" ++ String.fromInt linkId
        , body = Nothing
        , key = Just key
        }
        Api.issueDetailDecoder
        toMsg


{-| Triage an untriaged issue: action is accept, duplicate (`extra` is the key it duplicates) or
decline (`extra` is the reason).
-}
triage : Int -> String -> String -> String -> (Result Failure IssueDetail -> msg) -> Cmd msg
triage issueId action extra key toMsg =
    Api.send
        { method = "POST"
        , path = "issues/" ++ String.fromInt issueId ++ "/triage"
        , body =
            Just
                (E.object
                    (( "action", E.string action )
                        :: (case action of
                                "duplicate" ->
                                    [ ( "of", E.string extra ) ]

                                "decline" ->
                                    [ ( "comment", E.string extra ) ]

                                _ ->
                                    []
                           )
                    )
                )
        , key = Just key
        }
        Api.issueDetailDecoder
        toMsg


{-| Issues matching a text, for the picker of a relation: at most eight, by the list's search.
-}
searchIssues : String -> (Result Failure (Api.Page Api.Issue) -> msg) -> Cmd msg
searchIssues text toMsg =
    Api.get (Api.Paging.listUrl "issues" { sort = Nothing, page = 1, pageSize = 8, search = text } []) Api.issuePageDecoder toMsg


{-| What a PATCH answers: the whole current issue and the fields that were merged around.
-}
patchDecoder : D.Decoder ( IssueDetail, List String )
patchDecoder =
    D.map2 Tuple.pair Api.issueDetailDecoder (D.oneOf [ D.field "merged" (D.list D.string), D.succeed [] ])


{-| Change one field of an issue (`set` takes the server's JSON names). The server merges the
change with what others changed since `version` when the fields differ, and answers 409
`conflict` when they do not.
-}
patch : Int -> Int -> ( String, E.Value ) -> String -> (Result Failure ( IssueDetail, List String ) -> msg) -> Cmd msg
patch issueId version ( field, value ) key toMsg =
    Api.send
        { method = "PATCH"
        , path = "issues/" ++ String.fromInt issueId
        , body = Just (E.object [ ( "version", E.int version ), ( "set", E.object [ ( field, value ) ] ) ])
        , key = Just key
        }
        patchDecoder
        toMsg


{-| The same change over a full WIP limit: needs board.override and a reason, which the server writes to the audit log.
-}
patchOverride : Int -> Int -> ( String, E.Value ) -> String -> String -> (Result Failure ( IssueDetail, List String ) -> msg) -> Cmd msg
patchOverride issueId version ( field, value ) reason key toMsg =
    Api.send
        { method = "PATCH"
        , path = "issues/" ++ String.fromInt issueId
        , body = Just (E.object [ ( "version", E.int version ), ( "set", E.object [ ( field, value ) ] ), ( "override", E.bool True ), ( "reason", E.string reason ) ])
        , key = Just key
        }
        patchDecoder
        toMsg


{-| Undo the change an activity row recorded (the server allows it for 60 seconds, for the newest change).
-}
undo : Int -> Int -> String -> (Result Failure ( IssueDetail, List String ) -> msg) -> Cmd msg
undo issueId activityId key toMsg =
    Api.send
        { method = "PATCH"
        , path = "issues/" ++ String.fromInt issueId
        , body = Just (E.object [ ( "undo", E.int activityId ) ])
        , key = Just key
        }
        patchDecoder
        toMsg


{-| Start or stop watching, for oneself.
-}
watch : Int -> Bool -> String -> (Result Failure ( IssueDetail, List String ) -> msg) -> Cmd msg
watch issueId on key toMsg =
    Api.send
        { method =
            if on then
                "PUT"

            else
                "DELETE"
        , path = "issues/" ++ String.fromInt issueId ++ "/watch"
        , body = Nothing
        , key = Just key
        }
        patchDecoder
        toMsg


{-| Give an issue to a person (the row action "Assign to me").
-}
assignTo : Int -> Int -> Int -> String -> (Result Failure IssueDetail -> msg) -> Cmd msg
assignTo issueId version person key toMsg =
    Api.send
        { method = "PUT"
        , path = "issues/" ++ String.fromInt issueId
        , body = Just (E.object [ ( "version", E.int version ), ( "assigneeId", E.int person ) ])
        , key = Just key
        }
        Api.issueDetailDecoder
        toMsg
