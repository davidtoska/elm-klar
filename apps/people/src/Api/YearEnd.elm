module Api.YearEnd exposing (Line, Preview, decoder, path)

{-| The year-end preview of one person (`GET /api/leave/year-end-preview?employee=me`):
what carries over and what is lost if no more leave is taken.
-}

import Json.Decode as D exposing (Decoder)
import Url.Builder


type alias Line =
    { code : String
    , balanceC : Int
    , carryC : Int
    , expiredC : Int
    , expiryDay : String
    }


type alias Preview =
    { year : Int
    , window : Bool
    , lines : List Line
    }


path : Maybe Int -> String
path year =
    Url.Builder.absolute [ "api", "leave", "year-end-preview" ]
        (Url.Builder.string "employee" "me"
            :: (year |> Maybe.map (\y -> [ Url.Builder.int "year" y ]) |> Maybe.withDefault [])
        )


decoder : Decoder Preview
decoder =
    D.map3 Preview
        (D.field "year" D.int)
        (D.field "window" D.bool)
        (D.field "items"
            (D.list
                (D.map5 Line
                    (D.field "type" D.string)
                    (D.field "balanceC" D.int)
                    (D.field "carryC" D.int)
                    (D.field "expiredC" D.int)
                    (D.field "expiryDay" D.string)
                )
            )
        )
