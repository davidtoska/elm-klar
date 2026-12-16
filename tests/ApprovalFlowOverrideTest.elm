module ApprovalFlowOverrideTest exposing (suite)

{-| Klar.ApprovalFlow: a step settled by an override (`overriddenBy`, how it counts and
how it is shown and announced) and a step with no named approver (a role as the seat).
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Locale as Locale
import Klar.Settings as Settings
import Support.FlowHtml as H
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Approve
    | Reject


suite : Test
suite =
    describe "Klar.ApprovalFlow, overrides and steps without a named approver"
        [ overrideDerivationTests
        , overrideViewTests
        , roleSeatTests
        ]



-- HELPERS


type Seat
    = Person Int
    | RoleSeat String


person : Seat -> Avatar.Entry
person seat =
    case seat of
        Person 1 ->
            Avatar.entry "Ada Lund"

        Person 2 ->
            Avatar.entry "Bo Berg"

        Person 9 ->
            Avatar.entry "Hanne Hval"

        Person n ->
            Avatar.entry ("Person " ++ String.fromInt n)

        RoleSeat name ->
            Avatar.entry name


viewIt : List (ApprovalFlow.Attribute Seat Msg) -> ApprovalFlow.Flow Seat -> Html Msg
viewIt =
    ApprovalFlow.view person


norwegian : ApprovalFlow.Attribute Seat Msg
norwegian =
    ApprovalFlow.settings (Settings.withLocale Locale.nb Settings.default)


yes : ApprovalFlow.Decision
yes =
    ApprovalFlow.approved { at = Nothing, comment = Nothing }


no : ApprovalFlow.Decision
no =
    ApprovalFlow.rejected { at = Nothing, comment = Just "Outside the policy." }


back : ApprovalFlow.Decision
back =
    ApprovalFlow.returned { at = Nothing, comment = Nothing }


{-| A team lead step where Ada and Bo must both approve, then a director step.
-}
twoSteps : ApprovalFlow.Decision -> ApprovalFlow.Decision -> (ApprovalFlow.Step Seat -> ApprovalFlow.Step Seat) -> ApprovalFlow.Flow Seat
twoSteps ada bo change =
    ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver (Person 1) ada) [ ApprovalFlow.approver (Person 2) bo ]
            |> change
        , ApprovalFlow.step "Director" ApprovalFlow.all (ApprovalFlow.approver (Person 3) ApprovalFlow.pending) []
        ]


statusName : ApprovalFlow.StepStatus -> String
statusName s =
    if ApprovalFlow.stepIsWaiting s then
        "waiting"

    else if ApprovalFlow.stepIsInProgress s then
        "in progress"

    else if ApprovalFlow.stepIsApproved s then
        "approved"

    else if ApprovalFlow.stepIsRejected s then
        "rejected"

    else if ApprovalFlow.stepIsReturned s then
        "returned"

    else
        "skipped"


statuses : ApprovalFlow.Flow Seat -> List String
statuses theFlow =
    List.map statusName (ApprovalFlow.stepStatuses theFlow)


{-| The flow's own status region (the first child of the root) says this.
-}
announced : String -> Html Msg -> Expect.Expectation
announced text html =
    html
        |> Query.fromHtml
        |> Query.findAll [ H.attr "role" "status" ]
        |> Query.first
        |> Query.has [ Selector.text text ]


overrideRow : Html Msg -> Query.Single Msg
overrideRow html =
    html
        |> Query.fromHtml
        |> Query.findAll [ Selector.tag "li", Selector.class "klar-approval__step" ]
        |> Query.first
        |> Query.findAll [ Selector.class "klar-approval__person" ]
        |> Query.index 2



-- OVERRIDES: THE DERIVATION


overrideDerivationTests : Test
overrideDerivationTests =
    describe "an override settles the step whatever its rule"
        [ test "an approving override approves an all step with a pending approver" <|
            \_ ->
                twoSteps yes ApprovalFlow.pending (ApprovalFlow.overriddenBy (Person 9) yes)
                    |> statuses
                    |> Expect.equal [ "approved", "in progress" ]
        , test "a rejecting override rejects a step its approvers approved, and the rest is not reached" <|
            \_ ->
                twoSteps yes yes (ApprovalFlow.overriddenBy (Person 9) no)
                    |> statuses
                    |> Expect.equal [ "rejected", "skipped" ]
        , test "a returning override returns the step" <|
            \_ ->
                Expect.all
                    [ \f -> statuses f |> Expect.equal [ "returned", "waiting" ]
                    , \f -> ApprovalFlow.isReturned (ApprovalFlow.status f) |> Expect.equal True
                    ]
                    (twoSteps ApprovalFlow.pending ApprovalFlow.pending (ApprovalFlow.overriddenBy (Person 9) back))
        , test "a pending override is no override, and the last one wins" <|
            \_ ->
                Expect.all
                    [ \_ -> twoSteps yes ApprovalFlow.pending (ApprovalFlow.overriddenBy (Person 9) ApprovalFlow.pending) |> statuses |> Expect.equal [ "in progress", "waiting" ]
                    , \_ -> twoSteps yes yes (ApprovalFlow.overriddenBy (Person 9) no >> ApprovalFlow.overriddenBy (Person 9) ApprovalFlow.pending) |> statuses |> Expect.equal [ "approved", "in progress" ]
                    , \_ -> twoSteps yes yes (ApprovalFlow.overriddenBy (Person 9) no >> ApprovalFlow.overriddenBy (Person 9) yes) |> statuses |> Expect.equal [ "approved", "in progress" ]
                    ]
                    ()
        , test "an override on a step that waits does not count" <|
            \_ ->
                ApprovalFlow.flow
                    [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver (Person 1) ApprovalFlow.pending) []
                    , ApprovalFlow.step "Director" ApprovalFlow.all (ApprovalFlow.approver (Person 3) ApprovalFlow.pending) []
                        |> ApprovalFlow.overriddenBy (Person 9) no
                    ]
                    |> statuses
                    |> Expect.equal [ "in progress", "waiting" ]
        , test "the person who overrode is not an approver, and nobody is pending on a settled step" <|
            \_ ->
                Expect.all
                    [ \_ -> twoSteps ApprovalFlow.pending ApprovalFlow.pending (ApprovalFlow.overriddenBy (Person 9) yes) |> ApprovalFlow.pendingApprovers |> Expect.equal [ Person 3 ]
                    , \_ -> twoSteps ApprovalFlow.pending ApprovalFlow.pending (ApprovalFlow.overriddenBy (Person 9) no) |> ApprovalFlow.pendingApprovers |> Expect.equal []
                    ]
                    ()
        ]



-- OVERRIDES: THE VIEW


overrideViewTests : Test
overrideViewTests =
    let
        rejectedByHr =
            twoSteps yes ApprovalFlow.pending (ApprovalFlow.overriddenBy (Person 9) no)
    in
    describe "an override is shown and announced as one"
        [ test "the person who overrode has a line of their own with the Override mark, the decision and the reason" <|
            \_ ->
                viewIt [] rejectedByHr
                    |> overrideRow
                    |> Query.has
                        [ Selector.class "klar-approval__person--rejected"
                        , Selector.text "Hanne Hval"
                        , Selector.text "Override"
                        , Selector.text "Rejected"
                        , Selector.text "Outside the policy."
                        , Selector.containing [ Selector.class "klar-approval__name", Selector.attribute (Attr.title "Hanne Hval") ]
                        ]
        , test "the step says Decided by override, and the pending approver is not needed" <|
            \_ ->
                Expect.all
                    [ \html -> html |> H.has [ Selector.text "Decided by override" ]
                    , \html ->
                        html
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.class "klar-approval__decision" ]
                            |> Query.index 1
                            |> Query.has [ Selector.text "Not needed" ]
                    ]
                    (viewIt [] rejectedByHr)
        , test "the status line says the flow was rejected by override" <|
            \_ ->
                viewIt [] rejectedByHr
                    |> announced "Rejected at step 1 (Team lead), by override"
        , test "the Override mark sits beside the name, not inside the truncated name" <|
            \_ ->
                Expect.all
                    [ \row -> row |> Query.find [ Selector.class "klar-approval__name" ] |> Query.hasNot [ Selector.text "Override" ]
                    , \row -> row |> Query.children [ Selector.class "klar-badge" ] |> Query.count (Expect.equal 1)
                    ]
                    (viewIt [] rejectedByHr |> overrideRow)
        , test "a returning override returns the step: the pending approvers wait for changes, and it is announced" <|
            \_ ->
                let
                    html =
                        viewIt [] (twoSteps yes ApprovalFlow.pending (ApprovalFlow.overriddenBy (Person 9) back))
                in
                Expect.all
                    [ \_ ->
                        html
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.class "klar-approval__decision" ]
                            |> Query.index 1
                            |> Query.has [ Selector.text "Waiting for changes" ]
                    , \_ -> overrideRow html |> Query.has [ Selector.class "klar-approval__person--returned", Selector.text "Returned for changes" ]
                    , \_ -> html |> announced "Returned for changes at step 1 (Team lead), by override"
                    ]
                    ()
        , test "an override approves an any step whose approver rejected, and the rejection stays visible" <|
            \_ ->
                let
                    theFlow =
                        ApprovalFlow.flow
                            [ ApprovalFlow.step "Finance" ApprovalFlow.any (ApprovalFlow.approver (Person 1) no) []
                                |> ApprovalFlow.overriddenBy (Person 9) yes
                            ]

                    html =
                        viewIt [] theFlow
                in
                Expect.all
                    [ \_ -> statuses theFlow |> Expect.equal [ "approved" ]
                    , \_ -> html |> H.count 1 [ Selector.class "klar-approval__person--rejected", Selector.containing [ Selector.text "Ada Lund" ] ]
                    , \_ -> html |> H.count 1 [ Selector.class "klar-approval__person--approved", Selector.containing [ Selector.text "Hanne Hval" ] ]
                    , \_ -> html |> announced "Approved, by override"
                    , \_ -> viewIt [ norwegian ] theFlow |> announced "Godkjent, ved overstyring"
                    ]
                    ()
        , test "an approved flow whose last step was not overridden is announced plainly" <|
            \_ ->
                ApprovalFlow.flow
                    [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver (Person 1) ApprovalFlow.pending) []
                        |> ApprovalFlow.overriddenBy (Person 9) yes
                    , ApprovalFlow.step "Director" ApprovalFlow.all (ApprovalFlow.approver (Person 3) yes) []
                    ]
                    |> viewIt []
                    |> Query.fromHtml
                    |> Query.findAll [ H.attr "role" "status" ]
                    |> Query.first
                    |> Query.hasNot [ Selector.text "by override" ]
        , test "in Norwegian" <|
            \_ ->
                Expect.all
                    [ \html -> html |> H.has [ Selector.text "Overstyring" ]
                    , \html -> html |> H.has [ Selector.text "Avgjort ved overstyring" ]
                    , \html -> html |> announced "Avvist i steg 1 (Team lead), ved overstyring"
                    ]
                    (viewIt [ norwegian ] rejectedByHr)
        , test "an override on a step that waits is drawn muted and not announced" <|
            \_ ->
                let
                    html =
                        ApprovalFlow.flow
                            [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver (Person 1) ApprovalFlow.pending) []
                            , ApprovalFlow.step "Director" ApprovalFlow.all (ApprovalFlow.approver (Person 3) ApprovalFlow.pending) []
                                |> ApprovalFlow.overriddenBy (Person 9) no
                            ]
                            |> viewIt []
                in
                Expect.all
                    [ \_ -> html |> H.count 1 [ Selector.class "klar-approval__person--idle", Selector.containing [ Selector.text "Hanne Hval" ] ]
                    , \_ -> html |> H.hasNot [ Selector.text "Decided by override" ]
                    , \_ -> html |> H.hasNot [ Selector.text ", by override" ]
                    ]
                    ()
        , test "the viewer who overrode is marked (you) and gets no buttons" <|
            \_ ->
                let
                    html =
                        viewIt [ ApprovalFlow.viewer (Just (Person 9)), ApprovalFlow.onApprove Approve, ApprovalFlow.onReject Reject ]
                            (twoSteps yes yes (ApprovalFlow.overriddenBy (Person 9) no))
                in
                Expect.all
                    [ \_ -> overrideRow html |> Query.has [ Selector.text "(you)" ]
                    , \_ -> html |> H.none [ Selector.tag "button" ]
                    ]
                    ()
        ]



-- NO NAMED APPROVER


roleSeatTests : Test
roleSeatTests =
    let
        anyHr =
            ApprovalFlow.flow
                [ ApprovalFlow.step "HR" ApprovalFlow.any (ApprovalFlow.approver (RoleSeat "Any HR manager") ApprovalFlow.pending) [] ]
    in
    describe "a step whose seat is a role"
        [ test "is drawn with the role's name and Pending" <|
            \_ ->
                Expect.all
                    [ \html -> html |> H.inside [ Selector.class "klar-approval__name" ] [ Selector.text "Any HR manager" ]
                    , \html -> html |> H.has [ Selector.text "Pending" ]
                    ]
                    (viewIt [] anyHr)
        , test "is in progress, with the role as the pending approver" <|
            \_ ->
                Expect.all
                    [ \f -> statuses f |> Expect.equal [ "in progress" ]
                    , \f -> ApprovalFlow.pendingApprovers f |> Expect.equal [ RoleSeat "Any HR manager" ]
                    ]
                    anyHr
        , test "a viewer given as the role gets the buttons" <|
            \_ ->
                viewIt [ ApprovalFlow.viewer (Just (RoleSeat "Any HR manager")), ApprovalFlow.onApprove Approve ] anyHr
                    |> H.count 1 [ Selector.tag "button" ]
        , test "an override settles a step nobody was named on" <|
            \_ ->
                ApprovalFlow.flow
                    [ ApprovalFlow.step "HR" ApprovalFlow.any (ApprovalFlow.approver (RoleSeat "Any HR manager") ApprovalFlow.pending) []
                        |> ApprovalFlow.overriddenBy (Person 9) yes
                    ]
                    |> ApprovalFlow.status
                    |> ApprovalFlow.isApproved
                    |> Expect.equal True
        ]
