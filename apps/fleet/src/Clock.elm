module Clock exposing (minutes, window)

{-| Times of the local day that the server sends as minutes after midnight (a time window
of an order is `windowFromMin` and `windowToMin`). Dates and instants are the settings' zone
and clock; this module only writes minutes of a day.
-}


{-| 450 is `07:30`.
-}
minutes : Int -> String
minutes total =
    String.padLeft 2 '0' (String.fromInt (total // 60)) ++ ":" ++ String.padLeft 2 '0' (String.fromInt (modBy 60 total))


{-| A window as `07:30 – 09:30`.
-}
window : Int -> Int -> String
window from to =
    minutes from ++ " – " ++ minutes to
