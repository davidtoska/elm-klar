module Hours exposing (Week, clock, week)

{-| The hours of a driver's week as the driver page shows them (plan screen 18): minutes as
hours and minutes, and the planned week against the contract as a percentage with the tone of its
meter. Pure, so a test can hold it.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)
import Klar.Theme as Theme


type alias Week =
    { percent : Int
    , tone : Theme.Tone
    , over : Bool
    }


{-| Minutes as "37 h 30 min" ("37 t 30 min" in Norwegian); whole hours as "37 h"; below an hour as "45 min". A negative
number is 0.
-}
clock : Locale -> Int -> String
clock locale minutes =
    let
        m =
            max 0 minutes

        h =
            m // 60

        rest =
            modBy 60 m

        unit =
            pick locale " t" " h"
    in
    if h == 0 then
        String.fromInt rest ++ " min"

    else if rest == 0 then
        String.fromInt h ++ unit

    else
        String.fromInt h ++ unit ++ " " ++ String.fromInt rest ++ " min"


{-| Planned minutes against a limit (the contract, or the weekly driving limit): the share in
whole percent, rounded, and the tone. Up to 90 percent is fine, up to 100 a warning, above it
over the limit. A limit of 0 is 0 percent (nobody is over a contract that has no hours).
-}
week : Int -> Int -> Week
week limit planned =
    if limit <= 0 then
        { percent = 0, tone = Theme.Success, over = False }

    else
        let
            percent =
                round (toFloat (max 0 planned) * 100 / toFloat limit)
        in
        { percent = percent
        , tone =
            if percent > 100 then
                Theme.Danger

            else if percent > 90 then
                Theme.Warning

            else
                Theme.Success
        , over = percent > 100
        }
