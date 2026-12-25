module ApiTest exposing (suite)

import Api
import Api.Session
import Dict
import Expect
import Flags
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Theme as Theme
import Test exposing (Test, describe, test)


failure : Int -> Api.Failure
failure status =
    { status = status, code = "x", message = "", fields = Dict.fromList [ ( "name", "Name is required" ) ], body = Encode.null }


sessionText : String
sessionText =
    """{"user":{"id":3,"email":"anna@ledger.example","name":"Anna Berg","role":"accountant"},"permissions":["ledger.read","customer.read"],"demo":true,"preferences":{"locale":"nb","mode":"dark","density":"compact"}}"""


suite : Test
suite =
    describe "Api"
        [ describe "idempotency keys"
            [ test "a key is taken once and kept until the write is answered" <|
                \_ ->
                    let
                        ( first, keys ) =
                            Api.takeKey (Api.initKeys "abc")

                        ( again, _ ) =
                            Api.takeKey keys
                    in
                    Expect.equal ( "ledger-abc-0", "ledger-abc-0" ) ( first, again )
            , test "an answer from the server settles the key, so the next write has a new one" <|
                \_ ->
                    let
                        ( _, keys ) =
                            Api.takeKey (Api.initKeys "abc")

                        ( next, _ ) =
                            keys |> Api.settleKey (Err (failure 422)) |> Api.takeKey
                    in
                    next |> Expect.equal "ledger-abc-1"
            , test "a lost answer keeps the key, so the retry is the same write" <|
                \_ ->
                    let
                        ( _, keys ) =
                            Api.takeKey (Api.initKeys "abc")

                        ( retry, _ ) =
                            keys |> Api.settleKey (Err (failure 0)) |> Api.takeKey
                    in
                    retry |> Expect.equal "ledger-abc-0"
            , test "a success settles the key" <|
                \_ ->
                    (Api.initKeys "abc" |> Api.takeKey |> Tuple.second |> Api.settleKey (Ok ())).pending
                        |> Expect.equal Nothing
            ]
        , describe "failures"
            [ test "a refused check says the reasons, not that some fields need attention" <|
                \_ ->
                    """{"code":"validation","message":"Some fields need attention.","fields":{"date":"The period 2026-10 is closed.","due":"The period 2026-10 is closed.","lines":"Add a line."}}"""
                        |> Api.failureFrom 422
                        |> .message
                        |> Expect.equal "The period 2026-10 is closed. Add a line."
            , test "any other refusal keeps the sentence of the server" <|
                \_ ->
                    """{"code":"notYours","message":"A sales user edits only their own drafts."}"""
                        |> Api.failureFrom 403
                        |> .message
                        |> Expect.equal "A sales user edits only their own drafts."
            , test "a 422 becomes the field messages of the form" <|
                \_ ->
                    case Api.submissionError (failure 422) of
                        Submission.Rejected [ { field, message } ] ->
                            Expect.equal ( "name", "Name is required" ) ( field, message )

                        _ ->
                            Expect.fail "expected one rejected field"
            , test "any other status is a failed submission, not field messages" <|
                \_ ->
                    case Api.submissionError (failure 500) of
                        Submission.Failed _ ->
                            Expect.pass

                        _ ->
                            Expect.fail "expected a failed submission"
            , test "a field message is found by name" <|
                \_ ->
                    ( Api.fieldMessage "name" (failure 422), Api.fieldMessage "email" (failure 422) )
                        |> Expect.equal ( Just "Name is required", Nothing )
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
            , test "malformed flags fall back to the defaults" <|
                \_ ->
                    Flags.decode (Encode.string "nonsense")
                        |> (\flags -> ( flags.seed, Locale.toCode (Settings.locale flags.settings) ))
                        |> Expect.equal ( "seed", "en" )
            ]
        ]
