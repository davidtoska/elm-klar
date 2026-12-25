module PreferencesTest exposing (suite)

import Api exposing (User)
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Settings as Settings
import Preferences
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "The language of the one who signs in, in a tab where another person read Norwegian"
        [ test "a person who never chose reads the browser's" <|
            \_ -> after False "nb" |> Expect.equal "en"
        , test "a person who chose keeps the choice, whatever the browser says" <|
            \_ -> after True "nb" |> Expect.equal "nb"
        ]


{-| The language after the sign-in: the browser is English and the settings are still in Norwegian.
-}
after : Bool -> String -> String
after chosen locale =
    case D.decodeValue Api.userDecoder (session chosen locale) of
        Ok user ->
            language user

        Err problem ->
            D.errorToString problem


language : User -> String
language user =
    Settings.default
        |> Settings.withLocale Locale.nb
        |> Preferences.withUser (Preferences.browserLocale (E.object [ ( "language", E.string "en-GB" ) ])) user
        |> Settings.locale
        |> Locale.toCode


session : Bool -> String -> E.Value
session chosen locale =
    E.object
        [ ( "id", E.string "jamie" )
        , ( "name", E.string "Jamie" )
        , ( "role", E.string "quality" )
        , ( "org", E.string "harbor" )
        , ( "scope", E.string "" )
        , ( "email", E.string "jamie@harborsupply.example" )
        , ( "title", E.string "Quality" )
        , ( "permissions", E.list E.string [] )
        , ( "preferences", E.object [ ( "locale", E.string locale ), ( "mode", E.string "system" ), ( "density", E.string "normal" ) ] )
        , ( "languageChosen", E.bool chosen )
        , ( "zone", E.object [ ( "name", E.string "Europe/Oslo" ), ( "default", E.int 60 ), ( "offsets", E.list identity [] ) ] )
        ]
