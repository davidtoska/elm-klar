module Page.PlanEdit.Tiers exposing (Config, view)

{-| The usage tiers of one metric in one currency, a row for each, with the choice of which metric and currency.
-}

import Api.PlanWrite exposing (TierRow, currencies, metrics)
import Copy.PlanEdit as Texts
import Html exposing (Html)
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput


type alias Config msg =
    { metric : Select.State String
    , currency : Select.State String
    , onMetric : Select.Msg String -> msg
    , onCurrency : Select.Msg String -> msg
    , onUpTo : Int -> String -> msg
    , onUnit : Int -> String -> msg
    , onRemove : Int -> msg
    , onAdd : msg
    }


view : Settings -> Config msg -> List TierRow -> Html msg
view settings config rows =
    let
        locale =
            Settings.locale settings

        field f =
            TextInput.view
                ([ TextInput.id f.id, TextInput.label f.label, TextInput.value f.value, TextInput.onInput f.onInput, TextInput.settings settings ]
                    ++ (Maybe.map (TextInput.placeholder >> List.singleton) f.placeholder |> Maybe.withDefault [])
                )

        row index r =
            Layout.row [ Layout.gap 2, Layout.alignEnd ]
                [ field
                    { id = "planedit-tier-upto-" ++ String.fromInt (index + 1)
                    , label = Texts.tierUpTo locale (index + 1)
                    , value = r.upTo
                    , onInput = config.onUpTo index
                    , placeholder = Just (Texts.openEnded locale)
                    }
                , field
                    { id = "planedit-tier-unit-" ++ String.fromInt (index + 1)
                    , label = Texts.tierUnit locale (index + 1)
                    , value = r.unit
                    , onInput = config.onUnit index
                    , placeholder = Nothing
                    }
                , Button.view [ Button.secondary, Button.id ("planedit-tier-remove-" ++ String.fromInt (index + 1)), Button.onClick (config.onRemove index), Button.settings settings ] (Texts.removeTier locale (index + 1))
                ]
    in
    Layout.stack [ Layout.gap 2 ]
        ([ Layout.row [ Layout.gap 2 ]
            [ Select.view config.onMetric
                [ Select.options (List.map (\m -> Select.option m (Texts.limitLabel locale m)) metrics)
                , Select.label (Texts.tierMetric locale)
                , Select.settings settings
                ]
                config.metric
            , Select.view config.onCurrency
                [ Select.options (List.map (\c -> Select.option c c) currencies)
                , Select.label (Texts.tierCurrency locale)
                , Select.settings settings
                ]
                config.currency
            ]
         ]
            ++ List.indexedMap row rows
            ++ [ Layout.row [ Layout.gap 2 ] [ Button.view [ Button.secondary, Button.id "planedit-tier-add", Button.onClick config.onAdd, Button.settings settings ] (Texts.addTier locale) ] ]
        )
