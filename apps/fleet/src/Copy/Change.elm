module Copy.Change exposing (bulkAction, dateWord, value)

{-| The values the audit log stores of a changed field, in the reader's language. The server writes
its own codes: a role, a status, yes and no, a date as 2026-12-17. A value without a word, such as a
name or a number, is shown as stored.
-}

import Copy exposing (pick)
import Copy.CloseOut as CloseOut
import Copy.Customers as Customers
import Copy.Drivers as Drivers
import Copy.Exceptions as Exceptions
import Copy.OrderForm as OrderForm
import Copy.Problem as Problem
import Copy.Routes as Routes
import Copy.Settings as Settings
import Copy.Vehicles as Vehicles
import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale exposing (Locale)


{-| `value locale field stored`, with the field as the server names it.
-}
value : Locale -> String -> String -> String
value locale field stored =
    case field of
        "role" ->
            Copy.role locale stored

        "status" ->
            firstWord [ Routes.statusName, Routes.stopStatus, Copy.status ] locale stored

        "priority" ->
            Copy.priority locale stored

        "service" ->
            if stored == "" then
                ""

            else
                OrderForm.serviceName locale stored

        "language" ->
            case stored of
                "nb" ->
                    "Norsk"

                "en" ->
                    pick locale "Engelsk" "English"

                _ ->
                    stored

        "locale" ->
            case stored of
                "nb" ->
                    "Norsk"

                "en" ->
                    "English"

                _ ->
                    stored

        "mode" ->
            case stored of
                "light" ->
                    Copy.light locale

                "dark" ->
                    Copy.dark locale

                _ ->
                    Settings.word locale stored

        "density" ->
            case stored of
                "compact" ->
                    Copy.compact locale

                "normal" ->
                    Copy.normal locale

                "comfortable" ->
                    Copy.comfortable locale

                _ ->
                    stored

        "segment" ->
            Customers.segmentName locale stored

        "serviceClass" ->
            Customers.word locale stored

        "resolution" ->
            Exceptions.resolutionName locale stored

        "kind" ->
            firstWord [ Vehicles.kindName, Problem.word ] locale stored

        "licence" ->
            Drivers.licenceName locale stored

        "minLicence" ->
            Drivers.licenceName locale stored

        "action" ->
            bulkAction locale stored

        "value" ->
            firstWord [ Copy.priority, dateWord ] locale stored

        "severity" ->
            case stored of
                "minor" ->
                    CloseOut.word locale "minorShort"

                "unsafe" ->
                    CloseOut.word locale "unsafeShort"

                _ ->
                    stored

        _ ->
            case stored of
                "yes" ->
                    pick locale "ja" "yes"

                "no" ->
                    pick locale "nei" "no"

                "true" ->
                    pick locale "ja" "yes"

                "false" ->
                    pick locale "nei" "no"

                _ ->
                    if List.member field [ "cooled", "needsTailLift", "podRequired" ] then
                        flag locale stored

                    else
                        dateWord locale stored


{-| What a bulk change of orders did.
-}
bulkAction : Locale -> String -> String
bulkAction locale stored =
    case stored of
        "setDueOn" ->
            pick locale "ny leveringsdato" "new due date"

        "setPriority" ->
            pick locale "ny prioritet" "new priority"

        "hold" ->
            pick locale "satt på vent" "put on hold"

        "cancel" ->
            pick locale "avlyst" "cancelled"

        _ ->
            stored


{-| An edited order stores its flags as the database holds them.
-}
flag : Locale -> String -> String
flag locale stored =
    case stored of
        "1" ->
            pick locale "ja" "yes"

        "0" ->
            pick locale "nei" "no"

        _ ->
            stored


firstWord : List (Locale -> String -> String) -> Locale -> String -> String
firstWord lists locale stored =
    List.map (\words -> words locale stored) lists
        |> List.filter ((/=) stored)
        |> List.head
        |> Maybe.withDefault stored


{-| A day as the server stores it (2026-12-17, also with a comma after it) becomes the reader's date;
any other word stays.
-}
dateWord : Locale -> String -> String
dateWord locale word =
    let
        rest =
            String.dropLeft 10 word
    in
    case ( Date.fromIso (String.left 10 word), List.member rest [ "", ",", ".", ":" ] ) of
        ( Just day, True ) ->
            Format.date locale day ++ rest

        _ ->
            word
