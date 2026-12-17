module Api.Kb exposing (Article, Category, article, articleUrl, articles, categories, statusTone)

{-| The knowledge base: `GET /api/kb/categories`, `GET /api/kb/articles` and
`GET /api/kb/articles/{id}`.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Klar.Theme as Theme exposing (Tone)
import Time
import Url


type alias Category =
    { id : Int
    , parentId : Maybe Int
    , name : String
    , nameNb : String
    , articles : Int
    }


{-| One article. `summary` is the start of the text in a list, `body` the whole text on
the article page.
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
    , reviewerName : Maybe String
    , reviewComment : String
    , publishedAt : Time.Posix
    , updatedAt : Time.Posix
    , version : Int
    , linkedTickets : Int
    }


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


categories : Decoder (List Category)
categories =
    D.field "items"
        (D.list
            (D.succeed Category
                |> field "id" D.int
                |> field "parentId" (D.nullable D.int)
                |> field "name" D.string
                |> field "nameNb" D.string
                |> field "articles" D.int
            )
        )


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
        |> field "reviewerName" (D.nullable D.string)
        |> field "reviewComment" D.string
        |> field "publishedAt" Api.moment
        |> field "updatedAt" Api.moment
        |> field "version" D.int
        |> field "linkedTickets" D.int


optional : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
optional name decoder fallback =
    D.map2 (|>) (D.oneOf [ D.field name decoder, D.succeed fallback ])


articles : Decoder (Api.Page Article)
articles =
    Api.page article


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
