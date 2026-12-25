module CorrectionsTest exposing (suite)

{-| What two testers found that is plain functions: the unit price of an invoice line (console-1-5,
console-2-8), the organisation as a chip of the invoice list (console-1-13) and the audit sentences in
Norwegian (console-2-11).
-}

import Api.Billing as Billing
import Billing.TenantScope as TenantScope
import Copy.AuditSentence as AuditSentence
import Expect
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Test exposing (Test, describe, test)
import Url


suite : Test
suite =
    describe "Corrections"
        [ describe "the unit price is written like the amount beside it"
            [ test "a credit keeps its decimals" <|
                \_ -> english -5219100000 |> Expect.equal "−NOK 5,219.10"
            , test "71 øre below zero are 71 øre" <|
                \_ -> english -5014710000 |> Expect.equal "−NOK 5,014.71"
            , test "a whole amount has two decimals" <|
                \_ -> english 1499000000 |> Expect.equal "NOK 1,499.00"
            , test "a price per call keeps what it needs" <|
                \_ -> english 400 |> Expect.equal "NOK 0.0004"
            , test "in Norwegian the code stands last" <|
                \_ -> Billing.unitPrice Locale.nb Money.nok -5219100000 |> plain |> Expect.equal "−5 219,10 NOK"
            , test "a currency without decimals has none" <|
                \_ -> Billing.unitPrice Locale.en Money.jpy 1500000000 |> plain |> Expect.equal "JPY 1,500"
            ]
        , describe "the organisation of the invoice list is a condition"
            [ test "?tenant=12 becomes one" <|
                \_ -> ruleOf (TenantScope.fromQuery "tenant=12") |> TenantScope.tenantOf |> Expect.equal (Just "12")
            , test "beside the rule that was there" <|
                \_ ->
                    let
                        rule =
                            ruleOf (TenantScope.fromQuery ("tenant=12&" ++ onlyOpen))
                    in
                    ( TenantScope.tenantOf rule, Rule.valuesOf [ status ] "status" rule )
                        |> Expect.equal ( Just "12", Just [ "open" ] )
            , test "a query without it is left alone" <|
                \_ -> TenantScope.fromQuery "page=2&q=nord" |> Expect.equal "page=2&q=nord"
            , test "the link of the overview carries the statuses its tile counts" <|
                \_ ->
                    ruleOf (TenantScope.address 7 [ "open", "uncollectible" ])
                        |> (\rule -> ( TenantScope.tenantOf rule, Rule.valuesOf [ status ] "status" rule ))
                        |> Expect.equal ( Just "7", Just [ "open", "uncollectible" ] )
            ]
        , describe "an audit sentence in Norwegian"
            (List.map
                (\( written, read ) -> test written (\_ -> AuditSentence.sentence Locale.nb written |> Expect.equal read))
                [ ( "Sindre Aas edited Nordlys Energi AS", "Sindre Aas endret Nordlys Energi AS" )
                , ( "Kari Nordmann changed their settings", "Kari Nordmann endret innstillingene sine" )
                , ( "Astrid Lund as Kari Nordmann edited Nordlys Energi AS", "Astrid Lund som Kari Nordmann endret Nordlys Energi AS" )
                , ( "Astrid Lund suspended Nordlys Energi AS", "Astrid Lund suspenderte Nordlys Energi AS" )
                , ( "Kari Nordmann scheduled a change to Starter with 95 seats", "Kari Nordmann planla en endring til Starter med 95 brukerplasser" )
                , ( "Endpoint old.nordlys.example was disabled automatically (gone)", "Endepunktet old.nordlys.example ble slått av automatisk (adressen finnes ikke lenger)" )
                , ( "A sentence nobody has written yet", "A sentence nobody has written yet" )
                ]
                ++ [ test "an English reader gets the record as it is" <|
                        \_ -> AuditSentence.sentence Locale.en "Sindre Aas edited X" |> Expect.equal "Sindre Aas edited X"
                   ]
            )
        ]


english : Int -> String
english micro =
    plain (Billing.unitPrice Locale.en Money.nok micro)


{-| Non-breaking spaces as spaces, so that the expected text can be read here.
-}
plain : String -> String
plain =
    String.replace "\u{00A0}" " " >> String.replace "\u{202F}" " "


status : Rule.Field { status : String }
status =
    Rule.choiceField "status" "Status" (List.map (\s -> { value = s, label = s }) [ "open", "paid", "uncollectible" ]) .status


onlyOpen : String
onlyOpen =
    "rule=" ++ Url.percentEncode """{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"status","operator":"is","values":["open"]}]}"""


ruleOf : String -> Rule.Rule
ruleOf query =
    (ServerList.fromQueryString query (ServerList.init "invoices" []).state).state |> ServerList.rule
