module Copy.FlagWords exposing (appliesTo, everyTenant, everyoneElse, gets, name, onOff, ruleField, ruleOrder, state, whenOff)

{-| The words of a comparison of two states of a flag environment, in Norwegian and English.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


state : Locale -> String
state locale =
    pick locale "Flagget" "The flag"


onOff : Locale -> Bool -> String
onOff locale on =
    if on then
        pick locale "Slått på" "Switched on"

    else
        pick locale "Slått av" "Switched off"


whenOff : Locale -> String
whenOff locale =
    pick locale "Når flagget er av, får alle" "When the flag is off, everyone gets"


everyoneElse : Locale -> String
everyoneElse locale =
    pick locale "Alle andre får" "Everyone else gets"


{-| "Rule 1, gets".
-}
ruleField : Locale -> Int -> String -> String
ruleField locale number what =
    pick locale "Regel " "Rule " ++ String.fromInt number ++ ", " ++ what


name : Locale -> String
name locale =
    pick locale "navn" "name"


appliesTo : Locale -> String
appliesTo locale =
    pick locale "gjelder" "applies to"


everyTenant : Locale -> String
everyTenant locale =
    pick locale "Alle kunder" "Every tenant"


gets : Locale -> String
gets locale =
    pick locale "gir" "gives"


ruleOrder : Locale -> String
ruleOrder locale =
    pick locale "Rekkefølgen på reglene" "Order of the rules"
