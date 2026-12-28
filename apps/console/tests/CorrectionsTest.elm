module CorrectionsTest exposing (session, suite)

{-| What two testers found that is plain functions: the unit price of an invoice line (console-1-5,
console-2-8), the organisation as a chip of the invoice list (console-1-13), the audit sentences in
Norwegian (console-2-11), and of the round after them the field that takes the focus after a refused save
(console-f1-2), the list that is read again when its page is opened (console-f1-5), the change of the billing
interval (console-f1-6) and the payment method (console-f1-10).
-}

import Api
import Api.Billing as Billing
import Api.Session exposing (Session)
import Billing.TenantScope as TenantScope
import Context
import Copy.AuditSentence as AuditSentence
import Copy.Change as Change
import Copy.Invoices as Invoices
import Copy.Shell as Shell
import Dict
import Expect
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Page.PlatformSettings as PlatformSettings
import Refusal exposing (refusal)
import Test exposing (Test, describe, test)
import Url


{-| The requests of a list that is opened with an address, and then again with the same one: `opened` says
whether the second time comes from another page.
-}
requestsOf : Bool -> List Int
requestsOf opened =
    let
        context =
            Context.fromSession Settings.default "" "seed" "" Nothing session

        first =
            Context.openList context "q=nord" (ServerList.init "list" []).state

        again =
            Context.openList { context | opened = opened } "q=nord" first.state
    in
    [ List.length first.requests, List.length again.requests ]


session : Session
session =
    { user = { id = 1, name = "Astrid Lund", email = "astrid@fjordbase.example", kind = "staff", staffRole = Just "admin", roleName = "", roleId = Nothing }
    , tenantId = Nothing
    , permissions = []
    , preferences = Encode.null
    , pollMs = 10000
    , demo = True
    , actor = Nothing
    , impersonation = Nothing
    , tenantClosed = False
    , secondFactor = "none"
    , tenantPermissions = []
    }


pendings : Change.Terms -> ( String, String, String )
pendings next =
    let
        now =
            { plan = "Growth", seats = 4, interval = "month" }
    in
    ( Change.pendingText Locale.en now next "2027-01-10", Change.pendingText Locale.nb now next "2027-01-10", Change.pendingTarget Locale.en now next )


suite : Test
suite =
    describe "Corrections"
        [ describe "the error of one value stands at the field that holds them all (console-f2-1)"
            [ test "a part of the field answers for it" <|
                \_ ->
                    Dict.fromList [ ( "key", "taken" ), ( "variations.1.key", "letters" ) ]
                        |> Api.fieldUnder "variations"
                        |> Expect.equal (Just "letters")
            , test "its own message is first, and a field that only starts alike does not answer" <|
                \_ ->
                    ( Api.fieldUnder "variations" (Dict.fromList [ ( "variations", "two to six" ), ( "variations.0.key", "letters" ) ])
                    , Api.fieldUnder "variations" (Dict.fromList [ ( "variationsNote", "too long" ) ])
                    )
                        |> Expect.equal ( Just "two to six", Nothing )
            , test "a wrong value of a list is the list's own field in a form, the field of a row keeps its name" <|
                \_ ->
                    refusal 422 "invalid" [ ( "ipAllowlist.0", "first" ), ( "ipAllowlist.2", "third" ), ( "invitations.1.email", "taken" ) ]
                        |> Api.toSubmission
                        |> Expect.equal
                            (Submission.Rejected
                                [ { field = "invitations.1.email", message = "taken" }, { field = "ipAllowlist", message = "first" } ]
                            )
            ]
        , describe "the unit price is written like the amount beside it"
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
        , describe "a refused save of the platform settings"
            [ test "the first field with an error is the first on the page" <|
                \_ ->
                    [ [ "templates.dunning1.subject", "dunningDays" ], [ "templates.invoice.body", "templates.dunning1.subject" ], [ "Idempotency-Key" ], [] ]
                        |> List.map (List.map (\key -> ( key, "no" )) >> Dict.fromList >> PlatformSettings.firstProblem)
                        |> Expect.equal [ Just "dunningDays", Just "templates.invoice.body", Nothing, Nothing ]
            , test "the dunning day that breaks the order" <|
                \_ ->
                    [ [ "3", "2", "14" ], [ "0", "8", "14" ], [ "3", "8", "61" ], [ "3", "x", "14" ], [ "3", "8", "8" ] ]
                        |> List.map PlatformSettings.dunningProblem
                        |> Expect.equal [ 2, 1, 3, 2, 3 ]
            ]
        , describe "a list and the address"
            [ test "is read when its page is opened, also with the address it shows" <|
                \_ -> requestsOf True |> Expect.equal [ 1, 1 ]
            , test "is not read again by the address it wrote itself" <|
                \_ -> requestsOf False |> Expect.equal [ 1, 0 ]
            ]
        , describe "a scheduled change says what it alters"
            [ test "only how often it is billed" <|
                \_ -> pendings { plan = "Growth", seats = 4, interval = "year" } |> Expect.equal ( "Changes to yearly billing on 2027-01-10", "Går over til årlig betaling fra 2027-01-10", "yearly billing" )
            , test "the plan, the seats and how often it is billed" <|
                \_ -> pendings { plan = "Scale", seats = 1, interval = "year" } |> Expect.equal ( "Changes to Scale with 1 seat and yearly billing on 2027-01-10", "Går over til Scale med 1 sete og årlig betaling fra 2027-01-10", "Scale" )
            , test "nothing about the billing when it stays" <|
                \_ -> pendings { plan = "Starter", seats = 4, interval = "month" } |> Expect.equal ( "Changes to Starter with 4 seats on 2027-01-10", "Går over til Starter med 4 seter fra 2027-01-10", "Starter" )
            , test "and so does the history" <|
                \_ ->
                    [ ( Locale.en, "Growth", 4 ), ( Locale.nb, "Growth", 4 ), ( Locale.en, "Scale", 5 ) ]
                        |> List.map (\( locale, plan, seats ) -> Change.changeLine locale { kind = "scheduled", fromPlan = "Growth", toPlan = plan, fromSeats = 4, toSeats = seats, fromInterval = "month", toInterval = "year" })
                        |> Expect.equal
                            [ "Scheduled: Billing from monthly to yearly"
                            , "Planlagt: Betaling fra månedlig til årlig"
                            , "Scheduled: Plan from Growth to Scale, seats from 4 to 5, billing from monthly to yearly"
                            ]
            , test "a change from before the interval was kept says nothing about it" <|
                \_ ->
                    Change.changeLine Locale.en { kind = "seats", fromPlan = "Growth", toPlan = "Growth", fromSeats = 4, toSeats = 6, fromInterval = "", toInterval = "" }
                        |> Expect.equal "Seats from 4 to 6"
            ]
        , test "the heading of a search says how many hits there are, or that these are the first (console-g1-5)" <|
            \_ ->
                Expect.equal [ "Member (3)", "Member (the first 8)", "Medlem (de 8 første)" ]
                    [ Shell.hitsOfKind Locale.en "member" False 3, Shell.hitsOfKind Locale.en "member" True 8, Shell.hitsOfKind Locale.nb "member" True 8 ]
        , test "a payment names its method in the language of the page" <|
            \_ ->
                List.concatMap (\locale -> List.map (Invoices.paymentMethodName locale) [ "card", "bank" ]) [ Locale.nb, Locale.en ]
                    |> Expect.equal [ "Kort", "Bankoverføring", "Card", "Bank transfer" ]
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
                , ( "Kari Nordmann scheduled a change to Growth with 87 seats, billed yearly", "Kari Nordmann planla en endring til Growth med 87 brukerplasser og årlig betaling" )
                , ( "Kari Nordmann changed the plan to Growth with 1 seat, billed monthly", "Kari Nordmann byttet til planen Growth med 1 brukerplass og månedlig betaling" )
                , ( "Scheduled change applied: Growth to Growth, billed yearly", "Planlagt endring gjennomført: Growth til Growth med årlig betaling" )
                , ( "Kari Nordmann scheduled a change to Starter with 95 seats", "Kari Nordmann planla en endring til Starter med 95 brukerplasser" )
                , ( "Endpoint old.nordlys.example was disabled automatically (gone)", "Endepunktet old.nordlys.example ble slått av automatisk (adressen finnes ikke lenger)" )
                , ( "Preferences changed", "Egne innstillinger endret" )
                , ( "Saved views changed: tenants", "Lagrede visninger endret: tenants" )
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
