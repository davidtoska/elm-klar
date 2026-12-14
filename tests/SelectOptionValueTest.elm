module SelectOptionValueTest exposing (suite)

{-| `Select.optionValue` and `Select.optionLabel` read an option back, so the
options are the one list an application keeps; the same options serve
`MultiSelect` (and `Autocomplete` and `Transfer`, which take the same type).
-}

import Expect
import Klar.MultiSelect as MultiSelect
import Klar.Select as Select
import Test exposing (Test, describe, test)


type CustomerId
    = CustomerId Int


customers : List (Select.Option CustomerId)
customers =
    [ Select.option (CustomerId 7) "Contoso Ltd" |> Select.withDescription "Oslo" |> Select.withGroup "Key accounts"
    , Select.option (CustomerId 9) "Fabrikam" |> Select.disabledOption
    ]


suite : Test
suite =
    describe "Select.optionValue and Select.optionLabel"
        [ test "give back the value and the label the option was made with" <|
            \_ ->
                List.map (\opt -> ( Select.optionValue opt, Select.optionLabel opt )) customers
                    |> Expect.equal [ ( CustomerId 7, "Contoso Ltd" ), ( CustomerId 9, "Fabrikam" ) ]
        , test "the label is not changed by description, group or disabled" <|
            \_ ->
                List.map Select.optionLabel customers
                    |> Expect.equal [ "Contoso Ltd", "Fabrikam" ]
        , test "follow mapOption" <|
            \_ ->
                customers
                    |> List.map (Select.mapOption (\(CustomerId n) -> String.fromInt n))
                    |> List.map Select.optionValue
                    |> Expect.equal [ "7", "9" ]
        , test "find the name of a chosen value without a list on the side" <|
            \_ ->
                let
                    state =
                        Select.init "customer" |> Select.setValue (Just (CustomerId 7))
                in
                customers
                    |> List.filter (\opt -> Just (Select.optionValue opt) == Select.value state)
                    |> List.map Select.optionLabel
                    |> Expect.equal [ "Contoso Ltd" ]
        , test "read the options of a MultiSelect" <|
            \_ ->
                let
                    state =
                        MultiSelect.init "customers" |> MultiSelect.setValues [ CustomerId 9, CustomerId 7 ]
                in
                customers
                    |> List.filter (\opt -> List.member (Select.optionValue opt) (MultiSelect.values state))
                    |> List.map Select.optionLabel
                    |> Expect.equal [ "Contoso Ltd", "Fabrikam" ]
        ]
