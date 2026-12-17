module StateMachineNoCurrentTest exposing (suite)

{-| `StateMachine.noCurrent` draws the whole machine with no state as the current
one: no marker, no `aria-current`, no status line, every event button disabled;
terminal states are still marked, in both languages.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.StateMachine as Machine
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


type Event
    = Start
    | Finish


type Msg
    = Send Event


machine : Machine.Machine String Event
machine =
    { states =
        [ { id = "open", label = "Open", terminal = False }
        , { id = "doing", label = "Doing", terminal = False }
        , { id = "done", label = "Done", terminal = True }
        ]
    , transitions =
        [ { from = "open", to = "doing", event = Start, label = "Start" }
        , { from = "doing", to = "done", event = Finish, label = "Finish" }
        ]
    , current = "open"
    }


diagram : Locale -> List (Machine.Attribute Event Msg) -> Html Msg
diagram locale attrs =
    Machine.view (Machine.settings (Settings.withLocale locale Settings.default) :: Machine.onTransition Send :: attrs) machine


suite : Test
suite =
    describe "StateMachine noCurrent"
        [ test "by default the current state is marked and its event is enabled" <|
            \_ ->
                diagram Locale.en []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-state-machine__state--current" ] >> Query.count (Expect.equal 1)
                        , Query.has [ S.text "Current state: Open" ]
                        , Query.findAll [ S.tag "button", S.disabled False ] >> Query.count (Expect.equal 1)
                        ]
        , test "with noCurrent no state is current and no event is enabled (English)" <|
            \_ ->
                diagram Locale.en [ Machine.noCurrent ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-state-machine__state--current" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ S.attribute (Attr.attribute "aria-current" "step") ] >> Query.count (Expect.equal 0)
                        , Query.hasNot [ S.text "Current state" ]

                        -- the live region stays, empty, so a later state is announced
                        , Query.findAll [ S.attribute (Attr.attribute "role" "status") ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.attribute (Attr.attribute "role" "status") ] >> Query.hasNot [ S.text "Open" ]
                        , Query.findAll [ S.tag "button" ] >> Query.count (Expect.equal 2)
                        , Query.findAll [ S.tag "button", S.disabled False ] >> Query.count (Expect.equal 0)
                        , Query.has [ S.text "Terminal" ]
                        ]
        , test "with noCurrent no state is current (Norwegian)" <|
            \_ ->
                diagram Locale.nb [ Machine.noCurrent ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ S.text "Gjeldende tilstand" ]
                        , Query.has [ S.text "Sluttilstand" ]
                        , Query.has [ S.attribute (Attr.attribute "aria-label" "Tilstandsmaskin") ]
                        ]
        ]
