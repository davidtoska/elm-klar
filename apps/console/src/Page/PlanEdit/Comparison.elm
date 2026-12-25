module Page.PlanEdit.Comparison exposing (tiersText, view)

{-| Two price versions of a plan side by side: every price in every currency, and the usage tiers of each metric one of the
two has tiers for.
-}

import Api.PlanWrite as PlanWrite exposing (currencies, metrics, money)
import Api.Plans exposing (Tier, Version)
import Copy.PlanEdit as Texts
import Html exposing (Html)
import Klar.Compare as Compare
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)


view : Settings -> { onlyDifferences : Bool, onOnlyDifferences : Bool -> msg } -> List Version -> Html msg
view settings config versions =
    let
        locale =
            Settings.locale settings

        price currency label amount =
            Compare.text (currency ++ ": " ++ label)
                (\v ->
                    List.filter (\p -> p.currency == currency) v.prices
                        |> List.head
                        |> Maybe.map (amount >> money locale currency)
                        |> Maybe.withDefault ""
                )

        used metric currency =
            List.any (\v -> tiersText locale metric currency v.tiers /= "") versions

        tiers currency =
            List.filter (\metric -> used metric currency) metrics
                |> List.map (\metric -> Compare.text (currency ++ ": " ++ Texts.limitLabel locale metric) (.tiers >> tiersText locale metric currency))

        group currency =
            [ price currency (Texts.monthly locale) .monthlyMinor
            , price currency (Texts.annual locale) .annualMinor
            , price currency (Texts.seat locale) .seatMinor
            ]
    in
    Compare.view
        [ Compare.settings settings
        , Compare.id "planedit-compare"
        , Compare.onlyDifferences config.onlyDifferences
        , Compare.onOnlyDifferences config.onOnlyDifferences
        ]
        { ariaLabel = Texts.compareTitle locale
        , ids = Ids.int
        , id = .version
        , header = \v -> Html.text (Texts.versionWord locale v.version v.effectiveFrom)
        , fields =
            Compare.heading (Texts.prices locale)
                :: List.concatMap group currencies
                ++ Compare.heading (Texts.tiersTitle locale)
                :: List.concatMap tiers currencies
        }
        versions


{-| The tiers of one metric in one currency on one line: "up to 10,000,000: 0.0004, then 0.0002". Empty when there are none.
-}
tiersText : Locale -> String -> String -> List Tier -> String
tiersText locale metric currency tiers =
    let
        one tier =
            Texts.tierLine locale (Maybe.map (PlanWrite.countText locale) tier.upTo) (PlanWrite.unitText locale tier.unitMicro)
    in
    List.filter (\t -> t.metric == metric && t.currency == currency) tiers
        |> List.map one
        |> String.join "; "
