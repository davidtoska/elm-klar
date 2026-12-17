module Ui.Review exposing (competencyLabel, formStatus, formTone, kindLabel, phaseLabel, phaseTone)

{-| The words of the review screens: phases, form states, forms and competencies.
-}

import Context exposing (Context)
import Klar.Theme as Theme
import Ui


phaseLabel : Context -> String -> String
phaseLabel ctx phase =
    case phase of
        "draft" ->
            Ui.pick ctx "Utkast" "Draft"

        "self" ->
            Ui.pick ctx "Egenvurdering" "Self review"

        "manager" ->
            Ui.pick ctx "Ledervurdering" "Manager review"

        "calibration" ->
            Ui.pick ctx "Kalibrering" "Calibration"

        "shared" ->
            Ui.pick ctx "Delt" "Shared"

        "closed" ->
            Ui.pick ctx "Lukket" "Closed"

        other ->
            other


phaseTone : String -> Theme.Tone
phaseTone phase =
    case phase of
        "draft" ->
            Theme.Neutral

        "closed" ->
            Theme.Success

        "shared" ->
            Theme.Success

        _ ->
            Theme.Info


formStatus : Context -> String -> String
formStatus ctx status =
    case status of
        "not_started" ->
            Ui.pick ctx "Ikke startet" "Not started"

        "draft" ->
            Ui.pick ctx "Utkast" "Draft"

        "submitted" ->
            Ui.pick ctx "Levert" "Submitted"

        "" ->
            "-"

        other ->
            other


formTone : String -> Theme.Tone
formTone status =
    case status of
        "submitted" ->
            Theme.Success

        "draft" ->
            Theme.Warning

        _ ->
            Theme.Neutral


kindLabel : Context -> String -> String
kindLabel ctx kind =
    if kind == "manager" then
        Ui.pick ctx "Lederens vurdering" "Manager's review"

    else
        Ui.pick ctx "Egenvurdering" "Self review"


competencyLabel : Context -> String -> String
competencyLabel ctx name =
    case name of
        "delivery" ->
            Ui.pick ctx "Levering" "Delivery"

        "collaboration" ->
            Ui.pick ctx "Samarbeid" "Collaboration"

        "craft" ->
            Ui.pick ctx "Håndverk" "Craft"

        "ownership" ->
            Ui.pick ctx "Eierskap" "Ownership"

        "leadership" ->
            Ui.pick ctx "Lederskap" "Leadership"

        other ->
            other
