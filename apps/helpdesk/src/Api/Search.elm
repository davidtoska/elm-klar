module Api.Search exposing (Answer, Hit, answer, hit, kinds, url)

{-| `GET /api/search`: the hits of one text over the desk. Without a kind the answer holds
up to ten hits of every kind (the palette); with a kind it is one page of that kind with
its total (the results page).
-}

import Json.Decode as D exposing (Decoder)
import Url


type alias Hit =
    { kind : String
    , id : Int
    , ticketId : Int
    , title : String
    , hint : String
    }


type alias Answer =
    { items : List Hit
    , total : Int
    , page : Int
    , pageSize : Int
    }


{-| The kinds in the order the results page shows them.
-}
kinds : List String
kinds =
    [ "ticket", "message", "customer", "organisation", "article" ]


hit : Decoder Hit
hit =
    D.map5 Hit
        (D.field "kind" D.string)
        (D.field "id" D.int)
        (D.oneOf [ D.field "ticketId" D.int, D.succeed 0 ])
        (D.field "title" D.string)
        (D.field "hint" D.string)


answer : Decoder Answer
answer =
    D.map4 Answer
        (D.field "items" (D.list hit))
        (D.field "total" D.int)
        (D.field "page" D.int)
        (D.field "pageSize" D.int)


{-| The address of a search: `kind` empty for the palette's mixed answer.
-}
url : String -> String -> Int -> String
url kind text page =
    "/api/search?q="
        ++ Url.percentEncode text
        ++ (if kind == "" then
                ""

            else
                "&kind=" ++ kind ++ "&page=" ++ String.fromInt page
           )
