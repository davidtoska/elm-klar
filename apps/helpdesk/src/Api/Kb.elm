module Api.Kb exposing (Article, Category, Detail, LinkedTicket, Person, Public, Revision, Revisions, article, articleUrl, articles, categories, detail, linkedIn, may, public, publicUrl, reviewUrl, revisions, statusTone)

{-| The knowledge base: `GET /api/kb/categories`, `GET /api/kb/articles`,
`GET /api/kb/articles/{id}` with what the reader may do, and the revisions.
-}

import Api
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Klar.Locale as Locale exposing (Locale)
import Klar.Theme as Theme exposing (Tone)
import Time
import Url


type alias Category =
    { id : Int
    , parentId : Maybe Int
    , name : String
    , nameNb : String
    , version : Int
    , articles : Int
    }


{-| One article. `summary` is the start of the text in a list, `body` the whole text on
the article page. `shareUrl` is the address a customer opens, empty until it is published.
-}
type alias Article =
    { id : Int
    , categoryId : Int
    , topicId : Maybe Int
    , title : String
    , keywords : String
    , status : String
    , locale : String
    , authorName : String
    , summary : String
    , body : String
    , authorId : Int
    , reviewerId : Maybe Int
    , reviewerName : Maybe String
    , reviewComment : String
    , publishedAt : Time.Posix
    , updatedAt : Time.Posix
    , version : Int
    , linkedTickets : Int
    , shareUrl : String
    }


{-| What a customer sees of a published article, by its public address.
-}
type alias Public =
    { title : String, body : String, language : Locale }


public : Decoder Public
public =
    D.map3 Public
        (D.field "title" D.string)
        (D.field "body" D.string)
        (D.field "locale" D.string |> D.map (Locale.fromCode >> Maybe.withDefault Locale.en))


publicUrl : String -> String
publicUrl token =
    "/api/help/" ++ Url.percentEncode token


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


categories : Decoder (List Category)
categories =
    D.field "items" (D.list oneCategory)


oneCategory : Decoder Category
oneCategory =
    D.succeed Category
        |> field "id" D.int
        |> field "parentId" (D.nullable D.int)
        |> field "name" D.string
        |> field "nameNb" D.string
        |> field "version" D.int
        |> field "articles" D.int


article : Decoder Article
article =
    D.succeed Article
        |> field "id" D.int
        |> field "categoryId" D.int
        |> field "topicId" (D.nullable D.int)
        |> field "title" D.string
        |> field "keywords" D.string
        |> field "status" D.string
        |> field "locale" D.string
        |> field "authorName" D.string
        |> optional "summary" D.string ""
        |> optional "body" D.string ""
        |> field "authorId" D.int
        |> field "reviewerId" (D.nullable D.int)
        |> field "reviewerName" (D.nullable D.string)
        |> field "reviewComment" D.string
        |> field "publishedAt" Api.moment
        |> field "updatedAt" Api.moment
        |> field "version" D.int
        |> field "linkedTickets" D.int
        |> field "shareUrl" D.string


{-| The article page's answer: the article, what the reader may do (`edit`, `submit`,
`decide`, `archive`, `reopen`, `restore`), who can review it and where it was linked.
-}
type alias Detail =
    { article : Article
    , allowed : Dict String Bool
    , reviewers : List Person
    , tickets : List LinkedTicket
    , solved : Int
    }


type alias Person =
    { id : Int, name : String }


type alias LinkedTicket =
    { id : Int, subject : String, status : String }


may : String -> Detail -> Bool
may action answer =
    Dict.get action answer.allowed |> Maybe.withDefault False


detail : Decoder Detail
detail =
    D.map5 Detail
        article
        (D.field "allowed" (D.dict D.bool))
        (D.field "reviewers" (D.list (D.map2 Person (D.field "id" D.int) (D.field "name" D.string))))
        (D.field "tickets" (D.list (D.map3 LinkedTicket (D.field "id" D.int) (D.field "subject" D.string) (D.field "status" D.string))))
        (D.field "solvedWithoutReopen" D.int)


type alias Revision =
    { id : Int, version : Int, title : String, body : String, authorName : String, at : Time.Posix, note : String }


type alias Revisions =
    { items : List Revision, title : String, version : Int, canRestore : Bool }


revisions : Decoder Revisions
revisions =
    D.map4 Revisions
        (D.field "items"
            (D.list
                (D.map7 Revision
                    (D.field "id" D.int)
                    (D.field "version" D.int)
                    (D.field "title" D.string)
                    (D.field "body" D.string)
                    (D.field "authorName" D.string)
                    (D.field "at" Api.moment)
                    (D.field "note" D.string)
                )
            )
        )
        (D.field "title" D.string)
        (D.field "version" D.int)
        (D.field "canRestore" D.bool)


{-| The articles a reply links to, found by their address `/kb/12` in its text, so a link
that was picked, proposed by the assistant or kept in a draft counts the same.
-}
linkedIn : String -> List Int
linkedIn text =
    String.split "/kb/" text
        |> List.drop 1
        |> List.filterMap (digits >> String.toInt)
        |> List.foldr
            (\id kept ->
                if List.member id kept then
                    kept

                else
                    id :: kept
            )
            []


digits : String -> String
digits text =
    case String.uncons text of
        Just ( c, rest ) ->
            if Char.isDigit c then
                String.cons c (digits rest)

            else
                ""

        Nothing ->
            ""


optional : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
optional name decoder fallback =
    D.map2 (|>) (D.oneOf [ D.field name decoder, D.succeed fallback ])


articles : Decoder (Api.Page Article)
articles =
    Api.page article


{-| The articles that wait for the signed-in person's review.
-}
reviewUrl : String
reviewUrl =
    "/api/kb/articles?status=review&reviewer=me&pageSize=5"


{-| The list address: category (with its children), text and page.
-}
articleUrl : Maybe Int -> String -> Int -> String
articleUrl category text page =
    "/api/kb/articles?page="
        ++ String.fromInt page
        ++ "&pageSize=20"
        ++ (case category of
                Just id ->
                    "&category=" ++ String.fromInt id

                Nothing ->
                    ""
           )
        ++ (if String.isEmpty text then
                ""

            else
                "&q=" ++ Url.percentEncode text
           )


statusTone : String -> Tone
statusTone status =
    case status of
        "published" ->
            Theme.Success

        "review" ->
            Theme.Warning

        "archived" ->
            Theme.Neutral

        _ ->
            Theme.Info
