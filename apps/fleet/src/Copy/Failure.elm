module Copy.Failure exposing (text)

{-| What to say about a failure: the server's own message, which already is in the person's
language, or Klar's words for the kind when there was no answer to read.
-}

import Klar.Locale exposing (Locale)
import Klar.Remote as Remote


text : Locale -> Remote.Problem -> String
text locale problem =
    Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem)
