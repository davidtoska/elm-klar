module Copy.Fees exposing (ages, feeKind, kind, method, overdue, per, status, tone)

{-| The words of the fees (S30): a value the server stores becomes a text in the reader's language.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Theme as Theme


say : Locale -> String -> String -> String
say locale nb en =
    Locale.pick locale { nb = nb, en = en }


status : Locale -> String -> String
status locale value =
    case value of
        "draft" ->
            say locale "Kladd" "Draft"

        "issued" ->
            say locale "Utstedt" "Issued"

        "partly_paid" ->
            say locale "Delvis betalt" "Partly paid"

        "paid" ->
            say locale "Betalt" "Paid"

        "credited" ->
            say locale "Kreditert" "Credited"

        "void" ->
            say locale "Annullert" "Void"

        _ ->
            value


overdue : Locale -> String
overdue locale =
    say locale "Forfalt" "Overdue"


{-| The tone of an invoice's badge; an overdue one is a warning whatever its status.
-}
tone : { a | status : String, overdue : Bool } -> Theme.Tone
tone invoice =
    if invoice.overdue then
        Theme.Danger

    else
        case invoice.status of
            "paid" ->
                Theme.Success

            "partly_paid" ->
                Theme.Warning

            "issued" ->
                Theme.Info

            _ ->
                Theme.Neutral


kind : Locale -> String -> String
kind locale value =
    case value of
        "tuition" ->
            say locale "Skolepenger" "Tuition"

        "deposit" ->
            say locale "Depositum" "Deposit"

        "credit" ->
            say locale "Kreditnota" "Credit note"

        _ ->
            say locale "Annet" "Other"


feeKind : Locale -> String -> String
feeKind locale value =
    case value of
        "activity" ->
            say locale "Aktiviteter" "Activities"

        "materials" ->
            say locale "Materiell" "Materials"

        _ ->
            kind locale value


per : Locale -> String -> String
per locale value =
    case value of
        "term" ->
            say locale "Per termin" "Per term"

        "year" ->
            say locale "Per år" "Per year"

        _ ->
            say locale "Én gang" "Once"


method : Locale -> String -> String
method locale value =
    case value of
        "bank" ->
            say locale "Bank" "Bank"

        "card" ->
            say locale "Kort" "Card"

        _ ->
            say locale "Kontant" "Cash"


{-| The columns of the fee report: how late an open amount is.
-}
ages : Locale -> List String
ages locale =
    [ say locale "Ikke forfalt" "Not due"
    , say locale "1-30 dager" "1-30 days"
    , say locale "31-60 dager" "31-60 days"
    , say locale "61-90 dager" "61-90 days"
    , say locale "Over 90 dager" "Over 90 days"
    ]
