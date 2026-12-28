module WorkQueueAssigneeTest exposing (suite)

{-| `WorkQueue.assignee`: a small avatar after the facts, named once in the row's
description, matched by search, absent for an unassigned record.
-}

import Expect
import Html exposing (Html)
import Html.Attributes
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme exposing (Tone(..))
import Klar.WorkQueue as Queue
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Ticket =
    { id : String, number : String, customer : String, owner : Maybe String }


tickets : List Ticket
tickets =
    [ { id = "1", number = "Ticket 1001", customer = "Acme", owner = Just "Ada Lovelace" }
    , { id = "2", number = "Ticket 1002", customer = "Globex", owner = Nothing }
    , { id = "3", number = "Ticket 1003", customer = "Initech", owner = Just "Grace Hopper" }
    , { id = "4", number = "Ticket 1004", customer = "Umbrella", owner = Just "  " }
    ]


type Msg
    = QueueMsg Queue.Msg


owner : Ticket -> Maybe String
owner =
    .owner


queue : List (Queue.Attribute Ticket String Msg) -> Queue.State -> Html Msg
queue attributes state =
    Queue.view QueueMsg
        attributes
        { label = "Tickets"
        , items = Remote.Loaded tickets
        , ids = Ids.string
        , id = .id
        , title = .number
        , summary = .customer
        , detail = .number >> Html.text
        }
        state


row : String -> List (Queue.Attribute Ticket String Msg) -> Query.Single Msg
row itemId attributes =
    queue attributes (Queue.init "q") |> Query.fromHtml |> Query.find [ S.id itemId ]


aria : String -> String -> S.Selector
aria name value =
    S.attribute (Html.Attributes.attribute name value)


suite : Test
suite =
    describe "WorkQueue.assignee"
        [ test "draws a decorative avatar with the initials in the row's meta part" <|
            \_ ->
                row "q-item-1" [ Queue.assignee owner ]
                    |> Query.find [ S.id "q-meta-1" ]
                    |> Query.find [ S.class "klar-work-queue__assignee" ]
                    |> Expect.all
                        [ Query.has [ S.attribute (Html.Attributes.title "Assigned to Ada Lovelace") ]
                        , Query.find [ S.class "klar-avatar" ] >> Query.has [ aria "aria-hidden" "true", S.containing [ S.text "AL" ] ]
                        , Query.find [ S.class "klar-sr-only" ] >> Query.has [ S.text "Assigned to Ada Lovelace" ]
                        ]
        , test "the row is described by the summary and the meta part that holds the name" <|
            \_ ->
                row "q-item-1" [ Queue.assignee owner ]
                    |> Expect.all
                        [ Query.has [ S.class "klar-work-queue__item--meta", aria "aria-describedby" "q-summary-1 q-meta-1" ]
                        , Query.has [ S.containing [ S.id "q-meta-1" ] ]
                        ]
        , test "comes after the meta facts" <|
            \_ ->
                row "q-item-1" [ Queue.meta (\_ -> [ { text = "Overdue", tone = Just Danger } ]), Queue.assignee owner ]
                    |> Query.find [ S.id "q-meta-1" ]
                    |> Query.children []
                    |> Expect.all
                        [ Query.index 0 >> Query.has [ S.containing [ S.text "Overdue" ] ]
                        , Query.index -1 >> Query.has [ S.class "klar-work-queue__assignee" ]
                        ]
        , test "an unassigned record has no avatar and no meta part" <|
            \_ ->
                row "q-item-2" [ Queue.assignee owner ]
                    |> Expect.all
                        [ Query.hasNot [ S.containing [ S.class "klar-work-queue__assignee" ] ]
                        , Query.hasNot [ S.containing [ S.class "klar-work-queue__meta" ] ]
                        , Query.has [ aria "aria-describedby" "q-summary-2" ]
                        ]
        , test "a blank name is no assignee" <|
            \_ ->
                row "q-item-4" [ Queue.assignee owner ]
                    |> Query.hasNot [ S.containing [ S.class "klar-work-queue__assignee" ] ]
        , test "Norwegian text" <|
            \_ ->
                row "q-item-1" [ Queue.assignee owner, Queue.settings (Settings.withLocale Locale.nb Settings.default) ]
                    |> Query.has [ S.containing [ S.class "klar-sr-only", S.text "Tildelt Ada Lovelace" ] ]
        , test "search matches the assignee's name" <|
            \_ ->
                case
                    queue [ Queue.searchable, Queue.assignee owner ] (Queue.init "q")
                        |> Query.fromHtml
                        |> Query.find [ S.tag "input" ]
                        |> Event.simulate (Event.input "grace")
                        |> Event.toResult
                of
                    Ok (QueueMsg msg) ->
                        queue [ Queue.searchable, Queue.assignee owner ] (Tuple.first (Queue.update msg (Queue.init "q")))
                            |> Query.fromHtml
                            |> Query.findAll [ S.class "klar-work-queue__item" ]
                            |> Expect.all
                                [ Query.count (Expect.equal 1)
                                , Query.first >> Query.has [ S.id "q-item-3" ]
                                ]

                    Err problem ->
                        Expect.fail problem
        ]
