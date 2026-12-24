module FormsTest exposing (suite)

import Expect
import Klar.Date as Date
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Page.ApiKeyNew as ApiKeyNew
import Page.Sso as Sso
import Page.TenantEdit as TenantEdit
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "forms"
        [ describe "tenant"
            [ test "a record survives the form" <|
                \_ ->
                    Check.roundTrip (TenantEdit.tenantForm Locale.default) (TenantEdit.fillValues Locale.default) tenant
                        |> Expect.equal (Ok tenant)
            , test "every field that can be hidden can be empty" <|
                \_ -> Check.failingWhenHidden (TenantEdit.tenantForm Locale.default) |> Expect.equal []
            ]
        , describe "api key"
            [ test "a record survives the form, in both languages" <|
                \_ ->
                    [ Locale.default, Locale.nb ]
                        |> List.map (\locale -> Check.roundTrip (ApiKeyNew.keyForm locale) (ApiKeyNew.fillValues locale) key)
                        |> Expect.equal [ Ok key, Ok key ]
            , test "a key that never expires keeps no date" <|
                \_ ->
                    Check.roundTrip (ApiKeyNew.keyForm Locale.default) (ApiKeyNew.fillValues Locale.default) { key | expiry = Nothing }
                        |> Expect.equal (Ok { key | expiry = Nothing })
            , test "every field that can be hidden can be empty" <|
                \_ -> Check.failingWhenHidden (ApiKeyNew.keyForm Locale.default) |> Expect.equal []
            ]
        , test "a single sign-on connection survives the form, in both languages" <|
            \_ ->
                [ Locale.default, Locale.nb ]
                    |> List.map (\locale -> Check.roundTrip (Sso.connectionForm locale) (Sso.fillValues locale) connection)
                    |> Expect.equal [ Ok connection, Ok connection ]
        ]


tenant : TenantEdit.Values
tenant =
    { name = "Nordlys Energi AS"
    , billingEmail = "okonomi@nordlys.example"
    , country = "NO"
    , orgNumber = Just "923456785"
    , vatId = Just "NO923456785MVA"
    , addressLine = "Storgata 1"
    , postalCode = "9008"
    , city = "Tromsø"
    , timezone = "Europe/Oslo"
    , tags = [ "energy", "north" ]
    , theme = Just "klar"
    }


key : ApiKeyNew.Values
key =
    { name = "Build server"
    , env = "test"
    , scopes = [ "documents.read", "usage.read" ]
    , expiry = Date.fromParts 2027 3 14
    , ips = [ "203.0.113.0/24" ]
    }


connection : Sso.Values
connection =
    { entityId = "https://idp.example/metadata"
    , ssoUrl = "https://idp.example/sso"
    , certificate = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----"
    }
