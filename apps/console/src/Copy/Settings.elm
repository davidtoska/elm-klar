module Copy.Settings exposing
    ( appearanceIntro
    , appearanceLocked
    , colCreated
    , colDevice
    , colIp
    , colLastSeen
    , colSession
    , currentSession
    , density
    , densityName
    , language
    , languageName
    , mode
    , modeName
    , nameLabel
    , previewText
    , previewTitle
    , profileIntro
    , revoke
    , revokeFailed
    , revoked
    , save
    , saved
    , sessionsLabel
    , sessionsTitle
    , theme
    , zone
    , zoneName
    )

{-| The texts of the Profile and Appearance pages.
-}

import Klar.Locale as Locale exposing (Locale)


profileIntro : Locale -> String
profileIntro locale =
    Locale.pick locale { nb = "Navnet ditt og øktene dine.", en = "Your name and your sessions." }


nameLabel : Locale -> String
nameLabel locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


save : Locale -> String
save locale =
    Locale.pick locale { nb = "Lagre", en = "Save" }


saved : Locale -> String
saved locale =
    Locale.pick locale { nb = "Lagret.", en = "Saved." }


sessionsTitle : Locale -> String
sessionsTitle locale =
    Locale.pick locale { nb = "Øktene dine", en = "Your sessions" }


sessionsLabel : Locale -> String
sessionsLabel locale =
    Locale.pick locale { nb = "Aktive økter", en = "Active sessions" }


colSession : Locale -> String
colSession locale =
    Locale.pick locale { nb = "Økt", en = "Session" }


colDevice : Locale -> String
colDevice locale =
    Locale.pick locale { nb = "Enhet", en = "Device" }


colIp : Locale -> String
colIp locale =
    Locale.pick locale { nb = "IP-adresse", en = "IP address" }


colCreated : Locale -> String
colCreated locale =
    Locale.pick locale { nb = "Startet", en = "Started" }


colLastSeen : Locale -> String
colLastSeen locale =
    Locale.pick locale { nb = "Sist brukt", en = "Last used" }


currentSession : Locale -> String
currentSession locale =
    Locale.pick locale { nb = "Denne økten", en = "This session" }


revoke : Locale -> String
revoke locale =
    Locale.pick locale { nb = "Avslutt", en = "End" }


revoked : Locale -> String
revoked locale =
    Locale.pick locale { nb = "Økten er avsluttet.", en = "The session was ended." }


revokeFailed : Locale -> String
revokeFailed locale =
    Locale.pick locale { nb = "Økten kunne ikke avsluttes.", en = "The session could not be ended." }



-- APPEARANCE


appearanceIntro : Locale -> String
appearanceIntro locale =
    Locale.pick locale
        { nb = "Språk, lys eller mørk, tetthet, tema og tidssone. Valget følger deg."
        , en = "Language, light or dark, density, theme and time zone. The choice follows you."
        }


appearanceLocked : Locale -> String
appearanceLocked locale =
    Locale.pick locale
        { nb = "Dette kan du endre når du har avsluttet visningen."
        , en = "You can change these when you have stopped viewing."
        }


language : Locale -> String
language locale =
    Locale.pick locale { nb = "Språk", en = "Language" }


languageName : Locale -> String -> String
languageName _ code =
    case code of
        "nb" ->
            "Norsk bokmål"

        _ ->
            "English"


mode : Locale -> String
mode locale =
    Locale.pick locale { nb = "Visning", en = "Mode" }


modeName : Locale -> String -> String
modeName locale key =
    case key of
        "light" ->
            Locale.pick locale { nb = "Lys", en = "Light" }

        "dark" ->
            Locale.pick locale { nb = "Mørk", en = "Dark" }

        _ ->
            Locale.pick locale { nb = "Som systemet", en = "System" }


density : Locale -> String
density locale =
    Locale.pick locale { nb = "Tetthet", en = "Density" }


densityName : Locale -> String -> String
densityName locale key =
    case key of
        "compact" ->
            Locale.pick locale { nb = "Kompakt", en = "Compact" }

        "comfortable" ->
            Locale.pick locale { nb = "Romslig", en = "Comfortable" }

        _ ->
            Locale.pick locale { nb = "Normal", en = "Normal" }


theme : Locale -> String
theme locale =
    Locale.pick locale { nb = "Tema", en = "Theme" }


zone : Locale -> String
zone locale =
    Locale.pick locale { nb = "Tidssone", en = "Time zone" }


zoneName : Locale -> String -> String
zoneName locale key =
    case key of
        "utc" ->
            Locale.pick locale { nb = "Alltid UTC", en = "Always UTC" }

        _ ->
            Locale.pick locale { nb = "Nettleserens tidssone", en = "The browser's time zone" }


previewTitle : Locale -> String
previewTitle locale =
    Locale.pick locale { nb = "Forhåndsvisning", en = "Preview" }


previewText : Locale -> String
previewText locale =
    Locale.pick locale
        { nb = "Slik ser et varsel ut med valgene dine."
        , en = "This is how an alert looks with your choices."
        }
