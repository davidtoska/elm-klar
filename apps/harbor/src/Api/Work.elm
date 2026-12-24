module Api.Work exposing (Answer, BulkLine, Comment, Comments, Item, Outcome, approveAll, approveItem, commentsDecoder, load, outcome, postComment)

{-| My work and the discussions (H26): `P/work`, `P/work-outcome/{id}`, the approval of one item or of
several, and `P/{kind}/{id}/comments`.
-}

import Api exposing (Failure)
import Api.Records exposing (Action)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Page.Approval as Approval exposing (Approval)


type alias Item =
    { id : String
    , kind : String
    , revision : Int
    , number : String
    , title : String
    , status : String
    , why : String
    , party : String
    , amount : Int
    , currency : String
    , due : String
    , age : Int
    , actions : List Action
    , approval : Maybe Approval
    }


type alias Answer =
    { items : List Item, more : Bool }


{-| Who decided an item last, how and when.
-}
type alias Outcome =
    { by : String, action : String, at : String }


type alias BulkLine =
    { id : String, title : String, done : Bool, reason : String }


load : (String -> String) -> (Result Failure Answer -> msg) -> Cmd msg
load scope toMsg =
    Api.get (scope "work") (D.map2 Answer (D.field "items" (D.list itemDecoder)) (D.field "more" D.bool)) toMsg


outcome : (String -> String) -> String -> (Result Failure Outcome -> msg) -> Cmd msg
outcome scope id toMsg =
    Api.get (scope ("work-outcome/" ++ id)) (D.map3 Outcome (D.field "by" D.string) (D.field "action" D.string) (D.field "at" D.string)) toMsg


approveItem : (String -> String) -> String -> String -> Item -> (Result Failure () -> msg) -> Cmd msg
approveItem scope key reason item toMsg =
    Api.command key
        (scope (item.kind ++ "/" ++ item.id ++ "/commands"))
        (E.object [ ( "id", E.string key ), ( "action", E.string "approve" ), ( "revision", E.int item.revision ), ( "fields", E.object [ ( "reason", E.string reason ) ] ) ])
        (D.succeed ())
        toMsg


approveAll : (String -> String) -> String -> String -> String -> List Item -> (Result Failure (List BulkLine) -> msg) -> Cmd msg
approveAll scope key reason kind items toMsg =
    Api.command key
        (scope (kind ++ "/bulk/approve"))
        (E.object
            [ ( "id", E.string key )
            , ( "ids", E.list (.id >> E.string) items )
            , ( "revisions", E.object (List.map (\item -> ( item.id, E.int item.revision )) items) )
            , ( "fields", E.object [ ( "reason", E.string reason ) ] )
            ]
        )
        (D.field "results" (D.list (D.map4 BulkLine (D.field "id" D.string) (D.field "title" D.string) (D.field "done" D.bool) (D.field "reason" D.string))))
        toMsg


itemDecoder : Decoder Item
itemDecoder =
    let
        and =
            D.map2 (|>)

        text name =
            and (D.field name D.string)
    in
    D.succeed Item
        |> text "id"
        |> text "kind"
        |> and (D.field "revision" D.int)
        |> text "number"
        |> text "title"
        |> text "status"
        |> text "why"
        |> text "party"
        |> and (D.field "amount" D.int)
        |> text "currency"
        |> text "due"
        |> and (D.field "age" D.int)
        |> and (D.field "actions" (D.list Api.Records.actionDecoder))
        |> and (D.maybe (D.field "approval" Approval.decoder))


type alias Comment =
    { id : Int, shared : Bool, parent : Int, authorName : String, body : String, at : String }


type alias Comments =
    { items : List Comment, customer : String }


commentsDecoder : Decoder Comments
commentsDecoder =
    D.map2 Comments (D.field "items" (D.list commentDecoder)) (D.field "customer" D.string)


commentDecoder : Decoder Comment
commentDecoder =
    D.map6 Comment
        (D.field "id" D.int)
        (D.field "visibility" D.string |> D.map ((==) "shared"))
        (D.field "parent" D.int)
        (D.field "authorName" D.string)
        (D.field "body" D.string)
        (D.field "at" D.string)


postComment : String -> String -> { shared : Bool, parent : Maybe Int, body : String } -> (Result Failure Comment -> msg) -> Cmd msg
postComment key path comment toMsg =
    Api.command key
        path
        (E.object
            [ ( "id", E.string key )
            , ( "visibility"
              , E.string
                    (if comment.shared then
                        "shared"

                     else
                        "internal"
                    )
              )
            , ( "parent", E.int (Maybe.withDefault 0 comment.parent) )
            , ( "body", E.string comment.body )
            ]
        )
        commentDecoder
        toMsg
