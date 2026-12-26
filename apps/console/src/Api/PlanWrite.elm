module Api.PlanWrite exposing (TierRow, badLimits, countText, currencies, detailsBody, limitTexts, metrics, money, parseDecimal, readLimits, readTiers, rewrite, tierTexts, unitText, versionBody)

{-| The numbers and bodies of the plan editor (E5): the numbers of a plan written as the reader writes them and
read back, and the JSON of a plan update and of a new price version. A text that does not parse gives `Nothing`, so nothing is sent.
-}

import Api.Plans exposing (Limit, Plan, Tier)
import Dict exposing (Dict)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.NumberInput as NumberInput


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


{-| A number from 0 with at most so many decimals, as a whole number of its smallest part.
-}
parseDecimal : Locale -> Int -> String -> Maybe Int
parseDecimal locale places raw =
    NumberInput.parse locale raw
        |> Maybe.andThen
            (\number ->
                let
                    scaled =
                        number * toFloat (10 ^ places)
                in
                if number >= 0 && abs (scaled - toFloat (round scaled)) < 0.001 then
                    Just (round scaled)

                else
                    Nothing
            )


countText : Locale -> Int -> String
countText =
    Format.int


{-| A unit price in millionths: 400 is "0.0004", and "0,0004" in Norwegian.
-}
unitText : Locale -> Int -> String
unitText locale micro =
    Format.decimalUpTo locale 6 (toFloat micro / 1000000)


{-| The same number after a change of language; a text that is no number stays as it is.
-}
rewrite : Locale -> Locale -> Int -> (Locale -> Int -> String) -> String -> String
rewrite from to places write text =
    parseDecimal from places text |> Maybe.map (write to) |> Maybe.withDefault text


limitTexts : Locale -> Plan -> Dict String String
limitTexts locale plan =
    List.map (\l -> ( l.metric, countText locale l.included )) plan.limits |> Dict.fromList


readLimits : Locale -> Plan -> Dict String String -> Maybe (List Limit)
readLimits locale plan texts =
    List.map (\l -> Dict.get l.metric texts |> Maybe.andThen (parseDecimal locale 0) |> Maybe.map (\included -> { l | included = included })) plan.limits
        |> every


{-| The metrics whose limit is no whole number from 0 up to what the server takes, in the order they stand.
-}
badLimits : Locale -> List String -> Dict String String -> List String
badLimits locale metricList texts =
    List.filter (\metric -> Dict.get metric texts |> Maybe.andThen (parseDecimal locale 0) |> Maybe.map (\n -> n > largestLimit) |> Maybe.withDefault True)
        metricList


largestLimit : Int
largestLimit =
    1000000000000


{-| The tiers of every metric and currency; the key is the two with a slash between.
-}
tierTexts : Locale -> List Tier -> Dict String (List TierRow)
tierTexts locale tiers =
    let
        add t =
            Dict.update (t.metric ++ "/" ++ t.currency)
                (\old -> Just (Maybe.withDefault [] old ++ [ { upTo = Maybe.map (countText locale) t.upTo |> Maybe.withDefault "", unit = unitText locale t.unitMicro } ]))
    in
    List.foldl add Dict.empty tiers


{-| Nothing when one of them is no number the server can take: whole limits, unit prices with up to six decimals.
-}
readTiers : Locale -> Dict String (List TierRow) -> Maybe (List Tier)
readTiers locale tiers =
    let
        tier key row =
            case String.split "/" key of
                [ metric, currency ] ->
                    Maybe.map2 (Tier metric currency)
                        (if String.isEmpty (String.trim row.upTo) then
                            Just Nothing

                         else
                            parseDecimal locale 0 row.upTo |> Maybe.map Just
                        )
                        (parseDecimal locale 6 row.unit)

                _ ->
                    Nothing
    in
    Dict.toList tiers |> List.concatMap (\( key, rows ) -> List.map (tier key) rows) |> every


every : List (Maybe a) -> Maybe (List a)
every =
    List.foldr (Maybe.map2 (::)) (Just [])


money : Locale -> String -> Int -> String
money locale currency minor =
    Money.currency currency
        |> Maybe.andThen (\c -> Money.fromMinor c minor)
        |> Maybe.map (Money.toString locale)
        |> Maybe.withDefault (String.fromInt minor)


detailsBody : Plan -> { a | name : String, description : String } -> List Limit -> Encode.Value
detailsBody plan model limits =
    let
        limit l =
            Encode.object
                [ ( "metric", Encode.string l.metric )
                , ( "included", Encode.int l.included )
                , ( "hardCap", Encode.bool l.hardCap )
                ]
    in
    Encode.object
        [ ( "version", Encode.int plan.version )
        , ( "name", Encode.string model.name )
        , ( "description", Encode.string model.description )
        , ( "limits", Encode.list limit limits )
        , ( "features", Encode.list Encode.string plan.featureKeys )
        ]


versionBody :
    Plan
    -> { effective : Maybe Date, prices : List { code : String, monthly : Money, annual : Money, seat : Money } }
    -> List Tier
    -> Encode.Value
versionBody plan values tiers =
    let
        price p =
            Encode.object
                [ ( "currency", Encode.string p.code )
                , ( "monthlyMinor", Money.encodeMinor p.monthly )
                , ( "annualMinor", Money.encodeMinor p.annual )
                , ( "seatMinor", Money.encodeMinor p.seat )
                ]

        tier t =
            Encode.object
                [ ( "metric", Encode.string t.metric )
                , ( "currency", Encode.string t.currency )
                , ( "upTo", Maybe.map Encode.int t.upTo |> Maybe.withDefault Encode.null )
                , ( "unitPriceMicro", Encode.int t.unitMicro )
                ]
    in
    Encode.object
        [ ( "version", Encode.int plan.version )
        , ( "effectiveFrom", Encode.string (Maybe.map Date.toIso values.effective |> Maybe.withDefault "") )
        , ( "prices", Encode.list price values.prices )
        , ( "tiers", Encode.list tier tiers )
        ]
