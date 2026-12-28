module WordsTest exposing (suite)

{-| The words people read in place of the server's codes, and what a refusal says.
-}

import Api
import Api.Search as Search
import Copy.Admin as Admin
import Copy.Incidents as Incidents
import Copy.OnCall as OnCall
import Copy.Paging as Paging
import Expect
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Test exposing (Test, describe, test)
import Ui


{-| What a page tells about a refusal with this answer.
-}
refusal : String -> String
refusal body =
    case (KlarApi.get "/api/x" D.value).read (KlarApi.Answered 422 body) of
        Err problem ->
            Api.explain Locale.en problem

        Ok _ ->
            "not a refusal"


hit : Search.Hit
hit =
    { kind = Search.Incident, key = "1000", title = "Refunds", number = 1000, severity = "sev1", status = "resolved", level = "" }


suite : Test
suite =
    describe "Words"
        [ test "a refusal names the field's fault, not that a field needs attention" <|
            \_ -> Expect.equal "Unknown key: levle" (refusal """{"code":"validation","message":"Some fields need attention.","fields":{"q":"Unknown key: levle"}}""")
        , test "a refusal without a field is the server's sentence" <|
            \_ -> Expect.equal "Some fields need attention." (refusal """{"code":"validation","message":"Some fields need attention."}""")
        , test "a search hit is told in the words of its page" <|
            \_ ->
                Expect.equal [ "INC-1000 · SEV1 · Resolved", "INC-1000 · SEV1 · Løst", "INC-1000 · Publisert", "Kritisk" ]
                    [ Search.hitDetail Locale.en hit
                    , Search.hitDetail Locale.nb hit
                    , Search.hitDetail Locale.nb { hit | kind = Search.Postmortem, status = "published" }
                    , Search.hitDetail Locale.nb { hit | kind = Search.Rule, level = "critical" }
                    ]
        , test "a note and a public update lose their Markdown marks on the timeline line; a system event keeps its text" <|
            \_ ->
                Expect.equal [ "We found it: pdf renderer", "See the page", "a * b" ]
                    [ Ui.eventText { kind = "note", body = "We **found** it: `pdf` renderer" }
                    , Ui.eventText { kind = "update", body = "See [the page](https://example.com)" }
                    , Ui.eventText { kind = "system", body = "a * b" }
                    ]
        , test "a responder added by hand has no level 0" <|
            \_ ->
                Expect.equal [ "Added by hand, text message, 13:00", "Nivå 2, telefon, 13:00" ]
                    [ Incidents.pageDetail Locale.en 0 "sms" "13:00", Incidents.pageDetail Locale.nb 2 "phone" "13:00" ]
        , test "a page says who got it, and at which level of the policy" <|
            \_ ->
                Expect.equal [ "Paged Ingrid Solberg (level 2).", "Varslet Ingrid Solberg (nivå 2).", "Paged Jonas Økland." ]
                    [ Paging.paged Locale.en { name = "Ingrid Solberg", level = 2 }
                    , Paging.paged Locale.nb { name = "Ingrid Solberg", level = 2 }
                    , Paging.paged Locale.en { name = "Jonas Økland", level = 0 }
                    ]
        , test "who may change a team's record: its engineers and leads, not only a lead" <|
            \_ -> Expect.equal "Only the engineers and leads of the team Platform or an administrator may change this." (OnCall.notYours Locale.en "Platform")
        , test "every action of the audit log has words" <|
            \_ ->
                [ "alert.firing", "alert.recovered", "deploy.record", "episode.start", "episode.end", "error.update", "alertRule.create", "alertRule.delete", "oncall.override.update", "policy.create", "postmortem.comment", "postmortem.create", "postmortem.publish", "postmortem.requestReview", "postmortem.review", "savedView.update", "schedule.update", "slo.delete", "statusPage.update", "dashboard.panel.add", "actionItem.bulk", "alert.ack", "alert.unack", "alertRule.enabled", "auth.login", "auth.logout", "auth.switch", "dashboard.panel.add", "deploy.rollback", "error.bulk", "export.csv", "incident.ack", "incident.declare", "incident.escalate", "incident.merge", "incident.mitigate", "incident.note", "incident.open", "incident.reopen", "incident.resolve", "incident.responder", "incident.update", "oncall.override.create", "oncall.override.delete", "preferences.update", "service.archive", "silence.end", "simulator.scenario", "simulator.step", "simulator.end", "status.post", "team.members", "user.activate", "user.deactivate", "user.profile" ]
                    |> List.filter (\code -> Admin.actionName Locale.nb code == code || Admin.actionName Locale.en code == code)
                    |> Expect.equal []
        ]
