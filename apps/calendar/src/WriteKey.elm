module WriteKey exposing (State, confirm, for, init, start)

{-| The `Idempotency-Key` of a create (POST). The same request sent again (Save
after a lost reply) gets the key it had, so the server replays its first answer
instead of creating twice; a changed request gets a new key.

The server keeps a key for good and refuses it for another user or path, so a key
is never sent for two different writes: it is the name of the part of the page
that writes (with its sign-in, for a part started again at each sign-in), the
page's clock reading in milliseconds (so another tab does not collide) and a
counter.

-}

import Json.Encode as Encode


type alias State =
    { name : String
    , started : Int
    , writes : Int
    , open : Maybe { request : String, key : String }
    }


{-| The keys of one part of the page, by its name. Two parts, or one part started
again after a new sign-in, need different names: they may start at the same clock
reading.
-}
init : String -> State
init name =
    { name = name, started = 0, writes = 0, open = Nothing }


{-| Called with the first clock reading; later readings change nothing.
-}
start : Int -> State -> State
start millis state =
    if state.started == 0 then
        { state | started = millis }

    else
        state


{-| The key for a request, named by its path and body.
-}
for : String -> Encode.Value -> State -> ( State, String )
for path body state =
    let
        request =
            path ++ "\n" ++ Encode.encode 0 body

        fresh =
            state.name ++ "-" ++ String.fromInt state.started ++ "-" ++ String.fromInt (state.writes + 1)
    in
    case state.open of
        Just open ->
            if open.request == request then
                ( state, open.key )

            else
                ( { state | writes = state.writes + 1, open = Just { request = request, key = fresh } }, fresh )

        Nothing ->
            ( { state | writes = state.writes + 1, open = Just { request = request, key = fresh } }, fresh )


{-| The create succeeded: its key is not sent again.
-}
confirm : State -> State
confirm state =
    { state | open = Nothing }
