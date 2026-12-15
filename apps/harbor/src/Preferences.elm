module Preferences exposing (Saved, apply, decoder, encode, toggleDensity, toggleLocale)

{-| The person's language and density, as the server stores them under
`P/preferences`.
-}

import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type alias Saved =
    { locale : String, density : String }


decoder : D.Decoder Saved
decoder =
    D.map2 Saved (D.field "locale" D.string) (D.field "density" D.string)


encode : Settings -> E.Value
encode settings =
    E.object
        [ ( "locale", E.string (Locale.toCode (Settings.locale settings)) )
        , ( "density"
          , E.string
                (if Settings.density settings == Theme.Compact then
                    "compact"

                 else
                    "comfortable"
                )
          )
        ]


apply : Saved -> Settings -> Settings
apply saved settings =
    settings
        |> Settings.withLocale (Locale.fromCode saved.locale |> Maybe.withDefault Locale.en)
        |> Settings.withDensity
            (if saved.density == "compact" then
                Theme.Compact

             else
                Theme.Comfortable
            )


toggleLocale : Settings -> Settings
toggleLocale settings =
    Settings.withLocale
        (if Locale.toCode (Settings.locale settings) == "en" then
            Locale.nb

         else
            Locale.en
        )
        settings


toggleDensity : Settings -> Settings
toggleDensity settings =
    Settings.withDensity
        (if Settings.density settings == Theme.Compact then
            Theme.Comfortable

         else
            Theme.Compact
        )
        settings
