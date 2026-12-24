module ApprovalFlowDueDateTest exposing (suite)

{-| Klar.ApprovalFlow.withDueDate (a deadline that is a day) and the ids of the decide
buttons, which name the opener of the application's dialog.
-}

import Expect
import Html exposing (Html)
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Support.FlowHtml as H
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


june17 : Date
june17 =
    Date.fromParts 2026 6 17 |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))


{-| A moment in UTC as milliseconds: 2026-06-17 at this hour, moved by whole hours.
-}
at : Int -> Settings
at hour =
    Settings.default |> Settings.withNow (Time.millisToPosix (1781654400000 + hour * 3600000))


step : ApprovalFlow.Step String
step =
    ApprovalFlow.step "Manager" ApprovalFlow.all (ApprovalFlow.approver "Ada" ApprovalFlow.pending) []


view : List (ApprovalFlow.Attribute String ()) -> List (ApprovalFlow.Step String) -> Html ()
view attributes steps =
    ApprovalFlow.view Avatar.entry attributes (ApprovalFlow.flow steps)


due : Settings -> Html ()
due settings =
    view [ ApprovalFlow.settings settings ] [ step |> ApprovalFlow.withDueDate june17 ]


overdue : List Selector.Selector
overdue =
    [ Selector.class "klar-approval__step--overdue" ]


deciding : List (ApprovalFlow.Attribute String ()) -> Html ()
deciding attributes =
    view
        ([ ApprovalFlow.viewer (Just "Ada"), ApprovalFlow.onApprove (), ApprovalFlow.onReturn (), ApprovalFlow.onReject () ] ++ attributes)
        [ step, step ]


suite : Test
suite =
    describe "Klar.ApprovalFlow, due days and button ids"
        [ describe "withDueDate"
            [ test "shows the date alone, with its machine-readable form" <|
                \_ ->
                    due (at 0)
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-approval__due" ]
                        |> Expect.all
                            [ Query.has [ Selector.text "Due " ]
                            , Query.find [ Selector.tag "time" ] >> Query.has [ Selector.exactText "2026-06-17", H.attr "datetime" "2026-06-17" ]
                            ]
            , test "in Norwegian" <|
                \_ ->
                    due (at 0 |> Settings.withLocale Locale.nb)
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-approval__due" ]
                        |> Query.has [ Selector.text "Frist ", Selector.exactText "17.06.2026" ]
            , test "the whole day counts: not overdue from its first hour to its last" <|
                \_ ->
                    Expect.all
                        [ \_ -> due (at 0) |> H.none overdue
                        , \_ -> due (at 23) |> H.none overdue
                        ]
                        ()
            , test "overdue from the day after, with the badge" <|
                \_ ->
                    Expect.all
                        [ H.count 1 overdue
                        , H.count 1 [ Selector.class "klar-approval__due--overdue" ]
                        , H.has [ Selector.text "Overdue" ]
                        ]
                        (due (at 24))
            , test "the day is the one of the zone: past midnight in Oslo while it is still the 17th in UTC" <|
                \_ ->
                    Expect.all
                        [ \_ -> due (at 23) |> H.none overdue
                        , \_ -> due (at 23 |> Settings.withZone (Time.customZone 120 [])) |> H.count 1 overdue
                        , \_ -> due (at 25 |> Settings.withZone (Time.customZone -240 [])) |> H.none overdue
                        ]
                        ()
            , test "nothing is overdue before the application has given the time" <|
                \_ -> due Settings.default |> H.none overdue
            , test "a waiting step shows its day and is never overdue" <|
                \_ ->
                    view [ ApprovalFlow.settings (at 48) ] [ step, step |> ApprovalFlow.withDueDate june17 ]
                        |> Expect.all [ H.none overdue, H.has [ Selector.text "2026-06-17" ] ]
            , test "of withDue and withDueDate the last one wins" <|
                \_ ->
                    let
                        morning =
                            Time.millisToPosix (1781654400000 + 8 * 3600000)
                    in
                    Expect.all
                        [ \_ -> view [ ApprovalFlow.settings (at 12) ] [ step |> ApprovalFlow.withDue morning |> ApprovalFlow.withDueDate june17 ] |> H.none overdue
                        , \_ -> view [ ApprovalFlow.settings (at 12) ] [ step |> ApprovalFlow.withDueDate june17 |> ApprovalFlow.withDue morning ] |> H.count 1 overdue
                        ]
                        ()
            ]
        , describe "ids of the decide buttons"
            [ test "each button has the id of the flow and its own word, once" <|
                \_ ->
                    deciding [ ApprovalFlow.id "leave-7" ]
                        |> Expect.all
                            [ H.inside [ Selector.id "leave-7-approve" ] [ Selector.tag "button", Selector.text "Approve" ]
                            , H.inside [ Selector.id "leave-7-return" ] [ Selector.tag "button", Selector.text "Return for changes" ]
                            , H.inside [ Selector.id "leave-7-reject" ] [ Selector.tag "button", Selector.text "Reject" ]
                            , H.count 3 [ Selector.tag "button" ]
                            ]
            , test "they stay while the decision is on its way" <|
                \_ -> deciding [ ApprovalFlow.id "leave-7", ApprovalFlow.deciding True ] |> H.count 1 [ Selector.id "leave-7-reject" ]
            , test "without an id on the flow, or with a blank one, the buttons have none" <|
                \_ ->
                    Expect.all
                        [ \_ -> deciding [] |> H.none [ Selector.id "-approve" ]
                        , \_ -> deciding [ ApprovalFlow.id "" ] |> H.none [ Selector.id "-approve" ]
                        , \_ -> deciding [] |> H.count 3 [ Selector.tag "button" ]
                        ]
                        ()
            ]
        ]
