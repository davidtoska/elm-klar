module Api.FlagExtras exposing
    ( Feature
    , Override
    , StaffRow
    , Version
    , featuresDecoder
    , overridesDecoder
    , staffRowsDecoder
    , versionsDecoder
    )

{-| What S15 adds to a flag: the overrides of an environment, its saved versions, and the Features
views (the member's list of customer flags, the staff's list of every flag evaluated for one tenant).
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Time


type alias Override =
    { tenantId : Int
    , tenant : String
    , slug : String
    , plan : String
    , variation : String
    , variationName : String
    , note : String
    , by : String
    , at : Time.Posix
    }


{-| One saved version: its number (equal to the environment's version then), who, when, why and the
environment as it was (kept as JSON, for `Diff.json`).
-}
type alias Version =
    { n : Int
    , at : Time.Posix
    , by : String
    , comment : String
    , snapshot : Decode.Value
    , current : Bool
    }


{-| A row of the member's Features page: no reason and no bucket, ever.
-}
type alias Feature =
    { key : String
    , name : String
    , included : Bool
    , availableOn : String
    }


{-| A row of the staff view: the flag evaluated for the tenant, with the reason.
-}
type alias StaffRow =
    { key : String
    , name : String
    , audience : String
    , variation : String
    , variationName : String
    , reason : String
    , ruleIndex : Maybe Int
    , ruleName : String
    , bucket : Maybe Float
    , hasOverride : Bool
    , variations : List ( String, String )
    }


overrideDecoder : Decoder Override
overrideDecoder =
    Decode.map8 Override
        (Decode.field "tenantId" Decode.int)
        (Decode.field "tenant" Decode.string)
        (Decode.field "slug" Decode.string)
        (Decode.field "plan" Decode.string)
        (Decode.field "variation" Decode.string)
        (Decode.field "variationName" Decode.string)
        (Decode.field "note" Decode.string)
        (Decode.field "by" Decode.string)
        |> Decode.andThen (\partial -> Decode.map partial (Decode.field "at" Json.moment))


overridesDecoder : Decoder (List Override)
overridesDecoder =
    Decode.field "items" (Decode.list overrideDecoder)


versionsDecoder : Decoder (List Version)
versionsDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map6 Version
                (Decode.field "n" Decode.int)
                (Decode.field "at" Json.moment)
                (Decode.field "by" Decode.string)
                (Decode.field "comment" Decode.string)
                (Decode.field "snapshot" Decode.value)
                (Decode.field "current" Decode.bool)
            )
        )


featuresDecoder : Decoder (List Feature)
featuresDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map4 Feature
                (Decode.field "key" Decode.string)
                (Decode.field "name" Decode.string)
                (Decode.field "included" Decode.bool)
                (Decode.oneOf [ Decode.field "availableOn" Decode.string, Decode.succeed "" ])
            )
        )


staffRowsDecoder : Decoder (List StaffRow)
staffRowsDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.succeed StaffRow
                |> andMap (Decode.field "key" Decode.string)
                |> andMap (Decode.field "name" Decode.string)
                |> andMap (Decode.field "audience" Decode.string)
                |> andMap (Decode.at [ "evaluation", "variation" ] Decode.string)
                |> andMap (Decode.at [ "evaluation", "name" ] Decode.string)
                |> andMap (Decode.at [ "evaluation", "reason" ] Decode.string)
                |> andMap (Decode.at [ "evaluation", "ruleIndex" ] (Decode.nullable Decode.int))
                |> andMap (Decode.at [ "evaluation", "ruleName" ] Decode.string)
                |> andMap (Decode.at [ "evaluation", "bucket" ] (Decode.nullable Decode.float))
                |> andMap (Decode.field "hasOverride" Decode.bool)
                |> andMap (Decode.field "variations" (Decode.list (Decode.map2 Tuple.pair (Decode.field "key" Decode.string) (Decode.field "name" Decode.string))))
            )
        )


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)
