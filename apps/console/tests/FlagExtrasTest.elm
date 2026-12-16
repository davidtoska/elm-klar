module FlagExtrasTest exposing (suite)

import Api.FlagExtras as Extras
import Expect
import Json.Decode as Decode
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Api.FlagExtras"
        [ test "a member's feature row has a name and whether it is included, and the plan when it is not" <|
            \_ ->
                Decode.decodeString Extras.featuresDecoder """{"items":[{"key":"sso-saml","name":"Single sign-on","included":false,"availableOn":"Scale"},{"key":"advanced-search","name":"Advanced search","included":true}]}"""
                    |> Expect.equal
                        (Ok
                            [ { key = "sso-saml", name = "Single sign-on", included = False, availableOn = "Scale" }
                            , { key = "advanced-search", name = "Advanced search", included = True, availableOn = "" }
                            ]
                        )
        , test "an override row keeps the variation, its name and the note" <|
            \_ ->
                Decode.decodeString Extras.overridesDecoder """{"items":[{"tenantId":4,"tenant":"Nordlys Energi AS","slug":"nordlys","plan":"growth","variation":"on","variationName":"On","note":"Pilot","by":"Marte Nilsen","at":1000}]}"""
                    |> Result.map (List.map (\o -> ( o.tenantId, o.variation, o.note )))
                    |> Expect.equal (Ok [ ( 4, "on", "Pilot" ) ])
        , test "a staff row has the reason and the bucket of the evaluation" <|
            \_ ->
                Decode.decodeString Extras.staffRowsDecoder """{"items":[{"key":"k","name":"K","audience":"internal","variations":[{"key":"on","name":"On"},{"key":"off","name":"Off"}],"hasOverride":true,"evaluation":{"variation":"on","name":"On","reason":"override","ruleIndex":null,"ruleName":"","bucket":12.5}}]}"""
                    |> Result.map (List.map (\r -> ( r.reason, r.bucket, ( r.hasOverride, List.length r.variations ) )))
                    |> Expect.equal (Ok [ ( "override", Just 12.5, ( True, 2 ) ) ])
        ]
