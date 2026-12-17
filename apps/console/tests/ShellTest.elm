module ShellTest exposing (suite)

import Api.Search as Search
import Copy
import Copy.Shell as Texts
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


hit : String -> Search.Hit
hit kind =
    { kind = kind, id = 5, tenantId = 3, label = "Ola", description = "ola@nordlys.example", exact = True }


suite : Test
suite =
    describe "Shell services"
        [ test "an organisation hit opens the organisation" <|
            \_ -> Search.hitHref (hit "tenant") |> Expect.equal "/tenants/5"
        , test "a member hit opens the member inside its organisation" <|
            \_ -> Search.hitHref (hit "member") |> Expect.equal "/tenants/3/members/5"
        , test "a notification kind is written in both languages" <|
            \_ ->
                Expect.equal
                    ( Texts.notificationTitle Locale.en "impersonationStarted" ""
                    , Texts.notificationTitle Locale.nb "impersonationStarted" ""
                    )
                    ( "Support accessed your organisation", "Support har åpnet organisasjonen din" )
        , test "an unknown kind still shows something" <|
            \_ -> Texts.notificationTitle Locale.en "somethingNew" "" |> Expect.equal "somethingNew"
        , test "quota reached is a known kind" <|
            \_ -> Texts.notificationBody Locale.en "quotaReached" "" "80" "API calls" |> Expect.equal "API calls reached 80 percent of the plan."
        , test "system tenant roles read in Norwegian, a custom role stays as the tenant wrote it" <|
            \_ ->
                List.map (Copy.tenantRoleName Locale.nb) [ "Owner", "Admin", "Developer", "Billing", "Member", "Integrations" ]
                    |> Expect.equal [ "Eier", "Administrator", "Utvikler", "Fakturering", "Medlem", "Integrations" ]
        , test "system tenant roles keep their English names in English" <|
            \_ -> Copy.tenantRoleName Locale.en "Owner" |> Expect.equal "Owner"
        ]
