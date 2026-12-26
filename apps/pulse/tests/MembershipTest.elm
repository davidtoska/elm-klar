module MembershipTest exposing (suite)

import Copy.Membership as Copy
import Expect
import Klar.Locale as Locale
import Membership
import Test exposing (Test, describe, test)


person : Int -> String -> Bool -> { userId : Int, name : String, isLead : Bool }
person id name isLead =
    { userId = id, name = name, isLead = isLead }


suite : Test
suite =
    describe "Membership (pulse-g2-1)"
        [ test "my moves are done again on the members the team has now" <|
            \_ ->
                -- 1 stays, I take 2 out and put 5 in; they take 3 out and put 4 in
                Membership.merge { base = [ person 1 "A" False, person 2 "B" False, person 3 "C" False ], now = [ person 1 "A" False, person 2 "B" True, person 4 "D" False ] } [ 1, 3, 5 ]
                    |> Expect.equal [ 1, 4, 5 ]
        , test "both did the same: the person is there once, or gone" <|
            \_ ->
                Membership.merge { base = [ person 1 "A" False, person 2 "B" False ], now = [ person 1 "A" False, person 3 "C" False ] } [ 1, 3 ]
                    |> Expect.equal [ 1, 3 ]
        , test "what they did is told, in both languages" <|
            \_ ->
                let
                    change =
                        Membership.change [ person 1 "Ada" False, person 2 "Bo" True, person 3 "Cy" False ] [ person 1 "Ada" True, person 2 "Bo" False, person 4 "Di" True ]
                in
                ( Copy.changed Locale.en True change, Copy.changed Locale.nb False change )
                    |> Expect.equal
                        ( "Added: Di (lead). Removed: Cy. Now lead: Ada. No longer lead: Bo. Your own moves are still in the lists below, together with theirs. Save again to keep both."
                        , "Lagt til: Di (leder). Fjernet: Cy. Nå leder: Ada. Ikke lenger leder: Bo. Teamet har allerede medlemmene du valgte, så det er ikke noe igjen å lagre."
                        )
        ]
