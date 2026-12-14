module ShortcutSequenceFastTest exposing (suite)

{-| Key presses that come faster than the page is drawn: two keydowns are heard by
the same view (its `Shortcut.listen` decoder holds the state of that view), and
the messages are applied to the model one after the other, as the Elm runtime
does when the next frame has not come yet.
-}

import Expect
import Html
import Json.Encode as Encode
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Runner


type Msg
    = ShortcutMsg Shortcut.Msg
    | GoHome
    | GoToOrders
    | OpenPalette
    | SaveAll
    | ShowAll
    | UndoAll


shortcuts : List (Shortcut Msg)
shortcuts =
    [ Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'h' ]) "Navigation" "Go home" GoHome
    , Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'o' ]) "Navigation" "Go to orders" GoToOrders
    , Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.space ]) "Navigation" "Show all" ShowAll
    , Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) "Navigation" "Open the command palette" OpenPalette |> Shortcut.inInputs
    , Shortcut.shortcut (Shortcut.sequence [ Shortcut.mod (Shortcut.char 'j'), Shortcut.mod (Shortcut.char 's') ]) "Orders" "Save all" SaveAll
    , Shortcut.shortcut (Shortcut.sequence [ Shortcut.mod (Shortcut.char 'u'), Shortcut.mod (Shortcut.char 'z') ]) "Orders" "Undo all" UndoAll |> Shortcut.inInputs
    ]


type alias Key =
    { key : String
    , code : String
    , ctrl : Bool
    , repeat : Bool
    , time : Float
    , tag : String
    , inDialog : Bool
    }


plain : String -> Float -> Key
plain key time =
    { key = key, code = "", ctrl = False, repeat = False, time = time, tag = "DIV", inDialog = False }


withCtrl : String -> Float -> Key
withCtrl key time =
    { key = key, code = "", ctrl = True, repeat = False, time = time, tag = "DIV", inDialog = False }


inField : Key -> Key
inField k =
    { k | tag = "INPUT" }


keydown : Key -> ( String, Encode.Value )
keydown k =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string k.key )
            , ( "code", Encode.string k.code )
            , ( "ctrlKey", Encode.bool k.ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "repeat", Encode.bool k.repeat )
            , ( "timeStamp", Encode.float k.time )
            , ( "defaultPrevented", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "target"
              , Encode.object
                    [ ( "tagName", Encode.string k.tag )
                    , ( "isContentEditable", Encode.bool False )
                    , ( "parentElement"
                      , if k.inDialog then
                            Encode.object [ ( "tagName", Encode.string "SECTION" ), ( "ariaModal", Encode.string "true" ) ]

                        else
                            Encode.object [ ( "tagName", Encode.string "BODY" ) ]
                      )
                    ]
              )
            , ( "view", Encode.object [ ( "navigator", Encode.object [ ( "platform", Encode.string "Win32" ) ] ) ] )
            ]
        )


{-| What one keydown on a view drawn with `viewState` sends: the message (if
any) and whether the browser's own action is prevented.
-}
heard : Shortcut.State -> Key -> { msg : Maybe Shortcut.Msg, prevented : Bool }
heard viewState k =
    let
        simulated =
            Html.div [ Shortcut.listen ShortcutMsg shortcuts viewState ] []
                |> Query.fromHtml
                |> Event.simulate (keydown k)
    in
    case Event.toResult simulated of
        Ok (ShortcutMsg m) ->
            { msg = Just m
            , prevented = Test.Runner.getFailureReason (Event.expectPreventDefault simulated) == Nothing
            }

        _ ->
            { msg = Nothing, prevented = False }


{-| All the keys are heard by one view, drawn with `Shortcut.init` (no frame in
between), and their messages are applied to the model in order: what fired.
-}
fastOnOneView : List Key -> List (Maybe Msg)
fastOnOneView keys =
    keys
        |> List.foldl
            (\k ( model, fired ) ->
                case (heard Shortcut.init k).msg of
                    Just m ->
                        let
                            ( next, out ) =
                                Shortcut.update shortcuts m model
                        in
                        ( next, fired ++ [ out ] )

                    Nothing ->
                        ( model, fired ++ [ Nothing ] )
            )
            ( Shortcut.init, [] )
        |> Tuple.second


{-| The state after the keys, each heard by the view of the state before it.
-}
stateAfter : List Key -> Shortcut.State
stateAfter keys =
    List.foldl
        (\k model ->
            case (heard model k).msg of
                Just m ->
                    Shortcut.update shortcuts m model |> Tuple.first

                Nothing ->
                    model
        )
        Shortcut.init
        keys


{-| A key heard by the view of `viewState` and applied to the model `model`:
whether the browser's action is prevented and what fired.
-}
outcome : Shortcut.State -> Shortcut.State -> Key -> { prevented : Bool, fired : Maybe Msg }
outcome viewState model k =
    let
        result =
            heard viewState k
    in
    { prevented = result.prevented
    , fired = result.msg |> Maybe.andThen (\m -> Shortcut.update shortcuts m model |> Tuple.second)
    }


suite : Test
suite =
    describe "Klar.Shortcut: a sequence typed before the next frame"
        [ describe "update decides with the model"
            [ test "g then h, both heard by the same stale view, goes home" <|
                \_ ->
                    fastOnOneView [ plain "g" 1000, plain "h" 1016 ]
                        |> Expect.equal [ Nothing, Just GoHome ]
            , test "g then o on the same stale view goes to orders" <|
                \_ ->
                    fastOnOneView [ plain "g" 1000, plain "o" 1010 ]
                        |> Expect.equal [ Nothing, Just GoToOrders ]
            , test "g, h, h on one stale view fires once: the third key is decided with the newer state" <|
                \_ ->
                    fastOnOneView [ plain "g" 1000, plain "h" 1010, plain "h" 1020 ]
                        |> Expect.equal [ Nothing, Just GoHome, Nothing ]
            , test "a view drawn while g was pending, heard again after the sequence fired, does not fire it twice" <|
                \_ ->
                    outcome (stateAfter [ plain "g" 1000 ]) (stateAfter [ plain "g" 1000, plain "h" 1010 ]) (plain "h" 1020)
                        |> .fired
                        |> Expect.equal Nothing
            , test "the sequence still times out: h 1200 ms after g on one stale view fires nothing" <|
                \_ ->
                    fastOnOneView [ plain "g" 1000, plain "h" 2200 ]
                        |> Expect.equal [ Nothing, Nothing ]
            , test "a wrong key in between on one stale view ends the sequence: g q h fires nothing" <|
                \_ ->
                    fastOnOneView [ plain "g" 1000, plain "q" 1005, plain "h" 1010 ]
                        |> Expect.equal [ Nothing, Nothing, Nothing ]
            , test "Ctrl+J then Ctrl+S on one stale view saves all" <|
                \_ ->
                    fastOnOneView [ withCtrl "j" 1000, withCtrl "s" 1010 ]
                        |> Expect.equal [ Nothing, Just SaveAll ]
            , test "Ctrl+J then Ctrl+S on a Russian layout (found by the place of the key) on one stale view saves all" <|
                \_ ->
                    fastOnOneView
                        [ withCtrl "о" 1000 |> (\k -> { k | code = "KeyJ" })
                        , withCtrl "ы" 1010 |> (\k -> { k | code = "KeyS" })
                        ]
                        |> Expect.equal [ Nothing, Just SaveAll ]
            , test "Ctrl+U then Ctrl+Z in a field (marked inInputs) on one stale view undoes all" <|
                \_ ->
                    fastOnOneView [ withCtrl "u" 1000 |> inField, withCtrl "z" 1010 |> inField ]
                        |> Expect.equal [ Nothing, Just UndoAll ]
            ]
        , describe "the browser's own action"
            [ test "a lone Ctrl+S that ends a sequence keeps its action (the page can be saved), and fires nothing" <|
                \_ ->
                    outcome Shortcut.init Shortcut.init (withCtrl "s" 1000)
                        |> Expect.equal { prevented = False, fired = Nothing }
            , test "Ctrl+S is prevented and saves all while the view has Ctrl+J under way" <|
                \_ ->
                    let
                        afterJ =
                            stateAfter [ withCtrl "j" 1000 ]
                    in
                    outcome afterJ afterJ (withCtrl "s" 1010)
                        |> Expect.equal { prevented = True, fired = Just SaveAll }
            , test "a lone Ctrl+Z in a field that ends an inInputs sequence keeps its action (undo in the field)" <|
                \_ ->
                    outcome Shortcut.init Shortcut.init (withCtrl "z" 1000 |> inField)
                        |> Expect.equal { prevented = False, fired = Nothing }
            , test "Ctrl+Z in a field is prevented and undoes all while the view has Ctrl+U under way" <|
                \_ ->
                    let
                        afterU =
                            stateAfter [ withCtrl "u" 1000 |> inField ]
                    in
                    outcome afterU afterU (withCtrl "z" 1010 |> inField)
                        |> Expect.equal { prevented = True, fired = Just UndoAll }
            , test "a printable key that ends a sequence is prevented also on a stale view (no quick find)" <|
                \_ ->
                    heard Shortcut.init (plain "h" 1010)
                        |> (\result -> { sent = result.msg /= Nothing, prevented = result.prevented })
                        |> Expect.equal { sent = True, prevented = True }
            , test "a lone space that ends a sequence keeps its action (the page scrolls)" <|
                \_ ->
                    outcome Shortcut.init Shortcut.init (plain " " 1000)
                        |> Expect.equal { prevented = False, fired = Nothing }
            , test "a space that ends a sequence is prevented while the view has g under way" <|
                \_ ->
                    let
                        afterG =
                            stateAfter [ plain "g" 1000 ]
                    in
                    outcome afterG afterG (plain " " 1010)
                        |> Expect.equal { prevented = True, fired = Just ShowAll }
            , test "the held last key of a sequence that just fired is prevented and fires nothing" <|
                \_ ->
                    let
                        fired =
                            stateAfter [ withCtrl "j" 1000, withCtrl "s" 1010 ]
                    in
                    outcome fired fired (withCtrl "s" 1040 |> (\k -> { k | repeat = True }))
                        |> Expect.equal { prevented = True, fired = Nothing }
            , test "Ctrl+K is prevented and fires, whatever the view" <|
                \_ ->
                    outcome Shortcut.init Shortcut.init (withCtrl "k" 1000)
                        |> Expect.equal { prevented = True, fired = Just OpenPalette }
            ]
        , describe "what sends a message"
            [ test "with sequences in the list, another key outside a field is sent (to end a sequence) but keeps its action" <|
                \_ ->
                    heard Shortcut.init (plain "q" 1000)
                        |> (\result -> { sent = result.msg /= Nothing, prevented = result.prevented })
                        |> Expect.equal { sent = True, prevented = False }
            , test "without sequences in the list, a key that is in no shortcut sends no message" <|
                \_ ->
                    Html.div [ Shortcut.listen ShortcutMsg [ Shortcut.shortcut (Shortcut.char 'n') "Orders" "New" GoHome ] Shortcut.init ] []
                        |> Query.fromHtml
                        |> Event.simulate (keydown (plain "q" 1000))
                        |> Event.toResult
                        |> Result.toMaybe
                        |> Expect.equal Nothing
            , test "a plain later step typed in a field sends no message (it is text)" <|
                \_ ->
                    (heard Shortcut.init (plain "h" 1000 |> inField)).msg
                        |> Expect.equal Nothing
            , test "a held key that is no shortcut sends no message" <|
                \_ ->
                    (heard Shortcut.init (plain "q" 1000 |> (\k -> { k | repeat = True }))).msg
                        |> Expect.equal Nothing
            , test "a plain later step inside a dialog keeps its action and fires nothing, also with g under way" <|
                \_ ->
                    let
                        afterG =
                            stateAfter [ plain "g" 1000 ]
                    in
                    outcome Shortcut.init afterG (plain "h" 1010 |> (\k -> { k | inDialog = True }))
                        |> Expect.equal { prevented = False, fired = Nothing }
            ]
        ]
