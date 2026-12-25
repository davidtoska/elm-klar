module Copy.Count exposing (issues, points, pointsWord)

{-| A number of issues and of points with the right word: "1 issue", "2 issues", "1 point".
-}

import Copy
import Klar.Format as Format
import Klar.Locale exposing (Locale)


issues : Locale -> Int -> String
issues l n =
    String.fromInt n ++ " " ++ Format.plural l n { one = Copy.pick l "issue" "sak", other = Copy.pick l "issues" "saker" }


points : Locale -> Int -> String
points l n =
    String.fromInt n ++ " " ++ pointsWord l n


pointsWord : Locale -> Int -> String
pointsWord l n =
    Format.plural l n { one = Copy.pick l "point" "poeng", other = Copy.pick l "points" "poeng" }
