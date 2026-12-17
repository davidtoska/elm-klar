module Api.PlanWrite exposing (TierRow, currencies, detailsBody, metrics, minorText, money, parseDecimal, priceKey, versionBody)

{-| The numbers and bodies of the plan editor (E5): decimal texts as whole minor units, and the JSON of
a plan update and of a new price version. A text that does not parse gives `Nothing`, so nothing is sent.
-}

import Api.Plans exposing (Plan)
import Dict exposing (Dict)
import Json.Encode as Encode
import Klar.Locale exposing (Locale)
import Klar.Money as Money


type alias TierRow =
    { upTo : String
    , unit : String
    }


currencies : List String
currencies =
    [ "NOK", "EUR", "USD", "SEK", "DKK", "GBP" ]


metrics : List String
metrics =
    [ "api_calls", "events_delivered", "storage_gb" ]


priceKey : String -> String -> String
priceKey currency field =
    currency ++ "." ++ field


parseDecimal : Int -> String -> Maybe Int
parseDecimal places raw =
    let
        digits text =
            not (String.isEmpty text) && String.all Char.isDigit text
    in
    case String.split "." (String.replace "," "." (String.trim raw)) of
        [ whole ] ->
            if digits whole then
                Maybe.map (\w -> w * 10 ^ places) (String.toInt whole)

            else
                Nothing

        [ whole, fraction ] ->
            if digits whole && (fraction == "" || digits fraction) && String.length fraction <= places then
                Maybe.map2 (\w f -> w * 10 ^ places + f) (String.toInt whole) (String.toInt (String.padRight places '0' fraction) |> Maybe.withDefault 0 |> Just)

            else
                Nothing

        _ ->
            Nothing


minorText : Int -> String
minorText minor =
    String.fromInt (minor // 100) ++ "." ++ String.padLeft 2 '0' (String.fromInt (modBy 100 minor))


money : Locale -> String -> Int -> String
money locale currency minor =
    Money.currency currency
        |> Maybe.andThen (\c -> Money.fromMinor c minor)
        |> Maybe.map (Money.toString locale)
        |> Maybe.withDefault (String.fromInt minor)


detailsBody : Plan -> { a | name : String, description : String, limits : Dict String String } -> Maybe Encode.Value
detailsBody plan model =
    let
        limit l =
            Dict.get l.metric model.limits
                |> Maybe.andThen (parseDecimal 0)
                |> Maybe.map
                    (\included ->
                        Encode.object
                            [ ( "metric", Encode.string l.metric )
                            , ( "included", Encode.int included )
                            , ( "hardCap", Encode.bool l.hardCap )
                            ]
                    )

        encoded =
            List.map limit plan.limits
    in
    if List.any ((==) Nothing) encoded then
        Nothing

    else
        Just
            (Encode.object
                [ ( "version", Encode.int plan.version )
                , ( "name", Encode.string model.name )
                , ( "description", Encode.string model.description )
                , ( "limits", Encode.list identity (List.filterMap identity encoded) )
                , ( "features", Encode.list Encode.string plan.featureKeys )
                ]
            )


versionBody : Plan -> { a | effective : String, prices : Dict String String, tiers : Dict String (List TierRow) } -> Maybe Encode.Value
versionBody plan model =
    let
        price currency =
            let
                read field =
                    Dict.get (priceKey currency field) model.prices |> Maybe.andThen (parseDecimal 2)
            in
            Maybe.map3
                (\m a s ->
                    Encode.object
                        [ ( "currency", Encode.string currency )
                        , ( "monthlyMinor", Encode.int m )
                        , ( "annualMinor", Encode.int a )
                        , ( "seatMinor", Encode.int s )
                        ]
                )
                (read "monthly")
                (read "annual")
                (read "seat")

        tier key row =
            case String.split "/" key of
                [ metric, currency ] ->
                    Maybe.map2
                        (\upTo unit ->
                            Encode.object
                                [ ( "metric", Encode.string metric )
                                , ( "currency", Encode.string currency )
                                , ( "upTo", upTo )
                                , ( "unitPriceMicro", Encode.int unit )
                                ]
                        )
                        (if String.isEmpty (String.trim row.upTo) then
                            Just Encode.null

                         else
                            parseDecimal 0 row.upTo |> Maybe.map Encode.int
                        )
                        (parseDecimal 6 row.unit)

                _ ->
                    Nothing

        prices =
            List.map price currencies

        tiers =
            Dict.toList model.tiers |> List.concatMap (\( key, rows ) -> List.map (tier key) rows)
    in
    if List.any ((==) Nothing) prices || List.any ((==) Nothing) tiers then
        Nothing

    else
        Just
            (Encode.object
                [ ( "version", Encode.int plan.version )
                , ( "effectiveFrom", Encode.string (String.trim model.effective) )
                , ( "prices", Encode.list identity (List.filterMap identity prices) )
                , ( "tiers", Encode.list identity (List.filterMap identity tiers) )
                ]
            )
