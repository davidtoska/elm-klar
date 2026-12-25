module Ledger.SplitParts exposing (Row, amountText, difference, parseMinor, sumOf, toParts)

{-| The pure part of the split modal: rows typed as text (an amount, an invoice number or an
account code, a VAT code) become the parts a match sends, and the sum of the rows is compared with
the line so the modal can show the difference before anything is sent.
-}

import Api.Reconcile exposing (Part(..))
import Klar.Locale as Locale exposing (Locale)


type alias Row =
    { amount : String
    , target : String
    , vat : String
    }


{-| Minor units as a person types them in a field, without a sign and without spaces between the
thousands: "23260.00", in Norwegian "23260,00". `parseMinor` and the server's search read both.
-}
amountText : Locale -> Int -> String
amountText locale minor =
    String.fromInt (abs minor // 100)
        ++ Locale.pick locale { nb = ",", en = "." }
        ++ String.padLeft 2 '0' (String.fromInt (modBy 100 (abs minor)))


{-| Read "1234", "1234.5", "1 234,50" as minor units (hundredths); anything else is Nothing.
-}
parseMinor : String -> Maybe Int
parseMinor text =
    let
        clean =
            text |> String.filter (\c -> c /= ' ') |> String.replace "," "."
    in
    case String.split "." clean of
        [ whole ] ->
            if allDigits whole && not (String.isEmpty whole) then
                String.toInt whole |> Maybe.map (\w -> w * 100)

            else
                Nothing

        [ whole, frac ] ->
            if allDigits whole && allDigits frac && String.length frac <= 2 && not (String.isEmpty whole && String.isEmpty frac) then
                Maybe.map2 (\w f -> w * 100 + f * (10 ^ (2 - String.length frac)))
                    (String.toInt (orZero whole))
                    (String.toInt (orZero frac))

            else
                Nothing

        _ ->
            Nothing


orZero : String -> String
orZero s =
    if String.isEmpty s then
        "0"

    else
        s


allDigits : String -> Bool
allDigits s =
    String.all Char.isDigit s


{-| What the rows add up to (rows that do not read count as nothing).
-}
sumOf : List Row -> Int
sumOf rows =
    rows |> List.filterMap (.amount >> parseMinor) |> List.sum


{-| The line's amount (its size, without sign) minus what the rows add up to: zero when they fit.
-}
difference : Int -> List Row -> Int
difference lineMinor rows =
    abs lineMinor - sumOf rows


{-| The parts for a line; a row has to have a readable amount and a target. A target of four
digits is an account code, anything else an invoice number. The parts carry the sign of the line.
-}
toParts : Int -> List Row -> Result String (List Part)
toParts lineMinor rows =
    let
        sign =
            if lineMinor < 0 then
                -1

            else
                1

        one row =
            case ( parseMinor row.amount, String.trim row.target ) of
                ( Nothing, _ ) ->
                    Err row.amount

                ( _, "" ) ->
                    Err row.target

                ( Just amount, target ) ->
                    if String.length target == 4 && allDigits target then
                        Ok (ToAccount { code = target, vat = String.trim row.vat, memo = "", rule = 0 } (sign * amount))

                    else
                        Ok (ToInvoice target (sign * amount))
    in
    rows
        |> List.map one
        |> List.foldr (Result.map2 (::)) (Ok [])
        |> Result.mapError (\_ -> "row")
