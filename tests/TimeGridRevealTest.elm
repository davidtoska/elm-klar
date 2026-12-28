module TimeGridRevealTest exposing (suite)

{-| `TimeGrid.reveal` before the grid is drawn: which of several reveals goes on waiting
(`Core.updateReveal`). That it scrolls to the hour, clear of the header, is seen in a
browser (scripts/timegrid-browser.test.mjs).
-}

import Expect
import Klar.TimeGrid.Core as Core exposing (Msg(..), RevealMsg(..), State(..))
import Test exposing (Test, describe, test)


waiting : Int -> Int -> Core.Reveal
waiting asked tries =
    { row = 480, asked = asked, tries = tries, top = 0 }


{-| The time of the newest reveal the state knows of, after these messages.
-}
after : List RevealMsg -> Int
after messages =
    List.foldl (\m state -> Core.update (RevealMsg m) state |> Tuple.first) (Core.init "grid") messages
        |> (\(State model) -> model.revealed)


{-| Does this message, after those, leave the reveal waiting (a command to go on)?
-}
goesOn : List RevealMsg -> RevealMsg -> Bool
goesOn messages last =
    List.foldl (\m state -> Core.update (RevealMsg m) state |> Tuple.first) (Core.init "grid") messages
        |> Core.update (RevealMsg last)
        |> (\( _, cmd ) -> cmd /= Cmd.none)


suite : Test
suite =
    describe "TimeGrid.reveal before the grid is drawn"
        [ test "a reveal whose hour is not on the page waits and tries again" <|
            \_ ->
                Expect.equal [ True, True ]
                    [ goesOn [] (RevealWaiting (waiting 1000 1))
                    , goesOn [ RevealWaiting (waiting 1000 1) ] (RevealAgain (waiting 1000 2))
                    ]
        , test "a newer reveal, waiting or done, ends an older one" <|
            \_ ->
                Expect.equal [ False, False, False ]
                    [ goesOn [ RevealWaiting (waiting 1000 1), RevealWaiting (waiting 2000 1) ] (RevealAgain (waiting 1000 2))
                    , goesOn [ RevealWaiting (waiting 1000 1), RevealDone 2000 ] (RevealAgain (waiting 1000 2))
                    , goesOn [ RevealDone 2000 ] (RevealWaiting (waiting 1000 1))
                    ]
        , test "an older reveal does not end a newer one" <|
            \_ ->
                Expect.equal ( 2000, True )
                    ( after [ RevealWaiting (waiting 2000 1), RevealDone 1000 ]
                    , goesOn [ RevealWaiting (waiting 2000 1), RevealDone 1000 ] (RevealAgain (waiting 2000 2))
                    )
        , test "a place that an older reveal measured does not scroll the grid any more" <|
            \_ ->
                Expect.equal [ False, True, True ]
                    [ goesOn [ RevealAsked (waiting 1000 1), RevealAsked (waiting 2000 1) ] (RevealFound 1000 { x = 0, y = 0 })
                    , goesOn [ RevealAsked (waiting 1000 1), RevealAsked (waiting 2000 1) ] (RevealFound 2000 { x = 0, y = 336 })
                    , goesOn [ RevealAsked (waiting 1000 1) ] (RevealFound 1000 { x = 0, y = 336 })
                    ]
        , test "it gives up after a hundred tries" <|
            \_ -> goesOn [] (RevealWaiting (waiting 1000 100)) |> Expect.equal False
        ]
