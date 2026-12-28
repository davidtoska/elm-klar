module PreferencesTest exposing (suite)

import Context
import Copy.Audit as Audit
import CorrectionsTest
import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Page.Appearance
import Preferences
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


{-| The page as another person left it: Norwegian, dark, and the theme of an organisation.
-}
earlier : Settings
earlier =
    Settings.default |> Settings.withLocale Locale.nb |> Settings.withMode Theme.Dark |> Settings.withTheme ocean


ocean : Theme.Theme
ocean =
    Theme.fromKey "ocean" |> Maybe.withDefault Theme.klar


taken : List ( String, String ) -> ( List String, String )
taken stored =
    Preferences.fromSession (Encode.object (List.map (Tuple.mapSecond Encode.string) stored)) { zone = Time.utc, settings = Settings.default |> Settings.withMode Theme.System } earlier
        |> Tuple.mapFirst (\settings -> [ Locale.toCode (Settings.locale settings), Theme.modeKey (Settings.mode settings), Theme.key (Settings.theme settings) ])


suite : Test
suite =
    describe "Preferences"
        [ test "what a person chose is taken over" <|
            \_ ->
                taken [ ( "locale", "en" ), ( "mode", "light" ), ( "theme", "ocean" ), ( "zone", "utc" ) ]
                    |> Expect.equal ( [ "en", "light", "ocean" ], "utc" )
        , test "without a choice the language and the look are the browser's, and nothing is as the person before had it" <|
            \_ ->
                taken [] |> Expect.equal ( [ "en", "system", Theme.key Theme.klar ], "browser" )
        , test "one choice leaves the others to the browser" <|
            \_ ->
                taken [ ( "mode", "light" ) ] |> Expect.equal ( [ "en", "light", Theme.key Theme.klar ], "browser" )
        , test "in a support view nothing on the Appearance page can be chosen, and the page says why" <|
            \_ ->
                let
                    context =
                        Context.fromSession Settings.default "" "" "" Nothing CorrectionsTest.session

                    locked viewing =
                        (Page.Appearance.view { context | viewing = viewing }).body |> Query.fromHtml

                    language =
                        Query.find [ Selector.id "pref-locale" ] >> Query.findAll [ Selector.attribute (Attr.disabled True) ] >> Query.count (Expect.equal 2)
                in
                Expect.all
                    [ \_ -> locked True |> language
                    , \_ -> locked True |> Query.has [ Selector.text "You can change these when you have stopped viewing." ]
                    , \_ -> locked False |> Query.hasNot [ Selector.attribute (Attr.disabled True) ]
                    ]
                    ()
        , test "the audit log tells changed preferences in the words of the Appearance page" <|
            \_ ->
                [ change "locale" (Just "en") (Just "nb"), change "mode" (Just "") (Just "dark"), change "density" Nothing (Just "compact"), change "zone" (Just "browser") (Just "utc"), change "theme" (Just "klar") (Just "unheard-of") ]
                    |> List.map (Audit.change Locale.nb "preferences")
                    |> Expect.equal
                        [ change "Språk" (Just "English") (Just "Norsk bokmål")
                        , change "Visning" Nothing (Just "Mørk")
                        , change "Tetthet" Nothing (Just "Kompakt")
                        , change "Tidssone" (Just "Nettleserens tidssone") (Just "Alltid UTC")
                        , change "Tema" (Just (Theme.name Locale.nb Theme.klar)) (Just "unheard-of")
                        ]
        , test "a field of anything else keeps its name and its values" <|
            \_ ->
                Audit.change Locale.nb "tenant" (change "locale" (Just "en") Nothing)
                    |> Expect.equal (change "locale" (Just "en") Nothing)
        , test "the two actions of Klar and their entities have names in both languages" <|
            \_ ->
                [ Locale.en, Locale.nb ]
                    |> List.map (\locale -> [ Audit.actionName locale "preferences.update" "", Audit.actionName locale "savedViews.update" "", Audit.entityName locale "preferences", Audit.entityName locale "savedViews" ])
                    |> Expect.equal
                        [ [ "Own settings changed", "Saved views changed", "Own settings", "Saved views" ]
                        , [ "Egne innstillinger endret", "Lagrede visninger endret", "Egne innstillinger", "Lagrede visninger" ]
                        ]
        ]


change : String -> Maybe String -> Maybe String -> { field : String, before : Maybe String, after : Maybe String }
change field before after =
    { field = field, before = before, after = after }
