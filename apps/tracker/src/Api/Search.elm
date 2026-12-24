module Api.Search exposing (CommentHit, Hits, hitsDecoder)

{-| The search over everything the person may see: the palette and the search page read the same answer.
-}

import Api exposing (Issue, Project, User, issueDecoder, momentDecoder, projectDecoder, userDecoder)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Time


{-| What `GET /api/search` answers: a few rows of each kind and how many of each match.
-}
type alias Hits =
    { issues : List Issue, projects : List Project, people : List User, comments : List CommentHit, snippets : Dict String String, counts : { issues : Int, projects : Int, people : Int, comments : Int } }


{-| A comment that has the words of a search, with the place they stand in.
-}
type alias CommentHit =
    { id : Int, issueKey : String, issueTitle : String, author : String, at : Time.Posix, snippet : String }


hitsDecoder : Decoder Hits
hitsDecoder =
    D.map6 Hits
        (D.field "issues" (D.list issueDecoder))
        (D.field "projects" (D.list projectDecoder))
        (D.field "people" (D.list userDecoder))
        (D.field "comments"
            (D.list
                (D.map6 CommentHit
                    (D.field "id" D.int)
                    (D.field "issueKey" D.string)
                    (D.field "issueTitle" D.string)
                    (D.field "authorName" D.string)
                    (D.field "createdAt" momentDecoder)
                    (D.field "snippet" D.string)
                )
            )
        )
        (D.field "snippets" (D.dict D.string))
        (D.field "counts"
            (D.map4 (\i p u c -> { issues = i, projects = p, people = u, comments = c })
                (D.field "issues" D.int)
                (D.field "projects" D.int)
                (D.field "people" D.int)
                (D.field "comments" D.int)
            )
        )
