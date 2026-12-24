module Copy.Count exposing (counted)

{-| A number with its noun in the right form: "1 invitation", "2 invitations".
-}

import Klar.Format as Format
import Klar.Locale exposing (Locale)


counted : Locale -> Int -> String -> String -> String
counted locale n one other =
    Format.int locale n ++ " " ++ Format.plural locale n { one = one, other = other }
