module ApprovalFlowReturnTest exposing (suite)

{-| Klar.ApprovalFlow: a decision returned for changes (how it counts in a step and in
the flow, how it is shown, the "Return for changes" button) and a decision made by a
deputy ("Bo Berg for Ada Lund").
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Locale as Locale
import Klar.Settings as Settings
import Support.FlowHtml as H
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type Msg
    = Approve
    | Reject
    | Return


suite : Test
suite =
    describe "Klar.ApprovalFlow, returned for changes and deputies"
        [ returnDerivationTests
        , returnViewTests
        , deputyTests
        ]



-- HELPERS


type D
    = P
    | Y
    | N
    | R


decision : D -> ApprovalFlow.Decision
decision d =
    case d of
        P ->
            ApprovalFlow.pending

        Y ->
            ApprovalFlow.approved { at = Nothing, comment = Nothing }

        N ->
            ApprovalFlow.rejected { at = Nothing, comment = Nothing }

        R ->
            ApprovalFlow.returned { at = Nothing, comment = Just "Attach the receipt." }


{-| A step with the rule and the decisions; approver ids are the step number times
ten plus the place in the step.
-}
stepOf : Int -> ApprovalFlow.Quorum -> List D -> List (ApprovalFlow.Step Int)
stepOf index quorum decisions =
    case List.indexedMap (\place d -> ApprovalFlow.approver (index * 10 + place) (decision d)) decisions of
        first :: rest ->
            [ ApprovalFlow.step ("Step " ++ String.fromInt index) quorum first rest ]

        [] ->
            []


build : List ( ApprovalFlow.Quorum, List D ) -> ApprovalFlow.Flow Int
build specs =
    specs
        |> List.indexedMap (\index ( quorum, decisions ) -> stepOf index quorum decisions)
        |> List.concat
        |> ApprovalFlow.flow


type Status
    = Waiting
    | InProgress
    | Approved
    | Rejected
    | Returned
    | Skipped


stepStatus : ApprovalFlow.StepStatus -> Status
stepStatus s =
    if ApprovalFlow.stepIsWaiting s then
        Waiting

    else if ApprovalFlow.stepIsInProgress s then
        InProgress

    else if ApprovalFlow.stepIsApproved s then
        Approved

    else if ApprovalFlow.stepIsRejected s then
        Rejected

    else if ApprovalFlow.stepIsReturned s then
        Returned

    else
        Skipped


flowStatus : ApprovalFlow.Flow Int -> Status
flowStatus theFlow =
    let
        s =
            ApprovalFlow.status theFlow
    in
    if ApprovalFlow.isApproved s then
        Approved

    else if ApprovalFlow.isRejected s then
        Rejected

    else if ApprovalFlow.isReturned s then
        Returned

    else if ApprovalFlow.isInProgress s then
        InProgress

    else
        Waiting


statusesOf : List ( ApprovalFlow.Quorum, List D ) -> List Status
statusesOf specs =
    List.map stepStatus (ApprovalFlow.stepStatuses (build specs))


names : List ( Int, String )
names =
    [ ( 1, "Ada Lund" ), ( 2, "Bo Berg" ), ( 3, "Cy Dahl" ) ]


person : Int -> Avatar.Entry
person key =
    Avatar.entry
        (names
            |> List.filter (\( k, _ ) -> k == key)
            |> List.head
            |> Maybe.map Tuple.second
            |> Maybe.withDefault ("Approver " ++ String.fromInt key)
        )


viewIt : List (ApprovalFlow.Attribute Int Msg) -> ApprovalFlow.Flow Int -> Html Msg
viewIt =
    ApprovalFlow.view person


norwegian : ApprovalFlow.Attribute Int Msg
norwegian =
    ApprovalFlow.settings (Settings.withLocale Locale.nb Settings.default)


march12 : Time.Posix
march12 =
    Time.millisToPosix 1710252300000



-- RETURNED: THE DERIVATION


returnDerivationTests : Test
returnDerivationTests =
    describe "a return counts"
        [ test "one return in an open step returns the step, whatever the rule, and the later steps wait" <|
            \_ ->
                Expect.all
                    [ \_ -> statusesOf [ ( ApprovalFlow.all, [ R, P ] ), ( ApprovalFlow.all, [ P ] ) ] |> Expect.equal [ Returned, Waiting ]
                    , \_ -> statusesOf [ ( ApprovalFlow.any, [ R, P ] ) ] |> Expect.equal [ Returned ]
                    , \_ -> statusesOf [ ( ApprovalFlow.atLeast 2, [ Y, R, P ] ) ] |> Expect.equal [ Returned ]
                    , \_ -> statusesOf [ ( ApprovalFlow.all, [ Y, R ] ) ] |> Expect.equal [ Returned ]
                    ]
                    ()
        , test "a step that is met or failed is that, whatever else was returned" <|
            \_ ->
                Expect.all
                    [ \_ -> statusesOf [ ( ApprovalFlow.any, [ R, Y ] ) ] |> Expect.equal [ Approved ]
                    , \_ -> statusesOf [ ( ApprovalFlow.all, [ R, N ] ) ] |> Expect.equal [ Rejected ]
                    , \_ -> statusesOf [ ( ApprovalFlow.any, [ N, N ] ), ( ApprovalFlow.all, [ R ] ) ] |> Expect.equal [ Rejected, Skipped ]
                    ]
                    ()
        , test "the flow is returned, not rejected and not in progress; the current step is the returned one" <|
            \_ ->
                let
                    theFlow =
                        build [ ( ApprovalFlow.all, [ Y ] ), ( ApprovalFlow.any, [ R, P ] ), ( ApprovalFlow.all, [ P ] ) ]
                in
                Expect.all
                    [ \_ -> flowStatus theFlow |> Expect.equal Returned
                    , \_ -> ApprovalFlow.isRejected (ApprovalFlow.status theFlow) |> Expect.equal False
                    , \_ -> ApprovalFlow.isInProgress (ApprovalFlow.status theFlow) |> Expect.equal False
                    , \_ -> ApprovalFlow.currentStep theFlow |> Expect.equal (Just 1)
                    ]
                    ()
        , test "nobody is asked to decide while the item is with its author" <|
            \_ ->
                ApprovalFlow.pendingApprovers (build [ ( ApprovalFlow.all, [ R, P, P ] ) ])
                    |> Expect.equal []
        , test "a return on a step that waits is shown but does not count" <|
            \_ ->
                let
                    theFlow =
                        build [ ( ApprovalFlow.all, [ P ] ), ( ApprovalFlow.all, [ R ] ) ]
                in
                Expect.equal ( statusesOf [ ( ApprovalFlow.all, [ P ] ), ( ApprovalFlow.all, [ R ] ) ], flowStatus theFlow )
                    ( [ InProgress, Waiting ], InProgress )
        , test "a rejection anywhere that counts wins over a return: rejected before returned" <|
            \_ ->
                flowStatus (build [ ( ApprovalFlow.all, [ N ] ), ( ApprovalFlow.all, [ R ] ) ])
                    |> Expect.equal Rejected
        ]



-- RETURNED: THE VIEW


returnViewTests : Test
returnViewTests =
    let
        returnedFlow =
            ApprovalFlow.flow
                [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver 1 (decision Y)) []
                , ApprovalFlow.step "Finance"
                    ApprovalFlow.any
                    (ApprovalFlow.approver 2 (ApprovalFlow.returned { at = Just march12, comment = Just "Attach the receipt." }))
                    [ ApprovalFlow.approver 3 ApprovalFlow.pending ]
                , ApprovalFlow.step "Director" ApprovalFlow.all (ApprovalFlow.approver 4 ApprovalFlow.pending) []
                ]

        stepAt index html =
            html |> Query.fromHtml |> Query.findAll [ Selector.class "klar-approval__step" ] |> Query.index index
    in
    describe "a return is shown"
        [ test "the summary says it in words, with its own modifier, and is what the status region announces" <|
            \_ ->
                Expect.all
                    [ \_ -> viewIt [] returnedFlow |> H.inside [ Selector.class "klar-approval__summary" ] [ Selector.class "klar-approval__summary--returned", Selector.text "Returned for changes at step 2 (Finance)" ]
                    , \_ -> viewIt [] returnedFlow |> Query.fromHtml |> Query.children [] |> Query.first |> Query.has [ H.attr "role" "status", Selector.text "Returned for changes at step 2 (Finance)" ]
                    ]
                    ()
        , test "the step is current, returned in words, and the approver's comment is shown" <|
            \_ ->
                Expect.all
                    [ \_ -> viewIt [] returnedFlow |> stepAt 1 |> Query.has [ Selector.class "klar-approval__step--returned", Selector.class "klar-approval__step--current", H.attr "aria-current" "step" ]
                    , \_ -> viewIt [] returnedFlow |> stepAt 1 |> Query.find [ Selector.class "klar-approval__status" ] |> Query.has [ Selector.text "Returned for changes" ]
                    , \_ -> viewIt [] returnedFlow |> stepAt 1 |> Query.find [ Selector.class "klar-approval__person--returned" ] |> Query.has [ Selector.text "Returned for changes", Selector.text "Attach the receipt." ]
                    , \_ -> viewIt [] returnedFlow |> stepAt 1 |> Query.find [ Selector.class "klar-approval__person--idle" ] |> Query.has [ Selector.text "Waiting for changes" ]
                    , \_ -> viewIt [] returnedFlow |> stepAt 2 |> Query.has [ Selector.class "klar-approval__step--waiting", Selector.text "Waiting for step 2" ]
                    ]
                    ()
        , test "in Norwegian" <|
            \_ ->
                Expect.all
                    [ \_ -> viewIt [ norwegian ] returnedFlow |> H.inside [ Selector.class "klar-approval__summary" ] [ Selector.text "Sendt tilbake for endringer i steg 2 (Finance)" ]
                    , \_ -> viewIt [ norwegian ] returnedFlow |> H.has [ Selector.text "Venter på endringer" ]
                    ]
                    ()
        , test "no decide buttons on a returned step, even for an approver who has not decided" <|
            \_ ->
                viewIt [ ApprovalFlow.viewer (Just 3), ApprovalFlow.onApprove Approve, ApprovalFlow.onReject Reject, ApprovalFlow.onReturn Return ] returnedFlow
                    |> H.none [ Selector.tag "button" ]
        , test "onReturn adds a Return for changes button between Approve and Reject, which sends the message" <|
            \_ ->
                let
                    open =
                        build [ ( ApprovalFlow.all, [ P ] ) ]

                    html =
                        viewIt [ ApprovalFlow.viewer (Just 0), ApprovalFlow.onApprove Approve, ApprovalFlow.onReject Reject, ApprovalFlow.onReturn Return ] open

                    buttons =
                        html |> Query.fromHtml |> Query.findAll [ Selector.tag "button" ]
                in
                Expect.all
                    [ \_ -> buttons |> Query.count (Expect.equal 3)
                    , \_ -> buttons |> Query.index 1 |> Query.has [ Selector.text "Return for changes" ]
                    , \_ -> H.sends [ Selector.tag "button", Selector.containing [ Selector.text "Return for changes" ] ] ( "click", Encode.object [] ) html |> Expect.equal (Ok Return)
                    , \_ -> viewIt [ norwegian, ApprovalFlow.viewer (Just 0), ApprovalFlow.onReturn Return ] open |> H.has [ Selector.text "Send tilbake for endringer" ]
                    , \_ -> viewIt [ ApprovalFlow.viewer (Just 0), ApprovalFlow.onApprove Approve ] open |> H.count 1 [ Selector.tag "button" ]
                    ]
                    ()
        , test "the Return button is busy like the others while a decision is on its way" <|
            \_ ->
                viewIt [ ApprovalFlow.viewer (Just 0), ApprovalFlow.onReturn Return, ApprovalFlow.deciding True ] (build [ ( ApprovalFlow.all, [ P ] ) ])
                    |> H.count 1 [ Selector.tag "button", H.attr "aria-busy" "true" ]
        ]



-- DEPUTIES


deputyTests : Test
deputyTests =
    let
        byDeputy d =
            ApprovalFlow.flow
                [ ApprovalFlow.step "Team lead"
                    ApprovalFlow.all
                    (ApprovalFlow.approver 1 d |> ApprovalFlow.decidedBy 2)
                    [ ApprovalFlow.approver 3 ApprovalFlow.pending ]
                ]

        approvedByBo =
            byDeputy (decision Y)

        nameOf html =
            html |> Query.fromHtml |> Query.findAll [ Selector.class "klar-approval__name" ] |> Query.first
    in
    describe "a decision made for someone else"
        [ test "reads Bo Berg for Ada Lund, as the visible text and its title" <|
            \_ ->
                Expect.all
                    [ \_ -> viewIt [] approvedByBo |> nameOf |> Query.has [ Selector.text "Bo Berg for Ada Lund", Selector.attribute (Attr.title "Bo Berg for Ada Lund") ]
                    , \_ -> viewIt [ norwegian ] approvedByBo |> nameOf |> Query.has [ Selector.text "Bo Berg på vegne av Ada Lund" ]
                    ]
                    ()
        , test "counts as the approver's decision: Ada's seat is decided, Cy still has to decide" <|
            \_ ->
                Expect.all
                    [ \_ -> ApprovalFlow.pendingApprovers approvedByBo |> Expect.equal [ 3 ]
                    , \_ -> ApprovalFlow.status (byDeputy (decision Y)) |> Expect.equal (ApprovalFlow.status (ApprovalFlow.flow [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver 1 (decision Y)) [ ApprovalFlow.approver 3 ApprovalFlow.pending ] ]))
                    , \_ -> flowStatus (byDeputy (decision N)) |> Expect.equal Rejected
                    , \_ -> flowStatus (byDeputy (decision R)) |> Expect.equal Returned
                    ]
                    ()
        , test "is shown on every kind of decision, and on a pending seat" <|
            \_ ->
                Expect.all
                    [ \_ -> viewIt [] (byDeputy (decision R)) |> nameOf |> Query.has [ Selector.text "Bo Berg for Ada Lund" ]
                    , \_ -> viewIt [] (byDeputy (decision N)) |> nameOf |> Query.has [ Selector.text "Bo Berg for Ada Lund" ]
                    , \_ -> viewIt [] (byDeputy ApprovalFlow.pending) |> nameOf |> Query.has [ Selector.text "Bo Berg for Ada Lund" ]
                    ]
                    ()
        , test "a deputy who is the viewer gets the decide buttons for a pending seat, and only then" <|
            \_ ->
                let
                    attrs =
                        [ ApprovalFlow.viewer (Just 2), ApprovalFlow.onApprove Approve, ApprovalFlow.onReject Reject, ApprovalFlow.onReturn Return ]
                in
                Expect.all
                    [ \_ -> viewIt attrs (byDeputy ApprovalFlow.pending) |> H.count 3 [ Selector.tag "button" ]
                    , \_ -> viewIt attrs approvedByBo |> H.none [ Selector.tag "button" ]
                    , \_ -> ApprovalFlow.pendingApprovers (byDeputy ApprovalFlow.pending) |> Expect.equal [ 1, 3 ]
                    ]
                    ()
        , test "(you) follows the name of the viewer, the deputy's or the seat's" <|
            \_ ->
                Expect.all
                    [ \_ -> viewIt [ ApprovalFlow.viewer (Just 2) ] approvedByBo |> nameOf |> Query.has [ Selector.text "Bo Berg", Selector.text "(you)", Selector.text " for Ada Lund" ]
                    , \_ -> viewIt [ ApprovalFlow.viewer (Just 1) ] approvedByBo |> nameOf |> Query.has [ Selector.text "Bo Berg for Ada Lund", Selector.text "(you)" ]
                    , \_ -> viewIt [ ApprovalFlow.viewer (Just 2) ] approvedByBo |> nameOf |> Query.has [ Selector.attribute (Attr.title "Bo Berg for Ada Lund") ]
                    ]
                    ()
        , test "a return on a step that was decided anyway is drawn muted, with its words" <|
            \_ ->
                viewIt [] (build [ ( ApprovalFlow.any, [ R, Y ] ) ])
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-approval__person" ]
                    |> Query.first
                    |> Query.has [ Selector.class "klar-approval__person--idle", Selector.text "Returned for changes" ]
        , test "a deputy who is the approver changes nothing" <|
            \_ ->
                viewIt [] (ApprovalFlow.flow [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver 1 (decision Y) |> ApprovalFlow.decidedBy 1) [] ])
                    |> nameOf
                    |> Query.hasNot [ Selector.text " for " ]
        , test "the deputy looking at the flow is marked (you)" <|
            \_ ->
                viewIt [ ApprovalFlow.viewer (Just 2) ] approvedByBo
                    |> nameOf
                    |> Query.has [ Selector.text "(you)" ]
        ]
