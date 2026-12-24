module CountTest exposing (suite)

import Copy.Count exposing (counted)
import Copy.Invitations as Invitations
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "a count and its noun"
        [ test "one" <| \_ -> Expect.equal "1 day" (counted Locale.en 1 "day" "days")
        , test "none and several" <| \_ -> Expect.equal [ "0 dager", "2 dager" ] (List.map (\n -> counted Locale.nb n "dag" "dager") [ 0, 2 ])
        , test "one invitation, in both languages" <|
            \_ ->
                Expect.equal [ "1 invitation was created.", "1 invitasjon er opprettet." ]
                    [ Invitations.invitedOk Locale.en 1, Invitations.invitedOk Locale.nb 1 ]
        ]
