module LabelsTest exposing (suite)

import Copy.Audit as Audit
import Copy.Labels as Labels
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "labels"
        [ test "a contact stands with the relation, and alone without one" <|
            \_ ->
                [ Labels.contact "Åse Østby" (Labels.relation Locale.en ""), Labels.contact "Åse Østby" " ", Labels.contact "Åse Østby" (Labels.relation Locale.en "Neighbour") ]
                    |> Expect.equal [ "Åse Østby", "Åse Østby", "Åse Østby (Neighbour)" ]
        , test "the drawer of the audit log writes days, amounts and flags in the language" <|
            \_ ->
                [ Audit.fieldLabel Locale.nb "engineering level 3 NOK min"
                , Audit.fieldValue Locale.nb "engineering level 3 NOK min" "60550000"
                , Audit.fieldValue Locale.nb "annualC" "2250"
                , Audit.fieldValue Locale.nb "halfDays" "true"
                , Audit.fieldValue Locale.nb "dueDate" "2026-12-14"
                , Audit.fieldValue Locale.nb "title" "Lead"
                ]
                    |> Expect.equal [ "Utvikling 3, minimum (NOK)", "605\u{00A0}500", "22,5", "Ja", "14.12.2026", "Lead" ]
        ]
