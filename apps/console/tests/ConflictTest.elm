module ConflictTest exposing (suite)

import Api.Sso exposing (Connection)
import Conflict
import Expect
import Html
import Klar.Form as Form
import Klar.Locale as Locale
import Klar.Settings as Settings
import Page.Security.Policy as Policy
import Page.Sso.Draft as SsoDraft
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Note =
    { version : Int, title : String, body : String }


type alias Draft =
    { title : String, body : String }


subject : Conflict.Subject Note Draft
subject =
    { draftOf = \note -> { title = note.title, body = note.body }
    , parts =
        [ Conflict.part "title" "Title" .title (\from into -> { into | title = from.title })
        , Conflict.part "body" "Text" .body (\from into -> { into | body = from.body })
        ]
    }


base : Note
base =
    { version = 1, title = "Old", body = "Same" }


theirs : Note
theirs =
    { version = 2, title = "Theirs", body = "Same" }


shown : Conflict.State Note -> Query.Single ()
shown state =
    Html.div [] (Conflict.view Settings.default (\_ -> ()) subject { title = "Mine", body = "Same" } state) |> Query.fromHtml


policy : Policy.Policy
policy =
    { version = 1, minLength = 12, requireMfa = False, graceDays = 14, sessionHours = 12, idleMinutes = 60, ips = [] }


connection : Connection
connection =
    { status = "tested"
    , entityId = "https://idp.example"
    , ssoUrl = "https://idp.example/sso"
    , certificatePem = "PEM\n"
    , certificate = Nothing
    , enforced = False
    , lastTestAt = Nothing
    , lastTestResult = ""
    , version = 1
    , slug = "nordlys"
    , verifiedDomains = []
    , outside = { count = 0, members = [] }
    , included = True
    }


suite : Test
suite =
    describe "Conflict"
        [ test "the other person's version stands beside mine" <|
            \_ ->
                Conflict.init "c"
                    |> Conflict.open base theirs "Someone else changed this."
                    |> shown
                    |> Query.has [ Selector.text "Theirs", Selector.text "Mine", Selector.text "Someone else changed this." ]
        , test "nothing is drawn without a conflict, or after it is closed" <|
            \_ ->
                Expect.equal [ 0, 0 ]
                    (List.map (Conflict.view Settings.default (\_ -> ()) subject { title = "Mine", body = "" } >> List.length)
                        [ Conflict.init "c", Conflict.init "c" |> Conflict.open base theirs "" |> Conflict.close ]
                    )
        , test "a change to something the form does not show is no conflict" <|
            \_ -> Expect.equal [ True, False ] [ Conflict.nothingNew subject base { base | version = 9 }, Conflict.nothingNew subject base theirs ]
        , test "a card of the security page is saved alone, and what is written on the others stays" <|
            \_ ->
                let
                    before =
                        (Policy.subject Locale.en).draftOf policy
                in
                Policy.keepOthers Locale.en "password" policy { policy | version = 2, minLength = 14, idleMinutes = 30 } { before | minLength = "14", sessionHours = "8" }
                    |> Expect.equal { before | minLength = "14", sessionHours = "8", idleMinutes = "30" }
        , test "console-g1-1: spaces around the certificate are no change of the connection, another sign-in address is" <|
            \_ ->
                List.map (Conflict.nothingNew (SsoDraft.subject Locale.en) connection)
                    [ { connection | version = 2, certificatePem = "PEM" }, { connection | version = 2, ssoUrl = "https://theirs.example" } ]
                    |> Expect.equal [ True, False ]
        , test "console-g1-1: the form of the connection is dirty only where it is not what the connection has" <|
            \_ ->
                let
                    saved =
                        SsoDraft.ofConnection connection
                in
                List.map (SsoDraft.load Locale.en connection >> (\form -> ( Form.isDirty form, (SsoDraft.written Locale.en form).entityId )))
                    [ saved, { saved | entityId = "mine" } ]
                    |> Expect.equal [ ( False, "https://idp.example" ), ( True, "mine" ) ]
        ]
