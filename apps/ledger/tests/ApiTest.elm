module ApiTest exposing (suite)

import Api
import Api.Session
import Expect
import Flags
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme as Theme
import Test exposing (Test, describe, test)


sessionText : String
sessionText =
    """{"user":{"id":3,"email":"anna@ledger.example","name":"Anna Berg","role":"accountant"},"permissions":["ledger.read","customer.read"],"demo":true,"preferences":{"locale":"nb","mode":"dark","density":"compact"}}"""


refusal : Int -> String -> Maybe Remote.Problem
refusal status body =
    case KlarApi.read (Decode.succeed ()) (KlarApi.Answered status body) of
        Ok () ->
            Nothing

        Err problem ->
            Just problem


suite : Test
suite =
    describe "Api"
        [ describe "failures"
            [ test "a refused check says the reasons, not that some fields need attention" <|
                \_ ->
                    refusal 422 """{"code":"validation","message":"Some fields need attention.","fields":{"date":"The period 2026-10 is closed.","due":"The period 2026-10 is closed.","lines":"Add a line."}}"""
                        |> Maybe.map (Api.explain Locale.en)
                        |> Expect.equal (Just "The period 2026-10 is closed. Add a line.")
            , test "any other refusal keeps the sentence of the server" <|
                \_ ->
                    refusal 403 """{"code":"notYours","message":"A sales user edits only their own drafts."}"""
                        |> Maybe.map (Api.explain Locale.en)
                        |> Expect.equal (Just "A sales user edits only their own drafts.")
            , test "a refusal without a sentence is still told, and never by its code" <|
                \_ ->
                    refusal 500 """{"code":"internal"}"""
                        |> Maybe.map (Api.explain Locale.nb)
                        |> Expect.all
                            [ Expect.notEqual (Just "")
                            , Expect.notEqual Nothing
                            , Maybe.map (String.contains "internal") >> Expect.equal (Just False)
                            ]
            , test "a field message is found by name" <|
                \_ ->
                    refusal 422 """{"code":"validation","message":"","fields":{"name":"Name is required"}}"""
                        |> Maybe.map (\problem -> ( Api.fieldMessage "name" problem, Api.fieldMessage "email" problem ))
                        |> Expect.equal (Just ( Just "Name is required", Nothing ))
            ]
        , describe "session"
            [ test "the session decodes the user, the permissions and the preferences" <|
                \_ ->
                    case Decode.decodeString Api.Session.sessionDecoder sessionText of
                        Ok session ->
                            Expect.equal ( "Anna Berg", [ "ledger.read", "customer.read" ], True ) ( session.user.name, session.permissions, session.demo )

                        Err error ->
                            Expect.fail (Decode.errorToString error)
            , test "a session with null preferences has none" <|
                \_ ->
                    Decode.decodeString Api.Session.sessionDecoder """{"user":{"id":1,"email":"a@b","name":"A","role":"viewer"},"permissions":[],"preferences":null}"""
                        |> Result.map (\session -> ( session.preferences == Nothing, session.demo ))
                        |> Expect.equal (Ok ( True, False ))
            , test "the stored preferences are applied to the settings" <|
                \_ ->
                    case Decode.decodeString Api.Session.sessionDecoder sessionText |> Result.toMaybe |> Maybe.andThen .preferences of
                        Just value ->
                            Decode.decodeValue (Settings.preferencesDecoder Settings.default) value
                                |> Result.map (\settings -> ( Locale.toCode (Settings.locale settings), Settings.density settings == Theme.Compact, Settings.mode settings == Theme.Dark ))
                                |> Expect.equal (Ok ( "nb", True, True ))

                        Nothing ->
                            Expect.fail "expected preferences"
            ]
        , describe "flags"
            [ test "the preferences text from boot.js sets language and density" <|
                \_ ->
                    let
                        flags =
                            Flags.decode
                                (Encode.object
                                    [ ( "seed", Encode.string "s" )
                                    , ( "language", Encode.string "en" )
                                    , ( "preferences", Encode.string """{"locale":"nb","mode":"light","density":"comfortable"}""" )
                                    ]
                                )
                    in
                    ( Locale.toCode (Settings.locale flags.settings), Settings.density flags.settings == Theme.Comfortable )
                        |> Expect.equal ( "nb", True )
            , test "no stored preferences falls back to the browser language" <|
                \_ ->
                    Flags.decode (Encode.object [ ( "language", Encode.string "nb" ), ( "preferences", Encode.null ) ])
                        |> (\flags -> Locale.toCode (Settings.locale flags.settings))
                        |> Expect.equal "nb"
            , test "what somebody has not chosen is the browser's, not what the person before chose" <|
                \_ ->
                    let
                        flags =
                            Flags.decode
                                (Encode.object
                                    [ ( "language", Encode.string "en-GB" )
                                    , ( "preferences", Encode.string """{"locale":"nb","mode":"dark","density":"compact"}""" )
                                    ]
                                )

                        unchosen =
                            Flags.unchosen flags.browser flags.settings
                    in
                    ( Locale.toCode (Settings.locale unchosen), Settings.mode unchosen, Settings.density unchosen == Settings.density Settings.default )
                        |> Expect.equal ( "en", Theme.Light, True )
            , test "malformed flags fall back to the defaults" <|
                \_ ->
                    Flags.decode (Encode.string "nonsense")
                        |> (\flags -> ( flags.seed, Locale.toCode (Settings.locale flags.settings) ))
                        |> Expect.equal ( "seed", "en" )
            ]
        ]
