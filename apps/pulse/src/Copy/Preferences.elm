module Copy.Preferences exposing (all, comfortable, compact, dark, density, english, language, light, mode, normal, norwegian, system)

{-| The settings and their choices, as the settings page says them. The audit log uses the same words.
-}

import Klar.Locale as Locale exposing (Locale)


pick : String -> String -> Locale -> String
pick en nb l =
    Locale.pick l { en = en, nb = nb }


{-| The settings by the codes the server stores.
-}
all : List { code : String, label : Locale -> String, choices : List ( String, Locale -> String ) }
all =
    [ { code = "locale", label = language, choices = [ ( "en", english ), ( "nb", norwegian ) ] }
    , { code = "mode", label = mode, choices = [ ( "light", light ), ( "dark", dark ), ( "system", system ) ] }
    , { code = "density", label = density, choices = [ ( "compact", compact ), ( "normal", normal ), ( "comfortable", comfortable ) ] }
    ]


language : Locale -> String
language =
    pick "Language" "Språk"


english : Locale -> String
english =
    pick "English" "English"


norwegian : Locale -> String
norwegian =
    pick "Norsk" "Norsk"


mode : Locale -> String
mode =
    pick "Light or dark" "Lyst eller mørkt"


light : Locale -> String
light =
    pick "Light" "Lyst"


dark : Locale -> String
dark =
    pick "Dark" "Mørkt"


system : Locale -> String
system =
    pick "As the system" "Som systemet"


density : Locale -> String
density =
    pick "Density" "Tetthet"


compact : Locale -> String
compact =
    pick "Compact" "Kompakt"


normal : Locale -> String
normal =
    pick "Normal" "Normal"


comfortable : Locale -> String
comfortable =
    pick "Comfortable" "Luftig"
