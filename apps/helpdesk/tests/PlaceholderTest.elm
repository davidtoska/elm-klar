module PlaceholderTest exposing (suite)

import Api.Macros as Macros
import Expect
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Macro placeholders"
        [ test "every known placeholder is accepted" <|
            \_ ->
                Macros.placeholders
                    |> List.map (\name -> "Hi {{" ++ name ++ "}}")
                    |> List.filterMap Macros.unknownPlaceholder
                    |> Expect.equal []
        , test "an unknown placeholder is named as it stands" <|
            \_ -> Macros.unknownPlaceholder "Hi {{customer.nickname}}," |> Expect.equal (Just "{{customer.nickname}}")
        , test "spaces inside the braces do not matter" <|
            \_ -> Macros.unknownPlaceholder "Hi {{ customer.name }}" |> Expect.equal Nothing
        , test "the first unknown one is named" <|
            \_ -> Macros.unknownPlaceholder "{{ticket.id}} {{a}} {{b}}" |> Expect.equal (Just "{{a}}")
        , test "an unclosed brace pair is plain text" <|
            \_ -> Macros.unknownPlaceholder "Use {{ to open" |> Expect.equal Nothing
        , test "a text without placeholders is fine" <|
            \_ -> Macros.unknownPlaceholder "Thanks for writing." |> Expect.equal Nothing
        ]
