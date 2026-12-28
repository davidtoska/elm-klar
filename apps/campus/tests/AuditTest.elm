module AuditTest exposing (suite)

{-| What a person reads in the audit log and in a record's history: words for every action, and a changed
day or amount in the format of the language (campus-f3-1 and f3-2).
-}

import Copy.Admin as Words
import Expect
import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale as Locale
import Klar.Settings as Settings
import Page.Audit
import Test exposing (Test, describe, test)
import Ui


suite : Test
suite =
    let
        english =
            Settings.default |> Settings.withLocale Locale.en

        norwegian =
            Settings.default |> Settings.withLocale Locale.nb

        coded locale action =
            case ( String.split "." action, String.split ": " (Words.actionName locale action) ) of
                ( [ word, verb ], [ thing, done ] ) ->
                    thing == word || (done == verb && not (locale == Locale.en && List.member verb [ "run", "resolved" ]))

                _ ->
                    True
    in
    describe "Audit"
        [ test "every action has words in Norwegian, never the code of the server" <|
            \_ -> List.filter (coded Locale.nb) Page.Audit.actions |> Expect.equal []
        , test "every action has words in English" <|
            \_ -> List.filter (coded Locale.en) Page.Audit.actions |> Expect.equal []
        , test "every kind of record has a word" <|
            \_ -> List.filter (\e -> Words.entityName Locale.nb e == e) Page.Audit.entities |> Expect.equal []
        , test "a payment, a price and a billing run read as the finding asked" <|
            \_ ->
                List.map (Words.actionName Locale.nb) [ "payment.create", "feeItem.update", "billing.run", "enrolment.promote" ]
                    |> Expect.equal [ "Betaling: opprettet", "Pris i prislisten: endret", "Fakturering av termin: kjørt", "Påmelding: flyttet opp fra ventelisten" ]
        , test "a changed day and amount are written as the page writes them, a text stays" <|
            \_ ->
                [ ( "enrolledOn", "2026-12-14" ), ( "amountMinor", "190000" ), ( "yearLevel", "10" ), ( "city", "Bergen" ) ]
                    |> List.map (\( field, value ) -> ( Ui.changed norwegian field value, Ui.changed english field value ))
                    |> Expect.equal [ ( "14.12.2026", "2026-12-14" ), ( "1\u{00A0}900,00", "1,900.00" ), ( "10", "10" ), ( "Bergen", "Bergen" ) ]
        , test "a changed preference is told in the words of the settings page, and only there" <|
            \_ ->
                [ ( "preferences", { field = "mode", from = "", to = "dark" } )
                , ( "preferences", { field = "locale", from = "en", to = "nb" } )
                , ( "preferences", { field = "density", from = "normal", to = "compact" } )
                , ( "room", { field = "mode", from = "", to = "dark" } )
                ]
                    |> List.map (\( entity, change ) -> Page.Audit.toldChange norwegian entity change)
                    |> Expect.equal
                        [ { label = "Utseende", from = "", to = "Mørk" }
                        , { label = "Språk", from = "English", to = "Norsk" }
                        , { label = "Tetthet", from = "Normal", to = "Kompakt" }
                        , { label = "mode", from = "", to = "dark" }
                        ]
        , test "a day chosen in a conflict goes back in the form from either language" <|
            \_ ->
                Date.fromIso "2011-05-02"
                    |> Maybe.map (\day -> List.map (\locale -> Ui.readDate (Format.date locale day) == Just day) [ Locale.nb, Locale.en ])
                    |> Expect.equal (Just [ True, True ])
        , test "no day is no day" <|
            \_ -> Expect.equal [ Nothing, Nothing ] (List.map Ui.readDate [ "", "31.02.2026" ])
        ]
