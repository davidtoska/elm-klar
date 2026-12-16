module Api.AbsenceLog exposing
    ( Figures
    , LogRow
    , Report
    , countDecoder
    , logRowDecoder
    , reportDecoder
    )

{-| The types and decoders of the absence log and the attendance report (S14). No transport here.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


type alias LogRow =
    { id : Int
    , date : String
    , period : Int
    , studentId : Int
    , student : String
    , group : String
    , section : String
    , status : String
    , minutes : Maybe Int
    , note : String
    , takenBy : String
    }


logRowDecoder : Decoder LogRow
logRowDecoder =
    Decode.succeed LogRow
        |> req "id" Decode.int
        |> req "date" Decode.string
        |> req "period" Decode.int
        |> req "studentId" Decode.int
        |> req "student" Decode.string
        |> req "group" Decode.string
        |> req "section" Decode.string
        |> req "status" Decode.string
        |> req "minutes" (Decode.nullable Decode.int)
        |> req "note" Decode.string
        |> req "takenBy" Decode.string


{-| `{ count, limit }`: the marks a bulk excuse would change and the most it takes at once.
-}
countDecoder : Decoder ( Int, Int )
countDecoder =
    Decode.map2 Tuple.pair (Decode.field "count" Decode.int) (Decode.field "limit" Decode.int)


type alias Figures =
    { marks : Int
    , absent : Int
    , late : Int
    , excused : Int
    , rateBp : Int
    }


type alias Report =
    { from : String
    , to : String
    , total : Figures
    , weeks : List ( String, Figures )
    , years : List ( Int, Figures )
    , heat : List ( Int, Int, Figures )
    , periods : List Int
    }


figuresDecoder : Decoder Figures
figuresDecoder =
    Decode.succeed Figures
        |> req "marks" Decode.int
        |> req "absent" Decode.int
        |> req "late" Decode.int
        |> req "excused" Decode.int
        |> req "rateBp" Decode.int


reportDecoder : Decoder Report
reportDecoder =
    Decode.succeed Report
        |> req "from" Decode.string
        |> req "to" Decode.string
        |> req "total" figuresDecoder
        |> req "weeks" (Decode.list (Decode.map2 Tuple.pair (Decode.field "week" Decode.string) figuresDecoder))
        |> req "years" (Decode.list (Decode.map2 Tuple.pair (Decode.field "yearLevel" Decode.int) figuresDecoder))
        |> req "heat"
            (Decode.list
                (Decode.map3 (\d p f -> ( d, p, f )) (Decode.field "weekday" Decode.int) (Decode.field "period" Decode.int) figuresDecoder)
            )
        |> req "periods" (Decode.list Decode.int)
