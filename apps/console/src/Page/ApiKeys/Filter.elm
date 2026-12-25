module Page.ApiKeys.Filter exposing (matches)

{-| The quick filters over the keys: working, expiring soon, never used and revoked.
-}

import Api.Keys exposing (ApiKey)
import Klar.Settings as Settings exposing (Settings)
import Time


matches : Settings -> String -> ApiKey -> Bool
matches settings pill key =
    case pill of
        "active" ->
            key.status == "active" || key.status == "rotating"

        "soon" ->
            within14Days settings key

        "never" ->
            key.lastUsedAt == Nothing && (key.status == "active" || key.status == "rotating")

        "revoked" ->
            key.status == "revoked"

        _ ->
            True


within14Days : Settings -> ApiKey -> Bool
within14Days settings key =
    case ( Settings.now settings, key.expiresAt ) of
        ( Just now, Just at ) ->
            key.status == "active" && Time.posixToMillis at - Time.posixToMillis now <= 14 * 24 * 3600 * 1000 && Time.posixToMillis at > Time.posixToMillis now

        _ ->
            False
