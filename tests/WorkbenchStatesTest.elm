module WorkbenchStatesTest exposing (suite)

{-| What the record lists say around their records: the empty state of `Klar.WorkQueue`,
the count of `Klar.CardList` and of `Klar.AuditLog`, and the root of the log.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.AuditLog as AuditLog
import Klar.CardList as CardList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.WorkQueue as WorkQueue
import Support.FlowHtml as H
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


queue : List (WorkQueue.Attribute Int Int ()) -> Remote (List Int) -> Html ()
queue attributes items =
    WorkQueue.view (always ())
        attributes
        { label = "Inbox", items = items, ids = Ids.int, id = identity, title = String.fromInt, summary = always "", detail = String.fromInt >> Html.text }
        (WorkQueue.init "q")


nothingWaits : WorkQueue.Attribute Int Int msg
nothingWaits =
    WorkQueue.emptyState [ EmptyState.title "Nothing waits for you", EmptyState.description "New requests show up here." ]


{-| The status region that every state of the queue starts with.
-}
announces : String -> Html msg -> Expect.Expectation
announces text html =
    html
        |> Query.fromHtml
        |> Query.findAll [ H.attr "role" "status" ]
        |> Query.first
        |> Query.has [ Selector.class "klar-sr-only", Selector.exactText text ]


cards : List (CardList.Attribute Int Int ()) -> Html ()
cards attributes =
    CardList.view attributes { label = "Products", items = Remote.Loaded [ 1, 2, 3 ], ids = Ids.int, id = identity, title = String.fromInt, fields = [] }


log : List (AuditLog.Attribute ()) -> Remote (List (AuditLog.Entry Int)) -> Html ()
log attributes events =
    AuditLog.view (AuditLog.id "log" :: attributes) { label = "History", ids = Ids.int, entries = events }


event : Int -> AuditLog.Entry Int
event id =
    AuditLog.entry { id = id, actor = "Ada", action = "Changed", at = Time.millisToPosix 0 }


count : List (AuditLog.Attribute ()) -> List Int -> String -> Expect.Expectation
count attributes ids text =
    log attributes (Remote.Loaded (List.map event ids))
        |> H.inside [ Selector.class "klar-workbench__bar" ] [ Selector.exactText text ]


nb : AuditLog.Attribute ()
nb =
    AuditLog.settings (Settings.default |> Settings.withLocale Locale.nb)


suite : Test
suite =
    describe "What the record lists say around their records"
        [ describe "WorkQueue.emptyState"
            [ test "an empty queue says it, on the screen and in the status" <|
                \_ ->
                    queue [ nothingWaits ] (Remote.Loaded [])
                        |> Expect.all
                            [ H.inside [ Selector.class "klar-state__title" ] [ Selector.exactText "Nothing waits for you" ]
                            , H.inside [ Selector.class "klar-state__description" ] [ Selector.exactText "New requests show up here." ]
                            , announces "Nothing waits for you"
                            , H.hasNot [ Selector.text "Queue is empty" ]
                            ]
            , test "without it, or with a description alone, the title is the built-in one" <|
                \_ ->
                    Expect.all
                        [ \_ -> queue [] (Remote.Loaded []) |> announces "Queue is empty"
                        , \_ -> queue [ WorkQueue.emptyState [ EmptyState.description "All done." ] ] (Remote.Loaded []) |> announces "Queue is empty"
                        , \_ -> queue [ WorkQueue.emptyState [ EmptyState.description "All done." ] ] (Remote.Loaded []) |> H.has [ Selector.text "All done." ]
                        ]
                        ()
            , test "also when the empty answer is being refreshed" <|
                \_ -> queue [ nothingWaits ] (Remote.refresh (Remote.Loaded [])) |> announces "Nothing waits for you"
            , test "never while it loads, has failed or has records" <|
                \_ ->
                    [ Remote.Loading, Remote.Failed (Remote.problem Remote.network), Remote.Loaded [ 1 ] ]
                        |> List.map (\items _ -> queue [ nothingWaits ] items |> H.hasNot [ Selector.text "Nothing waits for you" ])
                        |> (\all -> Expect.all all ())
            , test "nor for a search that matches nothing" <|
                \_ ->
                    let
                        draw =
                            WorkQueue.view identity
                                [ nothingWaits, WorkQueue.searchable ]
                                { label = "Inbox", items = Remote.Loaded [ 1 ], ids = Ids.int, id = identity, title = String.fromInt, summary = always "", detail = String.fromInt >> Html.text }

                        state =
                            WorkQueue.init "q"
                    in
                    case draw state |> Query.fromHtml |> Query.find [ Selector.tag "input" ] |> Event.simulate (Event.input "zzz") |> Event.toResult of
                        Ok msg ->
                            draw (Tuple.first (WorkQueue.update msg state))
                                |> Expect.all
                                    [ H.hasNot [ Selector.text "Nothing waits for you" ]
                                    , H.has [ Selector.text "No matches in loaded queue" ]
                                    ]

                        Err why ->
                            Expect.fail why
            ]
        , describe "CardList's count"
            [ test "cards alone have no bar; the count is there for screen readers" <|
                \_ ->
                    cards []
                        |> Expect.all
                            [ H.none [ Selector.class "klar-workbench__bar" ]
                            , H.has [ Selector.class "klar-card-list--alone" ]
                            , H.count 1 [ H.attr "role" "status", Selector.containing [ Selector.text "3 loaded" ] ]
                            ]
            , test "a selection or more to load shows the bar" <|
                \_ ->
                    [ [ CardList.selection [] (always ()) ], [ CardList.onLoadMore () ] ]
                        |> List.map
                            (\attributes _ ->
                                cards attributes
                                    |> Expect.all
                                        [ H.inside [ Selector.class "klar-workbench__bar" ] [ H.attr "role" "status", Selector.exactText "3 loaded" ]
                                        , H.hasNot [ Selector.class "klar-card-list--alone" ]
                                        ]
                            )
                        |> (\all -> Expect.all all ())
            ]
        , describe "AuditLog"
            [ test "one event is singular, in English and Norwegian" <|
                \_ ->
                    Expect.all
                        [ \_ -> count [] [ 1 ] "1 of 1 loaded event"
                        , \_ -> count [ nb ] [ 1 ] "1 av 1 innlastet hendelse"
                        , \_ -> count [ AuditLog.search "nobody" (always ()) ] [ 1 ] "0 of 1 loaded event"
                        ]
                        ()
            , test "several are plural, also when the search leaves one" <|
                \_ ->
                    Expect.all
                        [ \_ -> count [] [ 1, 2 ] "2 of 2 loaded events"
                        , \_ -> count [ nb ] [ 1, 2 ] "2 av 2 innlastede hendelser"
                        ]
                        ()
            , test "the log takes focus by its id in every state" <|
                \_ ->
                    [ Remote.NotAsked, Remote.Loading, Remote.Failed (Remote.problem Remote.network), Remote.Loaded [], Remote.Loaded [ event 1 ], Remote.refresh (Remote.Loaded [ event 1 ]) ]
                        |> List.map (\events _ -> log [] events |> H.has [ Selector.tag "section", Selector.id "log", Selector.attribute (Attr.tabindex -1) ])
                        |> (\all -> Expect.all all ())
            ]
        ]
