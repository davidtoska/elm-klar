module Api.Import exposing
    ( Column
    , Done
    , Preview
    , Row
    , doneDecoder
    , fields
    , mappingBody
    , previewDecoder
    , runBody
    )

{-| Import of issues from a CSV file (screen 33): the preview the server answers after an upload and
after every change of the mapping, and the body of the import itself.
-}

import Api exposing (andMap)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Date as Date exposing (Date)


type alias Column =
    { name : String, sample : String }


{-| A row of the file as an issue. `unread` has the file's own text of the cells the server could not
read, `problems` a sentence for each field that stops the import, and `sameAs` the key of a live issue
with the same title.
-}
type alias Row =
    { line : Int
    , title : String
    , kind : Maybe String
    , priority : Maybe String
    , status : Maybe String
    , estimate : Maybe Int
    , assignee : Maybe Int
    , labels : String
    , startDate : Maybe Date
    , dueDate : Maybe Date
    , unread : Dict String String
    , problems : Dict String String
    , sameAs : String
    }


type alias Preview =
    { id : Int
    , projectKey : String
    , fileName : String
    , columns : List Column
    , mapping : Dict String Int
    , statuses : List { key : String, name : String }
    , people : List { id : Int, name : String }
    , rows : List Row
    , problemRows : Int
    }


type alias Done =
    { created : Int, firstKey : String, lastKey : String, projectKey : String }


{-| The fields of an issue a column can fill, in the order of the screen.
-}
fields : List String
fields =
    [ "title", "description", "type", "priority", "status", "estimate", "assigneeId", "labels", "startDate", "dueDate" ]


previewDecoder : Decoder Preview
previewDecoder =
    D.succeed Preview
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "projectKey" D.string)
        |> andMap (D.field "fileName" D.string)
        |> andMap (D.field "columns" (D.list (D.map2 Column (D.field "name" D.string) (D.field "sample" D.string))))
        |> andMap (D.field "mapping" (D.dict D.int))
        |> andMap (D.field "statuses" (D.list (D.map2 (\key name -> { key = key, name = name }) (D.field "key" D.string) (D.field "name" D.string))))
        |> andMap (D.field "people" (D.list (D.map2 (\id name -> { id = id, name = name }) (D.field "id" D.int) (D.field "name" D.string))))
        |> andMap (D.field "rows" (D.list rowDecoder))
        |> andMap (D.field "problemRows" D.int)


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> andMap (D.field "line" D.int)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "type" word)
        |> andMap (D.field "priority" word)
        |> andMap (D.field "status" word)
        |> andMap (D.field "estimate" (D.nullable D.int))
        |> andMap (D.field "assigneeId" (D.nullable D.int))
        |> andMap (D.field "labels" D.string)
        |> andMap (D.field "startDate" (D.map Date.fromIso D.string))
        |> andMap (D.field "dueDate" (D.map Date.fromIso D.string))
        |> andMap (D.field "unread" (D.dict D.string))
        |> andMap (D.field "problems" (D.dict D.string))
        |> andMap (D.field "sameAs" D.string)


{-| An empty word is no choice.
-}
word : Decoder (Maybe String)
word =
    D.map
        (\text ->
            if text == "" then
                Nothing

            else
                Just text
        )
        D.string


doneDecoder : Decoder Done
doneDecoder =
    D.map4 Done
        (D.field "created" D.int)
        (D.field "firstKey" D.string)
        (D.field "lastKey" D.string)
        (D.field "projectKey" D.string)


mappingBody : Dict String Int -> E.Value
mappingBody mapping =
    E.object [ ( "mapping", E.dict identity E.int mapping ) ]


{-| The import: the rows changed in the review go whole, the others as the server has them.
-}
runBody : { id : Int, triage : Bool, skip : List Int, rows : List Row } -> E.Value
runBody run =
    E.object
        [ ( "id", E.int run.id )
        , ( "triage", E.bool run.triage )
        , ( "skip", E.list E.int run.skip )
        , ( "rows", E.list encodeRow run.rows )
        ]


encodeRow : Row -> E.Value
encodeRow row =
    let
        text value =
            E.string (Maybe.withDefault "" value)

        number value =
            Maybe.map E.int value |> Maybe.withDefault E.null
    in
    E.object
        [ ( "line", E.int row.line )
        , ( "title", E.string row.title )
        , ( "type", text row.kind )
        , ( "priority", text row.priority )
        , ( "status", text row.status )
        , ( "estimate", number row.estimate )
        , ( "assigneeId", number row.assignee )
        , ( "labels", E.string row.labels )
        , ( "startDate", text (Maybe.map Date.toIso row.startDate) )
        , ( "dueDate", text (Maybe.map Date.toIso row.dueDate) )
        ]
