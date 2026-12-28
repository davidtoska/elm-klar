module NoticesTest exposing (suite)

import Copy.Notices as Notices
import Copy.Trail as Trail
import Dict
import Expect
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Time


told : Locale -> String -> List ( String, String ) -> ( String, String )
told locale kind params =
    Notices.words (Settings.default |> Settings.withLocale locale |> Settings.withNow (Time.millisToPosix 1797163200000))
        { id = 1, at = Time.millisToPosix 0, kind = kind, params = Dict.fromList params, entity = "", entityId = 0, unread = True }
        |> (\{ title, body } -> ( title, body ))


both : String -> List ( String, String ) -> List ( String, String )
both kind params =
    [ told Locale.en kind params, told Locale.nb kind params ]


postmortem : List ( String, String )
postmortem =
    [ ( "incident", "INC-1009" ), ( "postmortem", "Card payments failed" ) ]


suite : Test
suite =
    describe "what the server keeps as codes, in words"
        [ test "a page" <|
            \_ ->
                both "page" [ ( "incident", "INC-1012" ), ( "subject", "Checkout is slow" ) ]
                    |> Expect.equal [ ( "You are being paged: INC-1012", "Checkout is slow" ), ( "Du blir varslet: INC-1012", "Checkout is slow" ) ]
        , test "an error that came back, with and without the version" <|
            \_ ->
                [ told Locale.en "error.regressed" [ ( "error", "Timeout" ), ( "service", "Payments" ), ( "version", "v2.1.0" ) ]
                , told Locale.nb "error.regressed" [ ( "error", "Timeout" ), ( "service", "Payments" ) ]
                ]
                    |> Expect.equal [ ( "Regressed: Timeout", "Payments v2.1.0" ), ( "Kommet tilbake: Timeout", "Payments" ) ]
        , test "an override, for each thing that can happen to it" <|
            \_ ->
                [ "created", "changed", "removed" ]
                    |> List.map
                        (\change ->
                            told Locale.nb "oncall.override" [ ( "schedule", "Payments" ), ( "by", "Ingrid" ), ( "change", change ), ( "from", "1797163200000" ), ( "to", "1797166800000" ) ]
                                |> Tuple.second
                                |> String.split ":"
                                |> List.head
                        )
                    |> Expect.equal [ Just "Ingrid la til et vaktbytte", Just "Ingrid endret et vaktbytte", Just "Ingrid slettet et vaktbytte" ]
        , test "the times of an override are told, not the numbers" <|
            \_ ->
                told Locale.en "oncall.override" [ ( "schedule", "Payments" ), ( "by", "Ingrid" ), ( "change", "created" ), ( "from", "1797163200000" ), ( "to", "1797166800000" ) ]
                    |> Expect.all
                        [ Tuple.first >> Expect.equal "On-call change in Payments"
                        , Tuple.second >> String.contains "17971" >> Expect.equal False
                        , Tuple.second >> String.contains " – " >> Expect.equal True
                        ]
        , test "the steps of a postmortem" <|
            \_ ->
                [ told Locale.en "postmortem.review" postmortem
                , told Locale.nb "postmortem.published" postmortem
                , told Locale.en "postmortem.reviewed" (( "by", "Ingrid" ) :: ( "decision", "approved" ) :: postmortem)
                , told Locale.nb "postmortem.reviewed" (( "by", "Ingrid" ) :: ( "decision", "rejected" ) :: postmortem)
                , told Locale.nb "postmortem.comment" [ ( "incident", "INC-1009" ), ( "by", "Ingrid" ), ( "text", "Why?" ) ]
                ]
                    |> Expect.equal
                        [ ( "Review requested: INC-1009", "Card payments failed" )
                        , ( "Publisert: INC-1009", "Card payments failed" )
                        , ( "Approved: INC-1009", "Ingrid: Card payments failed" )
                        , ( "Endringer ønskes: INC-1009", "Ingrid: Card payments failed" )
                        , ( "Kommentar til INC-1009", "Ingrid: Why?" )
                        ]
        , test "an action item, with its date in the language" <|
            \_ ->
                both "actionItem.assigned" [ ( "item", "Add an alert" ), ( "due", "2026-12-24" ) ]
                    |> Expect.equal [ ( "Action item for you, due 2026-12-24", "Add an alert" ), ( "Tiltak til deg, frist 24.12.2026", "Add an alert" ) ]
        , test "a notice from before the codes is told as it was written, whatever its kind" <|
            \_ ->
                both "page" [ ( "title", "Du blir varslet: INC-1001" ), ( "body", "Old" ) ]
                    |> Expect.equal (List.repeat 2 ( "Du blir varslet: INC-1001", "Old" ))
        , test "a kind that is not known is told without its code" <|
            \_ ->
                both "new.kind" [ ( "a", "b" ) ] |> Expect.equal [ ( "Something happened", "" ), ( "Noe skjedde", "" ) ]
        , test "the audit log tells the summaries and the fields that klar-go writes" <|
            \_ ->
                { summaries = List.map (Trail.summary Locale.nb) [ "Preferences changed", "Saved views changed: incidents", "Added Ingrid" ]
                , changes =
                    [ Trail.change Locale.nb { entity = "preferences", field = "mode", from = Nothing, to = Just "dark" }
                    , Trail.change Locale.nb { entity = "service", field = "mode", from = Just "a", to = Just "dark" }
                    ]
                }
                    |> Expect.equal
                        { summaries = [ "Innstillingene er endret", "Lagrede visninger endret: incidents", "Added Ingrid" ]
                        , changes =
                            [ { label = "Lyst eller mørkt", before = Nothing, after = Just "Mørkt" }
                            , { label = "mode", before = Just "a", after = Just "dark" }
                            ]
                        }
        ]
