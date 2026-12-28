module LiveTest exposing (suite)

import Expect
import Klar.Live as Live
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


suite : Test
suite =
    describe "Klar.Live"
        [ test "init starts running, visible, at cursor 0" <|
            \_ ->
                let
                    state =
                        Live.init 500
                in
                Expect.all
                    [ \_ -> Expect.equal True (Live.isRunning state)
                    , \_ -> Expect.equal False (Live.isPaused state)
                    , \_ -> Expect.equal True (Live.isVisible state)
                    , \_ -> Expect.equal 0 (Live.cursor state)
                    ]
                    ()
        , test "pause, resume, toggle, and setCursor update state cleanly" <|
            \_ ->
                let
                    paused =
                        Live.init 5000 |> Live.setCursor 42 |> Live.pause

                    resumed =
                        Live.resume paused

                    toggled =
                        Live.toggle resumed
                in
                Expect.all
                    [ \_ -> Expect.equal 42 (Live.cursor paused)
                    , \_ -> Expect.equal True (Live.isPaused paused)
                    , \_ -> Expect.equal False (Live.isRunning paused)
                    , \_ -> Expect.equal False (Live.isPaused resumed)
                    , \_ -> Expect.equal True (Live.isRunning resumed)
                    , \_ -> Expect.equal True (Live.isPaused toggled)
                    ]
                    ()
        , test "button shows localized Live/Paused labels and clicking emits Poll when resuming" <|
            \_ ->
                let
                    paused =
                        Live.init 5000 |> Live.setCursor 9 |> Live.pause

                    nbButton =
                        Live.button identity
                            [ Live.id "feed-live"
                            , Live.settings (Settings.withLocale Locale.nb Settings.default)
                            ]
                            paused

                    enRunning =
                        Live.button identity
                            [ Live.settings (Settings.withLocale Locale.en Settings.default) ]
                            (Live.init 5000)

                    clicked =
                        nbButton
                            |> Query.fromHtml
                            |> Event.simulate Event.click
                            |> Event.toResult
                in
                Expect.all
                    [ \_ -> Query.fromHtml nbButton |> Query.has [ S.id "feed-live", S.text "Satt på pause" ]
                    , \_ -> Query.fromHtml enRunning |> Query.has [ S.text "Live" ]
                    , \_ ->
                        case clicked of
                            Err err ->
                                Expect.fail err

                            Ok msg ->
                                let
                                    ( next, event ) =
                                        Live.update msg paused
                                in
                                Expect.all
                                    [ \_ -> Expect.equal (Live.Poll 9) event
                                    , \_ -> Expect.equal True (Live.isRunning next)
                                    ]
                                    ()
                    ]
                    ()
        ]
