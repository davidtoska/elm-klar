module TrailTest exposing (suite)

{-| The History tab says what was changed, in the reader's language.
-}

import Api.Automations as Automations
import Copy
import Copy.Names as Names
import Expect
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Trail


row : { action : String, summary : String, changes : List { field : String, from : Maybe String, to : Maybe String } }
row =
    { action = "ticket.update"
    , summary = "Ticket updated"
    , changes =
        [ { field = "priority", from = Just "normal", to = Just "urgent" }
        , { field = "assignee", from = Nothing, to = Just "Ada Lindqvist" }
        , { field = "status", from = Just "open", to = Just "solved" }
        ]
    }


suite : Test
suite =
    describe "words for what the server stores"
        [ test "a change names each field with its old and new value" <|
            \_ ->
                Trail.sentence (Settings.default |> Settings.withLocale Locale.en) row
                    |> Expect.equal "Priority: Normal → Urgent · Assignee: Ada Lindqvist · Status: Open → Solved"
        , test "in Norwegian too" <|
            \_ ->
                Trail.sentence (Settings.default |> Settings.withLocale Locale.nb) row
                    |> Expect.equal "Prioritet: Normal → Haster · Ansvarlig: Ada Lindqvist · Status: Åpen → Løst"
        , test "helpdesk-g1-2: what happened to a person, in words" <|
            \_ ->
                let
                    changed =
                        { action = "user.update"
                        , summary = "Ada Lindqvist"
                        , changes =
                            [ { field = "role", from = Just "agent", to = Just "editor" }
                            , { field = "active", from = Just "yes", to = Just "no" }
                            , { field = "name", from = Just "no", to = Just "yes" }
                            ]
                        }
                in
                ( Trail.sentence (Settings.default |> Settings.withLocale Locale.en) changed
                , Trail.sentence (Settings.default |> Settings.withLocale Locale.nb) changed
                )
                    |> Expect.equal
                        ( "Ada Lindqvist · Role: agent → editor · Active: yes → no · Name: no → yes"
                        , "Ada Lindqvist · Rolle: agent → redaktør · Aktiv: ja → nei · Navn: no → yes"
                        )
        , test "helpdesk-g1-3: the server's own words are in the reader's language" <|
            \_ ->
                List.map (\( action, text ) -> Trail.summary Locale.nb action text)
                    [ ( "auth.failed", "Failed sign-in for ada@helpdesk.test" )
                    , ( "user.create", "ada@helpdesk.test lead" )
                    , ( "user.update", "editor" )
                    , ( "ticket.bulk", "Bulk addTag: 12 tickets" )
                    , ( "customer.import", "list of new customers.csv: 3 customers" )
                    , ( "sla.recalculate", "Recalculated 9 active tickets, 2 got new due times" )
                    ]
                    |> Expect.equal
                        [ "Mislykket innlogging for ada@helpdesk.test"
                        , "ada@helpdesk.test teamleder"
                        , "redaktør"
                        , "Merke lagt til: 12 saker"
                        , "list of new customers.csv: 3 kunder"
                        , "Regnet på nytt 9 aktive saker, 2 fikk nye frister"
                        ]
        , test "helpdesk-g1-3: nobody is not a customer when a sign-in failed" <|
            \_ ->
                List.map (Names.actor Locale.en) [ { action = "auth.failed", actor = "" }, { action = "ticket.rated", actor = "" }, { action = "auth.login", actor = "Ada" } ]
                    |> Expect.equal [ "Not signed in", "Customer", "Ada" ]
        , test "helpdesk-g1-3: a row about no single record has no number" <|
            \_ ->
                List.map (Names.about Locale.en) [ { entity = "user", entityId = 0 }, { entity = "user", entityId = 4 } ]
                    |> Expect.equal [ "User", "User #4" ]
        , test "a rule's own reply shows its two languages apart, with words for the places" <|
            \_ ->
                Automations.replyText Locale.en "Hi {{customer.firstName}}, #{{ticket.id}}.||Hei {{customer.firstName}}."
                    |> Expect.equal "in English: «Hi [first name], #[ticket number].», in Norwegian: «Hei [first name].»"
        , test "one is one" <|
            \_ ->
                List.map (\n -> Copy.counted Locale.nb n { nb = ( "vurdering", "vurderinger" ), en = ( "rating", "ratings" ) }) [ 0, 1, 2 ]
                    |> Expect.equal [ "0 vurderinger", "1 vurdering", "2 vurderinger" ]
        , test "a cut text ends between two words, with an ellipsis" <|
            \_ ->
                ( Copy.excerpt 14 "the limit was reached", Copy.excerpt 40 "short" )
                    |> Expect.equal ( "the limit was …", "short" )
        ]
