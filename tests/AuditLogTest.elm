module AuditLogTest exposing (suite)

{-| Klar.AuditLog.withActingAs: an entry done by one person as another reads "Bo Berg as Ada
Lund" in the text people see and in what screen readers read, in both languages, and search
finds it by either name.
-}

import Expect
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type Msg
    = Searched String


entries : List (AuditLog.Entry Int)
entries =
    [ AuditLog.entry { id = 1, actor = "Ada Lund", action = "Changed delivery address", at = Time.millisToPosix 0 }
    , AuditLog.entry { id = 2, actor = "Bo Berg", action = "Cancelled the order", at = Time.millisToPosix 60000 }
        |> AuditLog.withActingAs "Ada Lund"
    ]


history : List (AuditLog.Attribute Msg) -> List (AuditLog.Entry Int) -> Html Msg
history attributes list =
    AuditLog.view attributes { label = "Order history", ids = Ids.int, entries = Remote.Loaded list }


rows : List (AuditLog.Attribute Msg) -> List (AuditLog.Entry Int) -> Query.Multiple Msg
rows attributes list =
    history attributes list |> Query.fromHtml |> Query.findAll [ Selector.class "klar-audit-log__entry" ]


suite : Test
suite =
    describe "Klar.AuditLog.withActingAs"
        [ test "the entry reads the actor, then the person acted as" <|
            \_ ->
                rows [] entries
                    |> Query.index 1
                    |> Query.has [ Selector.text "Bo Berg", Selector.text " as ", Selector.text "Ada Lund", Selector.text " · Cancelled the order" ]
        , test "both names are emphasised, in the order actor then person" <|
            \_ ->
                rows [] entries
                    |> Query.index 1
                    |> Query.findAll [ Selector.tag "strong" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.index 0 >> Query.has [ Selector.text "Bo Berg" ]
                        , Query.index 1 >> Query.has [ Selector.text "Ada Lund" ]
                        ]
        , test "an entry without it names the actor alone" <|
            \_ ->
                rows [] entries
                    |> Query.index 0
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "strong" ] >> Query.count (Expect.equal 1)
                        , Query.hasNot [ Selector.text " as " ]
                        ]
        , test "in Norwegian the word is \"som\"" <|
            \_ ->
                rows [ AuditLog.settings (Settings.withLocale Locale.nb Settings.default) ] entries
                    |> Query.index 1
                    |> Query.has [ Selector.text " som " ]
        , test "a blank name is ignored" <|
            \_ ->
                rows [] [ AuditLog.entry { id = 1, actor = "Bo Berg", action = "Signed in", at = Time.millisToPosix 0 } |> AuditLog.withActingAs "   " ]
                    |> Query.index 0
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "strong" ] >> Query.count (Expect.equal 1)
                        , Query.hasNot [ Selector.text " as " ]
                        ]
        , test "a later call replaces an earlier one" <|
            \_ ->
                rows [] [ AuditLog.entry { id = 1, actor = "Bo Berg", action = "Signed in", at = Time.millisToPosix 0 } |> AuditLog.withActingAs "Ada Lund" |> AuditLog.withActingAs "Cy Dahl" ]
                    |> Query.index 0
                    |> Expect.all
                        [ Query.has [ Selector.text "Cy Dahl" ]
                        , Query.hasNot [ Selector.text "Ada Lund" ]
                        ]
        , test "search finds an entry by the person acted as as well as by the actor" <|
            \_ ->
                Expect.all
                    [ \_ -> rows [ AuditLog.search "lund" Searched ] entries |> Query.count (Expect.equal 2)
                    , \_ -> rows [ AuditLog.search "berg" Searched ] entries |> Query.count (Expect.equal 1)
                    ]
                    ()
        , test "search finds the sentence as people read it, in their language" <|
            \_ ->
                Expect.all
                    [ \_ -> rows [ AuditLog.search "Bo Berg as Ada" Searched ] entries |> Query.count (Expect.equal 1)
                    , \_ -> rows [ AuditLog.search "berg som ada" Searched, AuditLog.settings (Settings.withLocale Locale.nb Settings.default) ] entries |> Query.count (Expect.equal 1)
                    ]
                    ()
        , test "the actor's own name is ignored" <|
            \_ ->
                rows [] [ AuditLog.entry { id = 1, actor = "Ada Lund", action = "Signed in", at = Time.millisToPosix 0 } |> AuditLog.withActingAs " Ada Lund " ]
                    |> Query.index 0
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "strong" ] >> Query.count (Expect.equal 1)
                        , Query.hasNot [ Selector.text " as " ]
                        ]
        ]
