module TrailTest exposing (suite)

{-| The History tab says what was changed, in the reader's language.
-}

import Api.Automations as Automations
import Copy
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
