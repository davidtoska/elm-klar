module Copy.Failure exposing (inForm, lines, message, withDetails)

{-| What a page says about a request that failed. The server writes its refusals in the reader's language;
a request without a readable answer has Klar's own sentence, in both.
-}

import Copy exposing (pick)
import Dict exposing (Dict)
import Json.Decode as D
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote


message : Locale -> Remote.Problem -> String
message l problem =
    Remote.detail l problem |> Maybe.withDefault (Remote.title l problem)


{-| The sentence with the lines of a bulk refusal after it, one for each issue that was refused.
-}
withDetails : Locale -> Remote.Problem -> String
withDetails l problem =
    String.join " " (message l problem :: lines problem)


lines : Remote.Problem -> List String
lines problem =
    Remote.extension "failures" (D.list line) problem |> Maybe.withDefault []


line : D.Decoder String
line =
    D.map2 (\key fields -> key ++ ": " ++ String.join " " (Dict.values fields))
        (D.field "key" D.string)
        (D.field "fields" (D.dict D.string))


{-| Under a form that keeps what was typed.
-}
inForm : Locale -> Remote.Problem -> String
inForm l problem =
    if Remote.kind problem == Remote.network || Remote.kind problem == Remote.timeout then
        message l problem ++ " " ++ pick l "Your changes are still here; try again." "Endringene dine er fortsatt her; prøv igjen."

    else
        message l problem
