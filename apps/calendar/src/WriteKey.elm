module WriteKey exposing (State, confirm, for, init, start)

{-| The `Idempotency-Key` of a create (POST). The same request sent again (Save
after a lost reply) gets the key it had, so the server replays its first answer
instead of creating twice; a changed request gets a new key. A key is the page's
start time and a counter, so another tab does not collide with it.
-}

import Json.Encode as Encode


type alias State =
    { started : Int
    , writes : Int
    , open : Maybe { request : String, key : String }
    }


init : State
init =
    { started = 0, writes = 0, open = Nothing }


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
            String.fromInt state.started ++ "-" ++ String.fromInt (state.writes + 1)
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
