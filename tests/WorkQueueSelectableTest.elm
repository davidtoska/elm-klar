module WorkQueueSelectableTest exposing (suite)

{-| The checkboxes of a `selectable` queue, and what a narrow queue is told to show.
-}

import Expect
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.WorkQueue as Queue
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = QueueMsg Queue.Msg
    | Reject String


loaded : List String
loaded =
    [ "a1", "a2", "b1" ]


view : List (Queue.Attribute String String Msg) -> Queue.State -> Query.Single Msg
view attributes state =
    html attributes state |> Query.fromHtml


html : List (Queue.Attribute String String Msg) -> Queue.State -> Html Msg
html attributes =
    Queue.view QueueMsg
        attributes
        { label = "Orders", items = Remote.Loaded loaded, ids = Ids.string, id = identity, title = \id -> "Order " ++ id, summary = always "", detail = Html.text }


init : Queue.State
init =
    Queue.init "q" |> Queue.setSelected Ids.string (Just "a1")


checked : Queue.State -> List String
checked =
    Queue.checkedIds Ids.string loaded


{-| The state after this event on this element (unchanged when nothing is sent).
-}
after : List (Queue.Attribute String String Msg) -> List S.Selector -> ( String, Encode.Value ) -> Queue.State -> Queue.State
after attributes selectors event state =
    case view attributes state |> Query.find selectors |> Event.simulate event |> Event.toResult of
        Ok (QueueMsg inner) ->
            Queue.update inner state |> Tuple.first

        _ ->
            state


press : String -> ( String, Encode.Value )
press name =
    Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ) ])


tickAll : List (Queue.Attribute String String Msg) -> Bool -> Queue.State -> Queue.State
tickAll attributes value state =
    case
        view attributes state
            |> Query.find [ S.class "klar-workbench__bar" ]
            |> Query.find [ S.class "klar-check__input" ]
            |> Event.simulate (Event.check value)
            |> Event.toResult
    of
        Ok (QueueMsg inner) ->
            Queue.update inner state |> Tuple.first

        _ ->
            state


showsDetail : Queue.State -> Expect.Expectation
showsDetail =
    view [] >> Query.findAll [ S.class "klar-work-queue__panes--detail" ] >> Query.count (Expect.equal 1)


showsList : Queue.State -> Expect.Expectation
showsList =
    view [] >> Query.findAll [ S.class "klar-work-queue__panes--detail" ] >> Query.count (Expect.equal 0)


chosen : Queue.State
chosen =
    after [] [ S.id "q-item-a2" ] Event.click init


suite : Test
suite =
    describe "Klar.WorkQueue checkboxes and panes"
        [ describe "selectable"
            [ test "is off by default: no checkbox, and x is the application's" <|
                \_ ->
                    Expect.all
                        [ \_ -> view [] init |> Query.findAll [ S.tag "input" ] |> Query.count (Expect.equal 0)
                        , \_ ->
                            view [ Queue.onKey [ { keys = Shortcut.char 'x', label = "Reject", onPress = Reject } ] ] init
                                |> Query.find [ S.id "q-item-a1" ]
                                |> Event.simulate (press "x")
                                |> Event.expect (Reject "a1")
                        ]
                        ()
            , test "a row's checkbox is named by the title and is no tab stop" <|
                \_ ->
                    view [ Queue.selectable ] init
                        |> Query.find [ S.id "q-check-a2" ]
                        |> Query.has [ S.attribute (Html.Attributes.attribute "aria-label" "Order a2"), S.attribute (Html.Attributes.tabindex -1) ]
            , test "checking a row does not select it" <|
                \_ ->
                    after [ Queue.selectable ] [ S.id "q-check-a2" ] (Event.check True) init
                        |> Expect.all [ checked >> Expect.equal [ "a2" ], Queue.selected Ids.string >> Expect.equal (Just "a1") ]
            , test "x checks the focused row and unchecks it, whichever row is selected" <|
                \_ ->
                    let
                        x =
                            after [ Queue.selectable ] [ S.id "q-item-a2" ] (press "x")
                    in
                    Expect.equal ( [ "a2" ], [] ) ( init |> x |> checked, init |> x |> x |> checked )
            , test "the row says that it is checked, in both languages" <|
                \_ ->
                    let
                        describes settings state ids word =
                            view [ Queue.selectable, Queue.settings settings ] state
                                |> Expect.all
                                    [ Query.find [ S.id "q-item-a2" ] >> Query.has [ S.attribute (Html.Attributes.attribute "aria-describedby" ids) ]
                                    , Query.findAll [ S.id "q-checked-a2", S.containing [ S.text word ] ]
                                        >> Query.count
                                            (Expect.equal
                                                (if state == init then
                                                    0

                                                 else
                                                    1
                                                )
                                            )
                                    ]

                        withA2 =
                            Queue.setCheckedIds Ids.string [ "a2" ] init
                    in
                    Expect.all
                        [ \_ -> describes Settings.default init "q-summary-a2" "Checked"
                        , \_ -> describes Settings.default withA2 "q-checked-a2 q-summary-a2" "Checked"
                        , \_ -> describes (Settings.withLocale Locale.nb Settings.default) withA2 "q-checked-a2 q-summary-a2" "Avkrysset"
                        ]
                        ()
            , test "x is announced in a live region, until the user moves on" <|
                \_ ->
                    let
                        x =
                            after [ Queue.selectable ] [ S.id "q-item-a2" ] (press "x")

                        says settings text state =
                            view [ Queue.selectable, Queue.settings settings ] state
                                |> Query.find [ S.attribute (Html.Attributes.attribute "aria-live" "polite") ]
                                |> Query.has [ S.exactText text ]

                        norwegian =
                            Settings.withLocale Locale.nb Settings.default
                    in
                    Expect.all
                        [ says Settings.default ""
                        , x >> says Settings.default "Order a2 checked"
                        , x >> x >> says Settings.default "Order a2 unchecked"
                        , x >> says norwegian "Order a2 krysset av"
                        , x >> x >> says norwegian "Order a2 ikke krysset av"
                        , x >> after [ Queue.selectable ] [ S.id "q-item-a2" ] (press "ArrowDown") >> says Settings.default ""
                        , x >> Queue.setCheckedIds Ids.string [] >> says Settings.default ""
                        ]
                        init
            , test "x is reserved while the rows have checkboxes" <|
                \_ ->
                    view [ Queue.selectable, Queue.onKey [ { keys = Shortcut.char 'x', label = "Reject", onPress = Reject } ] ] init
                        |> Query.find [ S.class "klar-work-queue__help" ]
                        |> Expect.all [ Query.hasNot [ S.text "Reject" ], Query.has [ S.text " to check the row" ] ]
            , test "aria-keyshortcuts names x on every row, before the application's keys" <|
                \_ ->
                    let
                        rows =
                            view [ Queue.selectable, Queue.onKey [ { keys = Shortcut.enter, label = "Reject", onPress = Reject } ] ] init

                        named id value =
                            rows |> Query.find [ S.id id ] |> Query.has [ S.attribute (Html.Attributes.attribute "aria-keyshortcuts" value) ]
                    in
                    Expect.all [ \_ -> named "q-item-a1" "X Enter", \_ -> named "q-item-a2" "X" ] ()
            , test "Select all loaded checks every row and unchecks them" <|
                \_ ->
                    let
                        all =
                            tickAll [ Queue.selectable ] True init
                    in
                    Expect.equal ( loaded, [] ) ( checked all, checked (tickAll [ Queue.selectable ] False all) )
            , test "with some rows checked the box is mixed" <|
                \_ ->
                    init
                        |> Queue.setCheckedIds Ids.string [ "a1" ]
                        |> view [ Queue.selectable ]
                        |> Query.find [ S.class "klar-workbench__bar" ]
                        |> Query.has [ S.class "klar-check--indeterminate" ]
            , test "during a search it changes only the matching rows, and says so" <|
                \_ ->
                    let
                        attributes =
                            [ Queue.selectable, Queue.searchable ]

                        searched =
                            init
                                |> Queue.setCheckedIds Ids.string [ "b1" ]
                                |> after attributes [ S.id "q-search" ] (Event.input "a")
                                |> after attributes [ S.id "q-search" ] (Event.input "order a")
                    in
                    Expect.all
                        [ tickAll attributes True >> checked >> Expect.equal [ "a1", "a2", "b1" ]
                        , tickAll attributes True >> tickAll attributes False >> checked >> Expect.equal [ "b1" ]
                        , view attributes >> Query.has [ S.text "Select all shown" ]
                        ]
                        searched
            , test "a record that has left the items is not in the answer" <|
                \_ ->
                    init
                        |> Queue.setCheckedIds Ids.string [ "b1", "a1", "gone" ]
                        |> Expect.all
                            [ checked >> Expect.equal [ "a1", "b1" ]
                            , Queue.checkedIds Ids.string [ "a2", "b1" ] >> Expect.equal [ "b1" ]
                            ]
            , test "setCheckedIds [] clears, and the selected record stays" <|
                \_ ->
                    init
                        |> Queue.setCheckedIds Ids.string [ "a1" ]
                        |> Queue.setCheckedIds Ids.string []
                        |> Expect.all [ checked >> Expect.equal [], Queue.selected Ids.string >> Expect.equal (Just "a1") ]
            , test "in Norwegian" <|
                \_ ->
                    view [ Queue.selectable, Queue.settings (Settings.withLocale Locale.nb Settings.default) ] init
                        |> Query.has [ S.text "Velg alle innlastede", S.text " for å krysse av raden", S.text "Tilbake til listen" ]
            ]
        , describe "the pane of a narrow queue"
            [ test "starts with the list, also with a selection" <| \_ -> showsList init
            , test "choosing a row shows the detail" <| \_ -> showsDetail chosen
            , test "the arrow keys stay in the list" <|
                \_ ->
                    after [] [ S.id "q-item-a1" ] (press "ArrowDown") init
                        |> Expect.all [ showsList, Queue.selected Ids.string >> Expect.equal (Just "a2") ]
            , test "Back to the list shows the list and keeps the selection" <|
                \_ ->
                    after [] [ S.id "q-back" ] Event.click chosen
                        |> Expect.all [ showsList, Queue.selected Ids.string >> Expect.equal (Just "a2") ]
            , test "showDetail shows the detail of the selection, for an update that puts the focus in it itself" <|
                \_ ->
                    Queue.showDetail init
                        |> Expect.all [ showsDetail, Queue.selected Ids.string >> Expect.equal (Just "a1") ]
            , test "setSelected with a record keeps the pane, with Nothing it shows the list" <|
                \_ ->
                    Expect.all
                        [ Queue.setSelected Ids.string (Just "b1") >> showsDetail
                        , Queue.setSelected Ids.string Nothing >> showsList
                        ]
                        chosen
            ]
        ]
