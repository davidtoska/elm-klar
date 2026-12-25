module LabelsTest exposing (suite)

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
        ]
