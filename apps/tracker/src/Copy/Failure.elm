module Copy.Failure exposing (inForm, message, withDetails)

{-| What a page says about a request that failed. The server writes its refusals in the reader's language;
the client's own sentences, for a request that got no readable answer, are here in both.
-}

import Api exposing (Failure)
import Copy exposing (pick)
import Klar.Locale exposing (Locale)


message : Locale -> Failure -> String
message l failure =
    if Api.isAnswered failure then
        failure.message

    else
        case failure.code of
            "network" ->
                pick l "The connection was interrupted." "Forbindelsen ble brutt."

            "timeout" ->
                pick l "The reply took too long." "Svaret tok for lang tid."

            "url" ->
                pick l "The request address was invalid." "Adressen i forespørselen var ugyldig."

            "decode" ->
                pick l "The reply could not be read." "Svaret kunne ikke leses."

            _ ->
                pick l "The server could not complete this request." "Serveren klarte ikke å fullføre forespørselen."


{-| The sentence with the lines of a bulk refusal after it.
-}
withDetails : Locale -> Failure -> String
withDetails l failure =
    String.join " " (message l failure :: failure.details)


{-| Under a form that keeps what was typed.
-}
inForm : Locale -> Failure -> String
inForm l failure =
    if failure.code == "network" || failure.code == "timeout" then
        message l failure ++ " " ++ pick l "Your changes are still here; try again." "Endringene dine er fortsatt her; prøv igjen."

    else
        message l failure
