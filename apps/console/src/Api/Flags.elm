module Api.Flags exposing
    ( Detail
    , Env
    , Evaluation
    , ExposureDiff
    , ExposureRow
    , KeyCheck
    , Last
    , Row
    , RuleRow
    , Serve
    , TenantOption
    , TriedFor
    , Variation
    , Weight
    , detailDecoder
    , envDecoder
    , evaluationDecoder
    , exposureDecoder
    , exposureDiffDecoder
    , keyCheckDecoder
    , listParams
    , newFlagBody
    , optionsDecoder
    , rowDecoder
    , serveDecoder
    )

{-| Flags: the list (`GET /api/flags`), one flag with both environments, an evaluation for one tenant
and the exposure counts. A rule is kept as the `Rule` the library decodes, so `Rule.describe` can
read it back in words.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time


type alias Variation =
    { key : String, name : String }


type alias Weight =
    { variation : String, weight : Int }


{-| What a rule or the fallthrough hands out: one variation, or a split in percent.
-}
type alias Serve =
    { variation : Maybe String, rollout : List Weight }


type alias RuleRow =
    { id : Int
    , name : String
    , rule : Rule.Rule
    , serve : Serve
    , matchCount : Int
    }


type alias Env =
    { enabled : Bool
    , offVariation : String
    , fallthrough : Serve
    , rules : List RuleRow
    , version : Int
    , updatedAt : Time.Posix
    , percent : Int
    , total : Int
    , overrides : Int
    , last : Last
    , rollout : Maybe Int
    }


{-| The newest saved version of an environment: its number, who saved it, when, and why.
-}
type alias Last =
    { n : Int, by : String, at : Time.Posix, comment : String }


{-| What a draft does to exposure: tenants that get a variation other than the off one, before and
after, and how many it adds and removes (F2).
-}
type alias ExposureDiff =
    { total : Int, before : Int, after : Int, added : Int, removed : Int, changed : Int }


type alias Detail =
    { key : String
    , name : String
    , description : String
    , audience : String
    , kind : String
    , variations : List Variation
    , tags : List String
    , owner : String
    , archived : Bool
    , version : Int
    , production : Env
    , staging : Env
    }


type alias Row =
    { key : String
    , name : String
    , description : String
    , audience : String
    , kind : String
    , tags : List String
    , owner : String
    , archived : Bool
    , productionOn : Bool
    , productionPercent : Int
    , stagingOn : Bool
    , stagingPercent : Int
    , updatedAt : Time.Posix
    , stale : Bool
    , differs : Bool
    }


type alias Evaluation =
    { variation : String
    , name : String
    , reason : String
    , ruleIndex : Maybe Int
    , ruleName : String
    , bucket : Maybe Float
    , slotFrom : Maybe Float
    , slotTo : Maybe Float
    , archived : Bool
    }


type alias TriedFor =
    { tenantId : Int
    , tenantName : String
    , plan : String
    , env : String
    , evaluation : Evaluation
    }


type alias ExposureRow =
    { variation : String, name : String, count : Int }


type alias KeyCheck =
    { available : Bool, reason : String }


type alias TenantOption =
    { id : Int, name : String, slug : String, plan : String }


variationDecoder : Decoder Variation
variationDecoder =
    Decode.map2 Variation (Decode.field "key" Decode.string) (Decode.field "name" Decode.string)


weightDecoder : Decoder Weight
weightDecoder =
    Decode.map2 Weight (Decode.field "variation" Decode.string) (Decode.field "weight" Decode.int)


serveDecoder : Decoder Serve
serveDecoder =
    Decode.map2 Serve
        (Decode.maybe (Decode.field "variation" Decode.string))
        (Decode.oneOf [ Decode.field "rollout" (Decode.list weightDecoder), Decode.succeed [] ])


ruleRowDecoder : Decoder RuleRow
ruleRowDecoder =
    Decode.map5 RuleRow
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "rule" Rule.decoder)
        (Decode.field "serve" serveDecoder)
        (Decode.field "matchCount" Decode.int)


envDecoder : Decoder Env
envDecoder =
    Decode.map8 Env
        (Decode.field "enabled" Decode.bool)
        (Decode.field "offVariation" Decode.string)
        (Decode.field "fallthrough" serveDecoder)
        (Decode.field "rules" (Decode.list ruleRowDecoder))
        (Decode.field "version" Decode.int)
        (Decode.field "updatedAt" Json.momentOr)
        (Decode.field "percent" Decode.int)
        (Decode.field "total" Decode.int)
        |> Decode.andThen (\partial -> Decode.map3 partial (Decode.field "overrides" Decode.int) (Decode.field "last" lastDecoder) (Decode.field "rollout" (Decode.nullable (Decode.field "id" Decode.int))))


lastDecoder : Decoder Last
lastDecoder =
    Decode.map4 Last
        (Decode.field "n" Decode.int)
        (Decode.field "by" Decode.string)
        (Decode.field "at" Json.momentOr)
        (Decode.field "comment" Decode.string)


exposureDiffDecoder : Decoder ExposureDiff
exposureDiffDecoder =
    Decode.map6 ExposureDiff
        (Decode.field "total" Decode.int)
        (Decode.field "before" Decode.int)
        (Decode.field "after" Decode.int)
        (Decode.field "added" Decode.int)
        (Decode.field "removed" Decode.int)
        (Decode.field "changed" Decode.int)


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map8
        (\key name description audience kind variations tags owner ->
            \archived version production staging ->
                Detail key name description audience kind variations tags owner archived version production staging
        )
        (Decode.field "key" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "description" Decode.string)
        (Decode.field "audience" Decode.string)
        (Decode.field "kind" Decode.string)
        (Decode.field "variations" (Decode.list variationDecoder))
        (Decode.field "tags" (Decode.list Decode.string))
        (Decode.field "owner" Decode.string)
        |> Decode.andThen
            (\partial ->
                Decode.map4 partial
                    (Decode.field "archived" Decode.bool)
                    (Decode.field "version" Decode.int)
                    (Decode.at [ "environments", "production" ] envDecoder)
                    (Decode.at [ "environments", "staging" ] envDecoder)
            )


envSummary : Decoder ( Bool, Int, Time.Posix )
envSummary =
    Decode.map3 (\enabled percent at -> ( enabled, percent, at ))
        (Decode.field "enabled" Decode.bool)
        (Decode.field "percent" Decode.int)
        (Decode.field "updatedAt" Json.momentOr)


rowDecoder : Decoder Row
rowDecoder =
    Decode.map8
        (\key name description audience kind tags owner archived ->
            \production staging stale differs ->
                let
                    ( pOn, pPercent, pAt ) =
                        production

                    ( sOn, sPercent, sAt ) =
                        staging
                in
                Row key name description audience kind tags owner archived pOn pPercent sOn sPercent (newest pAt sAt) stale differs
        )
        (Decode.field "key" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "description" Decode.string)
        (Decode.field "audience" Decode.string)
        (Decode.field "kind" Decode.string)
        (Decode.field "tags" (Decode.list Decode.string))
        (Decode.field "owner" Decode.string)
        (Decode.field "archived" Decode.bool)
        |> Decode.andThen
            (\partial ->
                Decode.map4 partial
                    (Decode.field "production" envSummary)
                    (Decode.field "staging" envSummary)
                    (Decode.field "stale" Decode.bool)
                    (Decode.field "differs" Decode.bool)
            )


newest : Time.Posix -> Time.Posix -> Time.Posix
newest a b =
    if Time.posixToMillis a >= Time.posixToMillis b then
        a

    else
        b


evaluationDecoder : Decoder TriedFor
evaluationDecoder =
    Decode.map5 TriedFor
        (Decode.at [ "tenant", "id" ] Decode.int)
        (Decode.at [ "tenant", "name" ] Decode.string)
        (Decode.at [ "tenant", "plan" ] Decode.string)
        (Decode.field "env" Decode.string)
        (Decode.field "evaluation" evaluation)


evaluation : Decoder Evaluation
evaluation =
    Decode.map8 Evaluation
        (Decode.field "variation" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "reason" Decode.string)
        (Decode.field "ruleIndex" (Decode.nullable Decode.int))
        (Decode.field "ruleName" Decode.string)
        (Decode.field "bucket" (Decode.nullable Decode.float))
        (Decode.field "slotFrom" (Decode.nullable Decode.float))
        (Decode.field "slotTo" (Decode.nullable Decode.float))
        |> Decode.andThen (\partial -> Decode.map partial (Decode.field "archived" Decode.bool))


exposureDecoder : Decoder ( Int, List ExposureRow )
exposureDecoder =
    Decode.map2 Tuple.pair
        (Decode.field "total" Decode.int)
        (Decode.field "variations"
            (Decode.list
                (Decode.map3 ExposureRow
                    (Decode.field "variation" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "count" Decode.int)
                )
            )
        )


keyCheckDecoder : Decoder KeyCheck
keyCheckDecoder =
    Decode.map2 KeyCheck (Decode.field "available" Decode.bool) (Decode.field "reason" Decode.string)


optionsDecoder : Decoder (List TenantOption)
optionsDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map4 TenantOption
                (Decode.field "id" Decode.int)
                (Decode.field "name" Decode.string)
                (Decode.field "slug" Decode.string)
                (Decode.field "plan" Decode.string)
            )
        )


{-| The filter bar's fields as the server's parameters (`production=on`, `stale=true`).
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    List.filterMap identity
        [ param fields request "production" "production"
        , param fields request "staging" "staging"
        , param fields request "audience" "audience"
        , param fields request "stale" "stale"
        , param fields request "differs" "differs"
        ]


param : List (Rule.Field row) -> ServerList.Request -> String -> String -> Maybe ( String, String )
param fields request id name =
    Rule.valuesOf fields id request.rule |> Maybe.map (\values -> ( name, String.join "," values ))


{-| The body of a new flag; a text flag's variations are keys that serve as their own name and value.
-}
newFlagBody : { key : String, name : String, description : String, audience : String, kind : String, variationKeys : List String } -> Encode.Value
newFlagBody f =
    Encode.object
        ([ ( "key", Encode.string f.key )
         , ( "name", Encode.string f.name )
         , ( "description", Encode.string f.description )
         , ( "audience", Encode.string f.audience )
         , ( "kind", Encode.string f.kind )
         ]
            ++ (if f.kind == "string" then
                    [ ( "variations"
                      , Encode.list
                            (\k -> Encode.object [ ( "key", Encode.string k ), ( "name", Encode.string k ), ( "value", Encode.string k ) ])
                            f.variationKeys
                      )
                    ]

                else
                    []
               )
        )
