module Page.LeavePolicies.Words exposing (countries, countryName, countryRank, methodLabel, nonEmpty, yesNo)

{-| The countries of the leave policies and the words for what a policy holds.
-}

import Context exposing (Context)
import Ui


countries : List String
countries =
    [ "NO", "SE", "GB", "DK" ]


countryName : Context -> String -> String
countryName ctx code =
    case code of
        "NO" ->
            Ui.pick ctx "Norge" "Norway"

        "SE" ->
            Ui.pick ctx "Sverige" "Sweden"

        "GB" ->
            Ui.pick ctx "Storbritannia" "United Kingdom"

        "DK" ->
            Ui.pick ctx "Danmark" "Denmark"

        other ->
            other


countryRank : String -> Int
countryRank code =
    countries |> List.indexedMap Tuple.pair |> List.filter (\( _, c ) -> c == code) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 9


nonEmpty : String -> Maybe String
nonEmpty s =
    if s == "" then
        Nothing

    else
        Just s


yesNo : Context -> Bool -> String
yesNo ctx b =
    if b then
        Ui.pick ctx "Ja" "Yes"

    else
        Ui.pick ctx "Nei" "No"


methodLabel : Context -> String -> String
methodLabel ctx method =
    case method of
        "grant" ->
            Ui.pick ctx "Tildeles 1. januar" "Granted on 1 January"

        "monthly" ->
            Ui.pick ctx "Opptjenes hver måned" "Accrued every month"

        "none" ->
            Ui.pick ctx "Ingen saldo" "No balance"

        other ->
            other
