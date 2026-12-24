module Copy.Failure exposing (text)

{-| What to say about a failure: the server's own message, which already is in the person's
language, or our words when there was no answer to read.
-}

import Api exposing (Failure)
import Copy exposing (pick)
import Klar.Locale exposing (Locale)


text : Locale -> Failure -> String
text locale failure =
    case failure.code of
        "timeout" ->
            pick locale "Svaret kom ikke i tide. Prøv igjen." "The reply timed out. Try again."

        "network" ->
            pick locale "Forbindelsen ble brutt. Prøv igjen." "The connection was interrupted. Try again."

        "decode" ->
            pick locale "Svaret fra tjeneren kunne ikke leses." "The server reply could not be read."

        "server" ->
            pick locale "Tjeneren kunne ikke utføre forespørselen." "The server could not complete this request."

        _ ->
            failure.message
