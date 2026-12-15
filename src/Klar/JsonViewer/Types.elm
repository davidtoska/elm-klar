module Klar.JsonViewer.Types exposing (..)

{-| The internal types of `Klar.JsonViewer` that do not mention `State` or `Msg`. Not exposed.
-}

import Json.Decode as Decode exposing (Decoder)
import Klar.Locale exposing (Locale)


type Node
    = JObject (List ( String, Node ))
    | JArray (List Node)
    | JString String
    | JNumber Float
    | JBool Bool
    | JNull


nodeDecoder : Decoder Node
nodeDecoder =
    Decode.oneOf
        [ Decode.map JString Decode.string
        , Decode.map JNumber Decode.float
        , Decode.map JBool Decode.bool
        , Decode.null JNull
        , Decode.map JArray (Decode.list (Decode.lazy (\_ -> nodeDecoder)))
        , Decode.map JObject (Decode.keyValuePairs (Decode.lazy (\_ -> nodeDecoder)))
        ]


type alias Config =
    { toolbar : Bool
    , findBox : Bool
    , rootLabel : Maybe String
    , maxDepth : Int
    , maxItems : Int
    , maxStringLength : Int
    , maxHeight : Maybe Int
    , ariaLabel : Maybe String
    , locale : Locale
    }


type alias Texts =
    { expandAll : String
    , collapseAll : String
    , key : Int -> String
    , item : Int -> String
    , showMore : Int -> String
    , cannotShow : String
    , tooDeep : String
    , json : String
    , showAll : String
    , showLess : String
    , findLabel : String
    , previousMatch : String
    , nextMatch : String
    , matchCount : Int -> Int -> String
    , matchSpoken : Int -> Int -> String -> String
    , noMatches : String
    }


{-| The find box at this render: the lower-cased query (empty when there is none),
the paths of the matching rows in document order, and the current one.
-}
type alias Find =
    { query : String
    , total : Int
    , index : Int
    , current : Maybe String

    -- the current match while its path is drawn open, else nothing
    , opening : Maybe String
    }


noFind : Find
noFind =
    { query = "", total = 0, index = 0, current = Nothing, opening = Nothing }


type alias Brackets =
    { open : String
    , close : String
    , count : Int
    , summary : String
    , preview : String
    }
