module Page.Gallery.DataDisplay.Pretend exposing (down, later, old, refreshing, respond)

{-| A pretend backend for the examples of the data display page: it answers after
a moment, or fails when it is asked to.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Problem, Remote)
import Process
import Task
import Time


{-| Answers after a moment with `answer`, or with a server problem when `failing`
is set. Map the command into a message with `Cmd.map`.
-}
respond : Bool -> a -> Cmd (Result Problem a)
respond failing answer =
    Process.sleep 900
        |> Task.map
            (\_ ->
                if failing then
                    Err (Remote.problem Remote.server)

                else
                    Ok answer
            )
        |> Task.perform identity


{-| Sends the message after a moment.
-}
later : msg -> Cmd msg
later msg =
    Process.sleep 900 |> Task.perform (\_ -> msg)


{-| What an example shows whose backend is down on purpose: the failure, or the
loading state for a moment after "Try again", and then the failure again.
-}
down : Locale -> Bool -> Remote a
down locale retrying =
    if retrying then
        Remote.Loading

    else
        Remote.Failed (Remote.problem Remote.network)


{-| Data that is on the screen while a new copy is on its way (`Remote.refresh`).
-}
refreshing : a -> Remote a
refreshing answer =
    Remote.refresh (Remote.refreshWith Remote.Loading (Ok answer) earlier)


{-| Old data: the last refresh failed, so the data stays with the time it was
loaded and "Try again". While retrying it is refreshing, and the failure comes
back when the retry ends.
-}
old : Bool -> a -> Remote a
old retrying answer =
    let
        kept =
            Remote.refreshWith Remote.Loading (Ok answer) earlier

        stale =
            Remote.refreshWith kept (Err (Remote.problem Remote.network)) failedAt
    in
    if retrying then
        Remote.refresh stale

    else
        stale


earlier : Time.Posix
earlier =
    Time.millisToPosix 1760000000000


failedAt : Time.Posix
failedAt =
    Time.millisToPosix 1760000600000
