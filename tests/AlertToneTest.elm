module AlertToneTest exposing (suite)

{-| The tone of an alert is said in words for screen readers, not only by
color and a hidden icon.
-}

import Expect
import Html
import Klar.Alert as Alert
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Theme exposing (Tone(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Alert tone for screen readers"
        [ test "a danger alert starts with a hidden Error" <|
            \_ ->
                Alert.view [ Alert.tone Danger ] "Failed"
                    |> inDiv
                    |> Query.find [ Selector.class "klar-sr-only" ]
                    |> Query.has [ Selector.text "Error: " ]
        , test "a warning is Advarsel in Norwegian" <|
            \_ ->
                Alert.view [ Alert.tone Warning, Alert.settings (Settings.withLocale Locale.nb Settings.default) ] "Careful"
                    |> inDiv
                    |> Query.find [ Selector.class "klar-sr-only" ]
                    |> Query.has [ Selector.text "Advarsel: " ]
        , test "success and info have a word" <|
            \_ ->
                Expect.all
                    [ \_ -> Alert.view [ Alert.tone Success ] "Saved" |> inDiv |> Query.has [ Selector.text "Success: " ]
                    , \_ -> Alert.view [ Alert.tone Info ] "Note" |> inDiv |> Query.has [ Selector.text "Information: " ]
                    ]
                    ()
        , test "a neutral alert has no hidden word" <|
            \_ ->
                Alert.view [ Alert.tone Neutral ] "Plain"
                    |> inDiv
                    |> Query.hasNot [ Selector.class "klar-sr-only" ]
        ]


inDiv : Html.Html msg -> Query.Single msg
inDiv html =
    Html.div [] [ html ] |> Query.fromHtml
