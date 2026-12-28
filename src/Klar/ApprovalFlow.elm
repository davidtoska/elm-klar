module Klar.ApprovalFlow exposing
    ( view, viewRemote
    , Flow, flow, Step, step, withDue, withDueDate, overriddenBy, Quorum, all, any, atLeast
    , Approver, approver, decidedBy, Decision, pending, approved, rejected, returned
    , Status, status, isInProgress, isApproved, isRejected, isReturned
    , StepStatus, stepStatuses, stepIsWaiting, stepIsInProgress, stepIsApproved, stepIsRejected, stepIsReturned, stepIsSkipped
    , currentStep, pendingApprovers
    , Attribute, viewer, onApprove, onReject, onReturn, deciding, settings, horizontal, headingLevel, ariaLabel, onRetry, id
    )

{-| The approval process of one item: an ordered list of steps, each with one or
several approvers and a decision from each, and where the item stands.

Use when: an invoice, a credit note or a request needs sign-off and the page shows who has decided and who is next.
Do not use when: only a history of what happened is shown, use `Klar.Timeline`, or the steps of a wizard, use `Klar.Stepper`.

    import Klar
    import Klar.ApprovalFlow as ApprovalFlow
    import Klar.Avatar as Avatar
    import Klar.Locale as Locale
    import Klar.Remote as Remote
    import Klar.Theme exposing (Tone(..))
    import Klar.Toast as Toast

    -- model
    { approval : Remote Approval -- the decisions, from your server
    , deciding : Bool -- a decision is on its way
    , toasts : Toast.State Msg
    }

    -- update
    Approve ->
        ( { model | deciding = True }, Backend.approve model.creditNote DecisionSent )

    DecisionSent (Err problem) ->
        -- not recorded: the buttons stay, with the focus on them, so the viewer can try again
        let
            ( toasts, cmd ) =
                Toast.push [ Toast.tone Danger, Toast.key "approval", Toast.title "Your decision was not saved", Toast.message (Remote.title Locale.en problem) ] model.toasts
        in
        ( { model | deciding = False, toasts = toasts }, Cmd.map ToastMsg cmd )

    DecisionSent (Ok ()) ->
        -- recorded: the buttons stay busy until the flow is reloaded, then leave with the
        -- decision, so the flow takes the focus
        ( { model | approval = Remote.refresh model.approval }
        , Cmd.batch [ Backend.loadApproval model.creditNote ApprovalLoaded, Klar.focus "credit-note-approval" NoOp ]
        )

    ApprovalLoaded result ->
        ( { model | deciding = False, approval = Remote.refreshWith model.approval result model.now }, Cmd.none )

    -- view
    ApprovalFlow.viewRemote personOf
        [ ApprovalFlow.id "credit-note-approval"
        , ApprovalFlow.viewer (Just model.me)
        , ApprovalFlow.onApprove Approve
        , ApprovalFlow.onReject AskWhyRejected
        , ApprovalFlow.deciding model.deciding
        , ApprovalFlow.onRetry ReloadApproval
        , ApprovalFlow.settings model.settings
        ]
        (Remote.map (creditNoteFlow model.deadline) model.approval)

    -- your decisions, in the shape of the flow (decisionOf turns a stored answer into a Decision)
    creditNoteFlow : Time.Posix -> Approval -> ApprovalFlow.Flow UserId
    creditNoteFlow deadline approval =
        ApprovalFlow.flow
            [ ApprovalFlow.step "Team lead"
                ApprovalFlow.all
                (ApprovalFlow.approver ada (decisionOf approval ada))
                []
            , ApprovalFlow.step "Finance"
                ApprovalFlow.any
                (ApprovalFlow.approver grace (decisionOf approval grace))
                [ ApprovalFlow.approver alan (decisionOf approval alan) ]
                |> ApprovalFlow.withDue deadline
            , ApprovalFlow.step "Director"
                ApprovalFlow.all
                (ApprovalFlow.approver edsger (decisionOf approval edsger))
                []
            ]

    decisionOf : Approval -> UserId -> ApprovalFlow.Decision
    decisionOf approval who =
        case Approval.answerOf who approval of
            Just answer ->
                if answer.approved then
                    ApprovalFlow.approved { at = Just answer.at, comment = answer.comment }

                else
                    ApprovalFlow.rejected { at = Just answer.at, comment = answer.comment }

            Nothing ->
                ApprovalFlow.pending

    -- who is shown how
    personOf : UserId -> Avatar.Entry
    personOf id =
        Avatar.entry (User.name id) |> Avatar.withImage (User.pictureUrl id)

Use it on the page of an invoice, a credit note, a purchase request or a change
that needs sign-off. It shows the process; it does not run it: your server
decides who may decide and records the decisions, and you give the decisions back
as data. For a history of what happened, with no rules, see
[Klar.Timeline](Klar-Timeline); for the steps of a wizard the user fills in
himself, [Klar.Stepper](Klar-Stepper).

**The status is derived, never given.** Where a step stands and where the whole
flow stands follow from the decisions and the rules, in one place, so a screen
cannot contradict its own data. The steps are taken in order:

  - A step is met when its `Quorum` is satisfied: with `all` every approver
    approved, with `any` at least one did, with `atLeast 2` two did. It fails when it
    can no longer be met: with `all` as soon as one approver rejected, with `any` when
    all of them did, with `atLeast 2` when so many rejected that two cannot approve.
    A rejection in an `all` step wins over approvals; an approval in an `any` step
    wins over rejections.
  - Going from the first step, the steps that are met are approved. The first step
    that is neither met nor failed is in progress and the steps after it wait. The
    first step that failed is rejected and the steps after it are skipped ("Not
    reached"): nobody is asked once the flow is rejected.
  - A step that is neither met nor failed but where an approver returned the item
    for changes (`returned`) is returned: one return is enough, whatever the rule,
    because the item goes back to its author and nobody can decide on it until it
    is sent again. The steps after it wait. A step that is met or failed is that,
    whatever else was returned.
  - A decision recorded on a step that waits or is skipped is shown, but it does
    not count: the order of the steps is respected.
  - The flow is rejected when a step is, returned for changes when a step is
    returned, approved when every step is (a flow without steps requires nothing
    and counts as approved) and in progress otherwise. A flow is never "waiting" or
    "skipped": those are states of a step.

`status`, `stepStatuses`, `currentStep` and `pendingApprovers` give you the same
answers the viewer draws, for a list of requests, a badge or a check on the server:

    if ApprovalFlow.isApproved (ApprovalFlow.status flow) then
        shipOrder

Both kinds of status are opaque and asked with `isApproved`, `stepIsSkipped` and
the like, so that states such as "withdrawn" can be added without breaking an
application.

**Returned for changes.** Besides approving and rejecting, an approver can send
the item back to its author (`returned`, offered to the viewer with `onReturn`).
The item is not rejected: it waits for the author to change it and send it again.
The step and the flow say "Returned for changes" with an icon of their own, the
comment says what to change, nobody is asked to decide (`pendingApprovers` is
empty) and `isReturned` is true. Your server should refuse decisions on a returned
item until it is sent again, so the data and the screen agree. When the author
sends it again, your server starts a new round: give the flow its new decisions
(usually all `pending` again) and show the earlier rounds, if you keep them, with
[Klar.Timeline](Klar-Timeline).

    ApprovalFlow.approver grace (ApprovalFlow.returned { at = Just time, comment = Just "Attach the receipt." })

**Deputies.** When someone acts on behalf of an approver (a deputy or substitute),
keep the approver as the seat of the step and name the deputy with `decidedBy`: the
person reads "Bo Berg for Ada Lund", on the screen and for a screen reader, and the
step counts the decision as Ada's. While Ada's seat is pending, a `viewer` who is
her deputy gets the decide buttons, as Ada would.

    ApprovalFlow.approver ada (ApprovalFlow.approved { at = Just time, comment = Nothing })
        |> ApprovalFlow.decidedBy bo

**Overrides.** When someone with the authority settles a step in place of its approvers
(an HR override, an administrator), give the step that decision with `overriddenBy`: the
step is approved, rejected or returned as the override says, whatever its rule, and the
person shows on a line of their own with an "Override" mark and the reason. A deputy's
decision counts as one approver's; an override decides the step.

    ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver ada ApprovalFlow.pending) []
        |> ApprovalFlow.overriddenBy hanne (ApprovalFlow.rejected { at = Just time, comment = Just "Outside the policy." })

**No named approver.** A step that any member of a role may decide ("Any HR manager"), or
whose approver is not assigned yet, still has a seat: make your approver type able to name
a role, and show the role's name in the function you give `view`.

    type Seat
        = Person UserId
        | RoleSeat String -- "Any HR manager", "Not assigned yet"

    ApprovalFlow.step "HR" ApprovalFlow.any (ApprovalFlow.approver (RoleSeat "Any HR manager") ApprovalFlow.pending) []

On the step being decided the seat reads "Any HR manager" and "Pending" (on other steps
"Not asked yet" or "Not reached", like any approver). Once someone has decided, give the
step that person in place of the role (`approver (Person grace) (approved ...)`). See
`approver` for who gets the buttons.

**What is shown.** The steps form an ordered list, connected by a line. Each step
shows its title as a heading (`headingLevel`, `h3` by default), its status as an icon
and in words (never in colour alone), its rule ("All must approve", "Any one of 2 must
approve", "1 of 2 approved"), its approvers with their decision, the time and the comment,
and when it is due. Only the approvers of the step being decided are "Pending": on a step that
is decided the others are "Not needed", on a step that waits they are "Not asked yet", and
on a step that is not reached "Not reached". The current step is marked with
`aria-current="step"` and drawn stronger. A line above the steps says where the flow stands,
with how far the current step is ("In progress: step 2 of 3 (Finance), 1 of 2 approved"),
and is a polite live region, so every decision that arrives while the page is open is
announced. The layout is vertical, or `horizontal` for a wide, short strip, which can be
scrolled with the keyboard. A person listed twice in a step counts once: the first entry
is kept.

**Overdue.** Give the step a due time (`withDue`) or a due day (`withDueDate`) and the
flow the `settings` with the time now (`Settings.withNow`), and an unfinished current step
past its due time, or on a day after its due day, says "Overdue". The component never reads the clock itself: keep the settings in your model
and update the time, for example with `Time.every`.

**Deciding.** When `viewer` is one of the approvers who still has to decide on the
current step (or their deputy, see `decidedBy`), the step shows "Approve", "Return
for changes" and "Reject" buttons, as far as you gave `onApprove`, `onReturn` and
`onReject`. They only send your message: the dialog that asks for the reason, the
request to the server and the new decision are yours. The reject message is the place
to ask why, and the return message the place to ask what should change; when the
answer comes back, put it in the decision (`rejected { at = ..., comment = ... }`,
`returned { at = ..., comment = ... }`). While the
request is on its way say `deciding True`: the buttons show that they are busy, keep the
focus and cannot send the decision twice (a refresh of the flow does not make them busy).
When the answer is an error, set `deciding False` and say what went wrong (a toast): the
buttons are still there with the focus on them, so the viewer can try again. When it is a
success, reload the flow: the buttons leave with the new decision, and the focus with them
(it would fall to the page body and a screen reader would say nothing), so give the flow an
`id` and call `Klar.focus` with it in the same `update`.

With an `id` on the flow the buttons have ids of their own: `<id>-approve`, `<id>-return`
and `<id>-reject`. Name the one that was pressed as the opener of the dialog that asks for
the reason ([Klar.ConfirmDialog](Klar-ConfirmDialog), [Klar.Modal](Klar-Modal)), so that
Cancel and Escape give the focus back to it. (When the decision is sent, the buttons go
away: focus the flow, as above.)

    -- ApprovalFlow.id "credit-note-approval", ApprovalFlow.onReject AskWhyRejected
    AskWhyRejected ->
        let
            ( dialog, cmd ) =
                ConfirmDialog.open "credit-note-approval-reject" model.rejectDialog
        in
        ( { model | rejectDialog = dialog }, Cmd.map RejectDialogMsg cmd )

**Remote data.** `viewRemote` draws a skeleton while the flow loads and the problem with
"Try again" (`onRetry`) when it failed. Data that is `Kept` stays: dimmed and `aria-busy`
while it is refreshed, and with "Old data from 14:05" and a retry above the steps when the
last refresh failed, so nobody decides on an old state without knowing it. The `id` is on
the flow in every state, and the flow can take focus.

**Times** are shown in the zone of the `settings` you give (`Klar.Settings`, UTC and marked as such if you give none) and in the format of its language, with
[Klar.Format](Klar-Format). The built-in text (statuses, rules, "Overdue", the
buttons) is English unless the `settings` give a language. Names and comments come from you.


# Views

@docs view, viewRemote


# The flow

@docs Flow, flow, Step, step, withDue, withDueDate, overriddenBy, Quorum, all, any, atLeast


# Approvers and decisions

@docs Approver, approver, decidedBy, Decision, pending, approved, rejected, returned


# Where the flow stands

@docs Status, status, isInProgress, isApproved, isRejected, isReturned

@docs StepStatus, stepStatuses, stepIsWaiting, stepIsInProgress, stepIsApproved, stepIsRejected, stepIsReturned, stepIsSkipped

@docs currentStep, pendingApprovers


# Attributes

@docs Attribute, viewer, onApprove, onReject, onReturn, deciding, settings, horizontal, headingLevel, ariaLabel, onRetry, id

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.ApprovalFlow.Helpers exposing (isPast, timeElement, viewDue)
import Klar.ApprovalFlow.Text exposing (Texts, texts)
import Klar.ApprovalFlow.Types exposing (Config, Due(..), Env, defaultConfig)
import Klar.Avatar as Avatar
import Klar.Avatar.Entry as AvatarEntry
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.ErrorState.Setup as ErrorStateSetup
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Klar.Theme exposing (Size(..), Tone(..))
import Time



-- DATA


{-| The approval process of one item: a list of steps in the order they are taken.
Make one with `flow`. A flow is plain data that you build from your own records
on every render; it holds no state. `approver` is your own type for the people
(an id, a record), compared with `==`, so it must not contain functions.
-}
type Flow approver
    = Flow (List (Step approver))


{-| One step of the flow: a title, a `Quorum`, and the approvers with their
decisions. Make it with `step`.
-}
type Step approver
    = Step (StepData approver)


type alias StepData approver =
    { title : String
    , quorum : Quorum
    , first : Approver approver
    , rest : List (Approver approver)
    , due : Maybe Due
    , override : Maybe { by : approver, decision : Decision }
    }


{-| How many of the approvers of a step have to approve: `all` of them, `any` one of
them, or `atLeast` a number of them. Opaque, so that other rules can be added later
without breaking anyone.
-}
type Quorum
    = Everyone
    | AnyOne
    | AtLeast Int


{-| One person who has to decide on a step, with the decision so far. Make it with
`approver`.
-}
type Approver approver
    = Approver approver Decision (Maybe approver)


{-| What an approver has decided: nothing yet (`pending`), `approved`, `rejected`
or `returned` for changes, the last three with an optional time and an optional
comment.
-}
type Decision
    = DecisionPending
    | DecisionApproved Details
    | DecisionRejected Details
    | DecisionReturned Details


type alias Details =
    { at : Maybe Time.Posix
    , comment : Maybe String
    }


{-| The steps, first step first. The list may be empty: then nothing is required
(the flow counts as approved and the viewer says "No approval is required").

    ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver ada ApprovalFlow.pending) []
        ]

-}
flow : List (Step approver) -> Flow approver
flow =
    Flow


{-| A step: the title, the rule, the first approver and the other approvers. A
step needs at least one approver, which is why the first one is a separate
argument: a step nobody can decide on cannot be written. A step decided by whoever
holds a role, or whose approver is not assigned yet, has a role as its seat (see
`approver` and "No named approver" above), so it is drawn like any other step; leave a
step out only when nobody will decide it.

    ApprovalFlow.step "Finance"
        ApprovalFlow.any
        (ApprovalFlow.approver grace ApprovalFlow.pending)
        [ ApprovalFlow.approver alan ApprovalFlow.pending ]

A person counts once per step: when the same person (by `==`) is listed again, the
first entry is kept and the others are left out, so a duplicate cannot keep an `all`
step open or make "1 of 3 approved" wrong. The title is the name of the role or the
department ("Team lead", "Finance"), not the number: the steps are numbered by
their place in the flow.

-}
step : String -> Quorum -> Approver approver -> List (Approver approver) -> Step approver
step title quorum ((Approver firstWho _ _) as first) rest =
    let
        ( _, kept ) =
            List.foldl
                (\((Approver who _ _) as person) ( seen, found ) ->
                    if List.member who seen then
                        ( seen, found )

                    else
                        ( who :: seen, person :: found )
                )
                ( [ firstWho ], [] )
                rest
    in
    Step { title = title, quorum = settle quorum (1 + List.length kept), first = first, rest = List.reverse kept, due = Nothing, override = Nothing }


{-| A number of approvals that is one, or all of them, is the rule `any` or `all`, with
its texts: "1 of 3 must approve" is "Any one of 3 must approve".
-}
settle : Quorum -> Int -> Quorum
settle quorum total =
    case quorum of
        AtLeast count ->
            if count <= 1 then
                AnyOne

            else if count >= total then
                Everyone

            else
                quorum

        _ ->
            quorum


{-| The time by which the step should be decided. It is shown on a step that is
in progress or waiting, and marks the current step "Overdue" once the time now of
the `settings` (`Settings.now`) is later. It is shown as a date and a time, in the zone of
the `settings`. For a step that is due on a day, with no time, use `withDueDate`; of the
two the last one wins. Without either a step has no deadline.
-}
withDue : Time.Posix -> Step approver -> Step approver
withDue time (Step data) =
    Step { data | due = Just (DueAt time) }


{-| The day by which the step should be decided, for a deadline that has no time of day.
It is shown as the date alone, in the language of the `settings` ("Due 2026-06-17", "Frist
17.06.2026"), on a step that is in progress or waiting. The whole day counts: the current
step is "Overdue" from the day after, by the day today of the `settings`
(`Settings.today`, so in their zone). Of `withDue` and `withDueDate` the last one wins.

    import Klar.ApprovalFlow as ApprovalFlow
    import Klar.Date exposing (Date)

    leaveStep : Date -> ApprovalFlow.Step String
    leaveStep lastDay =
        ApprovalFlow.step "Manager" ApprovalFlow.all (ApprovalFlow.approver "Ada" ApprovalFlow.pending) []
            |> ApprovalFlow.withDueDate lastDay

-}
withDueDate : Date -> Step approver -> Step approver
withDueDate day (Step data) =
    Step { data | due = Just (DueOn day) }


{-| A decision that settles the step whatever its approvers decided: an override by
someone with the authority to decide in place of the approvers (HR, an administrator).
The step is approved, rejected or returned for changes as the override says, whatever
its `Quorum` and the decisions of its approvers, so it can approve an `all` step where
one approver is still pending, or reject a step that was approved. Give the person who
overrode and their decision, with the time and the reason as the comment:

    ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver ada ApprovalFlow.pending) []
        |> ApprovalFlow.overriddenBy hanne
            (ApprovalFlow.approved { at = Just time, comment = Just "Ada is on leave; approved by HR." })

The viewer shows the person who overrode as a line of its own below the approvers, with
an "Override" mark next to the name and the decision, time and comment, and says
"Decided by override" with the rule of the step. The approvers keep what they decided;
those still pending read "Not needed" (or "Waiting for changes" when the override
returned the item). A flow rejected or returned by an override says so in the line above
the steps, which is announced: "Rejected at step 1 (Team lead), by override", and a flow
whose last step was approved by override says "Approved, by override".

**Override or deputy?** Use `decidedBy` when someone decides for one approver and the
decision counts as that approver's, in the step's rule (a deputy, a substitute). Use
`overriddenBy` when the decision settles the whole step on its own. Like any decision,
an override on a step that waits or is not reached is shown, muted, and settles the step
as soon as the flow reaches it, with no approver asked.

The override is shown, not offered: the viewer never gets decide buttons because they
could override (your server knows who may, the flow does not). The last `overriddenBy`
wins, and `overriddenBy who pending` removes an override given before it. The person who overrode does not count as
an approver of the step (`pendingApprovers` and the "1 of 2 approved" counts are about
the approvers).

-}
overriddenBy : approver -> Decision -> Step approver -> Step approver
overriddenBy who decision (Step data) =
    if decision == DecisionPending then
        Step { data | override = Nothing }

    else
        Step { data | override = Just { by = who, decision = decision } }


{-| Every approver of the step has to approve. One rejection rejects the step.
-}
all : Quorum
all =
    Everyone


{-| One approver is enough: the first approval approves the step. The step is
only rejected when every approver has rejected.
-}
any : Quorum
any =
    AnyOne


{-| This many approvals approve the step ("2 of 3 must approve"). The step is rejected
as soon as so many have rejected that the number can no longer be reached. The number
is taken between 1 and the number of approvers of the step: `atLeast 1` (or less) is
`any`, and a number of at least all the approvers is `all`, with their rule, progress
and summary texts ("Any one of 3 must approve", "All must approve").

    ApprovalFlow.step "Board" (ApprovalFlow.atLeast 2) (ApprovalFlow.approver ada ApprovalFlow.pending) [ ApprovalFlow.approver grace ApprovalFlow.pending, ApprovalFlow.approver alan ApprovalFlow.pending ]

-}
atLeast : Int -> Quorum
atLeast count =
    AtLeast count


{-| How many approvals a step needs, from its rule and its number of approvers.
-}
needed : Quorum -> Int -> Int
needed quorum total =
    case quorum of
        Everyone ->
            total

        AnyOne ->
            1

        AtLeast count ->
            clamp 1 (max 1 total) count


{-| A person and what they have decided. `who` is your own type, the same one you
give to `viewer`.

    ApprovalFlow.approver ada (ApprovalFlow.approved { at = Just time, comment = Nothing })

`who` need not be a person. For a role pool ("any manager may approve"), or a seat
whose person is not assigned yet, there is no named group: make one seat per required
decision, with your own type such as `Seat = Person UserId | RoleSeat String`, show the role name for `RoleSeat` in the
function you give `view`, and let the step's `Quorum` count seats. While a seat is
open, pass the eligible viewer as that seat (`viewer (Just (RoleSeat "Manager"))`)
so the buttons appear for them; once someone has decided, show them as `Person`.
The library does not know who belongs to the role, so your server stays the
authority on who may decide.

-}
approver : approver -> Decision -> Approver approver
approver who decision =
    Approver who decision Nothing


{-| The deputy or substitute who acts for the approver: who made the decision, or, on
a `pending` approver, who may make it. The approver stays the seat of the step (the
rule counts the decision as theirs, `pendingApprovers` lists the approver, and a person
listed twice is found by the approver). The viewer shows "Bo Berg for Ada Lund" ("Bo
Berg på vegne av Ada Lund" in Norwegian) in the visible text and so in what a screen
reader reads, with the deputy's picture, also while the seat is pending.

While the seat is pending on the step being decided, a `viewer` who is the deputy gets
the decide buttons, as the approver would; record the answer on the approver with
`decidedBy` again. "(you)" follows the name of the viewer: "Bo Berg (you) for Ada Lund"
or "Bo Berg for Ada Lund (you)". A deputy who is the approver changes nothing. The
default is that the approver acts themselves.

    ApprovalFlow.approver ada (ApprovalFlow.approved { at = Just time, comment = Nothing })
        |> ApprovalFlow.decidedBy bo

-}
decidedBy : approver -> Approver approver -> Approver approver
decidedBy deputy (Approver who decision _) =
    if deputy == who then
        Approver who decision Nothing

    else
        Approver who decision (Just deputy)


{-| No decision yet.
-}
pending : Decision
pending =
    DecisionPending


{-| The approver approved. `at` is when, if you know; `comment` is what they wrote,
if anything (a blank comment counts as none).

    ApprovalFlow.approved { at = Just time, comment = Just "Matches the return." }

-}
approved : { at : Maybe Time.Posix, comment : Maybe String } -> Decision
approved details =
    DecisionApproved (tidy details)


{-| The approver rejected, with the time and the reason if you have them. The
reason is what the viewer shows under the name, so ask for one when the user
presses "Reject".

    ApprovalFlow.rejected { at = Just time, comment = Just "The amount is wrong." }

-}
rejected : { at : Maybe Time.Posix, comment : Maybe String } -> Decision
rejected details =
    DecisionRejected (tidy details)


{-| The approver sent the item back to its author for changes, with the time and what
to change if you have them. This is not a rejection: the step is "Returned for
changes" (whatever its rule, unless it is already met or failed), the steps after it
wait, and the flow waits for the author to send the item again (`isReturned`). Like a
rejection it is worth a comment, which the viewer shows under the name, so ask for one
when the user presses "Return for changes" (`onReturn`).

    ApprovalFlow.returned { at = Just time, comment = Just "Attach the receipt." }

-}
returned : { at : Maybe Time.Posix, comment : Maybe String } -> Decision
returned details =
    DecisionReturned (tidy details)


tidy : Details -> Details
tidy details =
    { details | comment = Maybe.andThen Internal.nonEmpty details.comment |> Maybe.map String.trim }



-- STATUS


{-| Where the whole flow stands: in progress, approved, rejected or returned for
changes. Get it with `status` and ask it with `isApproved`, `isRejected`,
`isReturned` and `isInProgress`. It is opaque, so that a state such as "withdrawn"
can be added later without breaking anyone. How it is derived is described in the
module documentation.
-}
type Status
    = FlowInProgress
    | FlowApproved
    | FlowRejected
    | FlowReturned


{-| Where one step stands: waiting, in progress, approved, rejected, returned for
changes or skipped (shown as "Not reached"). Get the list with `stepStatuses` and ask
each with `stepIsWaiting`, `stepIsInProgress`, `stepIsApproved`, `stepIsRejected`,
`stepIsReturned` and `stepIsSkipped`. It is opaque for the same reason as `Status`.
-}
type StepStatus
    = StepWaiting
    | StepInProgress
    | StepApproved
    | StepRejected
    | StepReturned
    | StepSkipped


{-| The flow is not finished: a step is being decided. A flow that was returned for
changes is not in progress: nobody can decide until the author sends it again
(`isReturned`).
-}
isInProgress : Status -> Bool
isInProgress theStatus =
    theStatus == FlowInProgress


{-| Every step is approved (also when there are no steps): the item may go on.
-}
isApproved : Status -> Bool
isApproved theStatus =
    theStatus == FlowApproved


{-| A step was rejected: the item stops here.
-}
isRejected : Status -> Bool
isRejected theStatus =
    theStatus == FlowRejected


{-| An approver of the step being decided sent the item back to its author for
changes (`returned`), and no step was rejected: the item is neither approved nor
rejected, it waits for the author to change it and send it again.

    if ApprovalFlow.isReturned (ApprovalFlow.status flow) then
        Button.view [ Button.onClick EditAndResubmit ] "Change and send again"

    else
        Html.text ""

-}
isReturned : Status -> Bool
isReturned theStatus =
    theStatus == FlowReturned


{-| An earlier step has not been approved yet, so this one has not been reached.
-}
stepIsWaiting : StepStatus -> Bool
stepIsWaiting theStatus =
    theStatus == StepWaiting


{-| The step is being decided.
-}
stepIsInProgress : StepStatus -> Bool
stepIsInProgress theStatus =
    theStatus == StepInProgress


{-| The rule of the step is met.
-}
stepIsApproved : StepStatus -> Bool
stepIsApproved theStatus =
    theStatus == StepApproved


{-| The step can no longer be met: it was rejected.
-}
stepIsRejected : StepStatus -> Bool
stepIsRejected theStatus =
    theStatus == StepRejected


{-| The step was being decided when an approver sent the item back for changes; the
steps after it wait.
-}
stepIsReturned : StepStatus -> Bool
stepIsReturned theStatus =
    theStatus == StepReturned


{-| The step is not reached because an earlier step was rejected (the viewer says
"Not reached").
-}
stepIsSkipped : StepStatus -> Bool
stepIsSkipped theStatus =
    theStatus == StepSkipped


type Outcome
    = Met
    | Failed
    | SentBack
    | Open


decisionOf : Approver approver -> Decision
decisionOf (Approver _ decision _) =
    decision


isApproval : Decision -> Bool
isApproval decision =
    case decision of
        DecisionApproved _ ->
            True

        _ ->
            False


isRejection : Decision -> Bool
isRejection decision =
    case decision of
        DecisionRejected _ ->
            True

        _ ->
            False


isReturn : Decision -> Bool
isReturn decision =
    case decision of
        DecisionReturned _ ->
            True

        _ ->
            False


approversOf : StepData approver -> List (Approver approver)
approversOf data =
    data.first :: data.rest


countWhere : (Decision -> Bool) -> StepData approver -> Int
countWhere test data =
    approversOf data
        |> List.filter (\person -> test (decisionOf person))
        |> List.length


{-| Whether a step is met, failed, sent back for changes, or still open, by its own
decisions alone: an override (`overriddenBy`) settles it, otherwise its rule does.
-}
outcome : StepData approver -> Outcome
outcome data =
    case Maybe.map .decision data.override of
        Just (DecisionApproved _) ->
            Met

        Just (DecisionRejected _) ->
            Failed

        Just (DecisionReturned _) ->
            SentBack

        _ ->
            byRule data


{-| The same by the rule and the approvers' decisions. A return only counts while the
rule is open: a met or failed step is that, whatever else was returned.
-}
byRule : StepData approver -> Outcome
byRule data =
    case ruled data of
        Open ->
            if countWhere isReturn data > 0 then
                SentBack

            else
                Open

        settled ->
            settled


{-| Whether the rule of a step is met, failed, or still open, by its approvals and
rejections.
-}
ruled : StepData approver -> Outcome
ruled data =
    let
        total =
            1 + List.length data.rest

        yes =
            countWhere isApproval data

        no =
            countWhere isRejection data
    in
    case data.quorum of
        Everyone ->
            if no > 0 then
                Failed

            else if yes == total then
                Met

            else
                Open

        AnyOne ->
            if yes > 0 then
                Met

            else if no == total then
                Failed

            else
                Open

        AtLeast _ ->
            let
                enough =
                    needed data.quorum total
            in
            if yes >= enough then
                Met

            else if total - no < enough then
                -- too many rejected: the number can no longer be reached
                Failed

            else
                Open


type Phase
    = Walking
    | Blocked
    | Stopped


{-| Where each step stands, in the order of the steps. The list always has as many
entries as the flow has steps and has one of four shapes: some approved steps,
then either nothing more, or one step in progress followed by waiting steps, or one
returned step followed by waiting steps, or one rejected step followed by skipped
steps.
-}
stepStatuses : Flow approver -> List StepStatus
stepStatuses (Flow steps) =
    walk Walking steps


walk : Phase -> List (Step approver) -> List StepStatus
walk phase steps =
    case steps of
        [] ->
            []

        (Step data) :: rest ->
            case phase of
                Walking ->
                    case outcome data of
                        Met ->
                            StepApproved :: walk Walking rest

                        Open ->
                            StepInProgress :: walk Blocked rest

                        SentBack ->
                            StepReturned :: walk Blocked rest

                        Failed ->
                            StepRejected :: walk Stopped rest

                Blocked ->
                    StepWaiting :: walk Blocked rest

                Stopped ->
                    StepSkipped :: walk Stopped rest


{-| Where the whole flow stands: rejected when a step was rejected, returned for
changes when a step was returned, approved when every step is approved (also when
there are no steps, which require nothing), in progress otherwise.

    ApprovalFlow.isInProgress (ApprovalFlow.status (creditNoteFlow deadline)) --> True

-}
status : Flow approver -> Status
status theFlow =
    let
        list =
            stepStatuses theFlow
    in
    if List.member StepRejected list then
        FlowRejected

    else if List.member StepReturned list then
        FlowReturned

    else if List.all (\each -> each == StepApproved) list then
        FlowApproved

    else
        FlowInProgress


{-| The step the flow stands at, counting from 0 like [Klar.Stepper](Klar-Stepper):
the first step that is not approved, which is the step being decided, the step that
was returned for changes or the step that was rejected. Nothing when every step is
approved, and for a flow without steps. The viewer marks this step with
`aria-current="step"`.
-}
currentStep : Flow approver -> Maybe Int
currentStep theFlow =
    stepStatuses theFlow
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, each ) -> each == StepInProgress || each == StepRejected || each == StepReturned)
        |> List.head
        |> Maybe.map Tuple.first


{-| The people who still have to decide for the flow to move on: the approvers of
the step being decided who have not decided. Empty when the flow is approved,
rejected or returned for changes. The viewer offers its decide buttons to a `viewer`
in this list (and to the deputy of one, see `decidedBy`), and you can use it to find
the requests that wait for a person. It lists the approvers, not their deputies.

    List.member model.me (ApprovalFlow.pendingApprovers flow)

-}
pendingApprovers : Flow approver -> List approver
pendingApprovers ((Flow steps) as theFlow) =
    List.map2 Tuple.pair steps (stepStatuses theFlow)
        |> List.filter (\( _, each ) -> each == StepInProgress)
        |> List.head
        |> Maybe.map
            (\( Step data, _ ) ->
                approversOf data
                    |> List.filterMap
                        (\(Approver who decision _) ->
                            if decision == DecisionPending then
                                Just who

                            else
                                Nothing
                        )
            )
        |> Maybe.withDefault []



-- ATTRIBUTES


{-| A setting of the viewer. Make them with the functions below and pass a list to
`view` or `viewRemote`; later attributes win over earlier ones. `approver` is your
type for people, `msg` your message type.
-}
type Attribute approver msg
    = Attribute (Config approver msg -> Config approver msg)


configure : List (Attribute approver msg) -> Config approver msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        defaultConfig
        attributes


{-| Who is looking at the flow, in the same type as the approvers, or `Nothing`
for someone who is not signed in or not involved. When the viewer is an approver
who has not decided on the step being decided, that step gets the "Approve" and
"Reject" buttons (see `onApprove` and `onReject`) and the viewer's name says
"(you)". The default is `Nothing`.
-}
viewer : Maybe approver -> Attribute approver msg
viewer who =
    Attribute (\config -> { config | viewer = who })


{-| The message sent by the "Approve" button. The button is shown to a `viewer`
who has to decide on the current step. Without it there is no such button.
-}
onApprove : msg -> Attribute approver msg
onApprove msg =
    Attribute (\config -> { config | onApprove = Just msg })


{-| The message sent by the "Reject" button, shown like "Approve". The viewer asks
for nothing: if a rejection needs a reason, open your own dialog or field when
this message arrives and send the decision with its comment afterwards.
-}
onReject : msg -> Attribute approver msg
onReject msg =
    Attribute (\config -> { config | onReject = Just msg })


{-| The message sent by the "Return for changes" button, shown like "Approve" between
"Approve" and "Reject", for an approver who wants the author to change the item rather
than reject it. Like `onReject` it only sends your message: ask what should be changed,
send the decision, and give it back as `returned { at = ..., comment = ... }`. Without
it there is no such button.

    ApprovalFlow.onReturn AskWhatToChange

-}
onReturn : msg -> Attribute approver msg
onReturn msg =
    Attribute (\config -> { config | onReturn = Just msg })


{-| Whether a decision of the viewer is on its way: set it to `True` when you send the
request (in the branch of the `onApprove`, `onReturn` or `onReject` message, or when the
comment of a rejection or a return is sent) and back to `False` when the answer comes.
While it is `True` the decide buttons ("Approve", "Return for changes", "Reject") show a spinner, say `aria-busy`, ignore clicks and keep the
focus, so a slow request is not sent twice. The default is `False`. Only this makes the
buttons busy: while `viewRemote` shows a flow that is being refreshed (a poll, a reload)
the flow is dimmed and `aria-busy`, but the buttons stay as they are.

    ApprovalFlow.deciding model.deciding

-}
deciding : Bool -> Attribute approver msg
deciding value =
    Attribute (\config -> { config | deciding = value })


{-| The level, 1 to 6, of the heading of each step's title (`h3` by default; other
numbers are moved into that range), so a screen reader can go from step to step. The
headings must follow the ones of the page: a flow in a card with an `h2` title keeps 3,
one directly under the `h1` of a page takes 2. The same as `Timeline.headingLevel`.
-}
headingLevel : Int -> Attribute approver msg
headingLevel level =
    Attribute (\config -> { config | headingLevel = clamp 1 6 level })


{-| The settings of the application (`Klar.Settings`): the language of the built-in text (`Settings.withLocale`; English without it, see
[Klar.Locale](Klar-Locale)), the time zone of the times of
decisions and deadlines, and the time now (`Settings.now`, set with `Settings.withNow`),
which decides whether a step is overdue and lets the times carry a tooltip such as "3
days ago". Until the application has given the zone the times are written in UTC and end
in "UTC"; until it has given the time nothing is marked overdue. The viewer does not
read the clock: keep the settings in your model and update them.

    ApprovalFlow.settings model.settings

-}
settings : Settings -> Attribute approver msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })


{-| Lays the steps out side by side, for a wide and short strip. The default is
vertical, one step below the other, which suits a side panel and long comments. A
row with many steps scrolls sideways; so that it can be scrolled from the keyboard, the
strip is a tab stop of its own (named like the flow), also when it fits.
-}
horizontal : Attribute approver msg
horizontal =
    Attribute (\config -> { config | horizontal = True })


{-| The accessible name of the flow, such as "Approval of credit note 2024-117". The
flow is a named group (not a landmark, so a page with many flows does not get many
regions), and this is what a screen reader says when the flow takes the focus. The
default is "Approval steps" in the language of `settings`.
-}
ariaLabel : String -> Attribute approver msg
ariaLabel text =
    Attribute (\config -> { config | label = Just text })


{-| The message sent by the "Try again" button when `viewRemote` shows a failure
that is worth retrying, or old data whose refresh failed. Without it there is no such
button. The button goes away while the flow loads: in the update branch of this
message, call `Klar.focus` with the `id` of the flow.

    ApprovalFlow.onRetry ReloadApproval

-}
onRetry : msg -> Attribute approver msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The DOM id of the flow, which must be unique on the page. It is on the flow in every
state (loading, failed, empty, the steps), and the flow can then take focus
(`tabindex` -1), so `Klar.focus` finds it after "Try again" and after a decision, when the
buttons that had the focus are gone. It also gives the decide buttons their ids,
`<id>-approve`, `<id>-return` and `<id>-reject`, to name as the opener of a dialog (see
"Deciding" above). There is no id by default, and then the buttons have none.
-}
id : String -> Attribute approver msg
id value =
    Attribute (\config -> { config | id = Just value })



-- VIEW


{-| The flow as an ordered list of steps with a line above that says where it
stands. The first argument turns one of your approvers into a name and, if you
have one, the URL of a picture; the name is shown next to a small avatar.

    ApprovalFlow.view personOf [ ApprovalFlow.viewer (Just model.me) ] (creditNoteFlow model.deadline)

A flow without steps shows "No approval is required".

-}
view : (approver -> Avatar.Entry) -> List (Attribute approver msg) -> Flow approver -> Html msg
view person attributes theFlow =
    viewFlow person (configure attributes) Freshness.Fresh theFlow


{-| The same for a flow that comes from the backend. `Loaded` shows the flow, `Failed`
shows the problem with a "Try again" button (`onRetry`), and `NotAsked` and `Loading`
show a skeleton of steps. `Kept` shows the flow it keeps: dimmed and `aria-busy` while it
is refreshed (the decide buttons stay as they are: only `deciding` makes them busy), and with "Old data from 14:05" and a retry
above the steps when the last refresh failed. The `id` is on the flow in every state.

    ApprovalFlow.viewRemote personOf [ ApprovalFlow.onRetry Reload ] (Remote.map toFlow model.approval)

-}
viewRemote : (approver -> Avatar.Entry) -> List (Attribute approver msg) -> Remote (Flow approver) -> Html msg
viewRemote person attributes data =
    let
        config =
            configure attributes

        t =
            texts config.locale

        ( settled, freshness ) =
            Freshness.settle data
    in
    case settled of
        Remote.Loaded theFlow ->
            viewFlow person config freshness theFlow

        Remote.Failed problem ->
            wrap config
                { modifiers = [ "klar-approval--failed" ], freshness = freshness, busy = False, live = Remote.title config.locale problem }
                [ ErrorState.view
                    (List.filterMap identity
                        [ Just ErrorState.compact
                        , Just ErrorStateSetup.silent
                        , Just (ErrorState.settings config.settings)
                        , Maybe.map ErrorState.onRetry config.onRetry
                        ]
                    )
                    problem
                ]

        _ ->
            wrap config
                { modifiers = [ "klar-approval--skeleton" ], freshness = freshness, busy = True, live = t.loading }
                (List.map
                    (\width ->
                        Html.div [ Internal.cls [ "klar-approval__skeleton-step" ], Attr.attribute "aria-hidden" "true" ]
                            [ Skeleton.circle 24
                            , Html.div [ Internal.cls [ "klar-approval__skeleton-text" ] ]
                                [ Skeleton.line width, Skeleton.line 70 ]
                            ]
                    )
                    [ 40, 55, 35 ]
                )


{-| The root of the flow, the same element in every state: a named group with the `id`,
which can then take focus, so `Klar.focus` finds the flow while it loads, after a failure,
when it is empty and when it has steps.

The first child is the one status region of the flow, drawn in every state: it says the
loading, the failure title, or the summary of the steps ("Step 2 of 3 ..."), and is empty
otherwise. Only its text changes, so a screen reader announces it (AGENTS.md rule 4).

-}
wrap : Config approver msg -> { modifiers : List String, freshness : Freshness, busy : Bool, live : String } -> List (Html msg) -> Html msg
wrap config options children =
    Html.div
        [ Internal.cls
            ("klar-approval"
                :: (if config.horizontal then
                        "klar-approval--horizontal"

                    else
                        "klar-approval--vertical"
                   )
                :: Freshness.className options.freshness
                :: options.modifiers
            )
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (Maybe.withDefault (texts config.locale).label config.label)
        , Internal.idMaybe config.id
        , Internal.attrIf (config.id /= Nothing) (Attr.tabindex -1)
        , if options.busy then
            Attr.attribute "aria-busy" "true"

          else
            Freshness.busyAttr options.freshness
        ]
        -- klar-live: verified the first child of the one root every state draws through wrap
        (Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ] [ Html.text options.live ]
            :: children
        )


viewFlow : (approver -> Avatar.Entry) -> Config approver msg -> Freshness -> Flow approver -> Html msg
viewFlow person config freshness theFlow =
    let
        t =
            texts config.locale

        notice =
            -- klar-rules: verified the first child of wrap, the same root in every state
            Freshness.notice { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False } freshness
    in
    case theFlow of
        Flow [] ->
            wrap config
                { modifiers = [ "klar-approval--empty" ], freshness = freshness, busy = False, live = "" }
                [ notice
                , EmptyState.view
                    [ EmptyState.compact
                    , EmptyState.icon Icon.shieldCheck
                    , EmptyState.title t.empty
                    ]
                ]

        Flow steps ->
            let
                ( summary, children ) =
                    viewSteps person config t freshness theFlow steps
            in
            wrap config
                { modifiers = [], freshness = freshness, busy = False, live = summary }
                (notice :: children)


{-| Who may press the decide buttons: the pending approvers of the step being decided
and the deputies named for them with `decidedBy`.
-}
deciders : Flow approver -> List approver
deciders ((Flow steps) as theFlow) =
    List.map2 Tuple.pair steps (stepStatuses theFlow)
        |> List.filter (\( _, each ) -> each == StepInProgress)
        |> List.concatMap
            (\( Step data, _ ) ->
                approversOf data
                    |> List.concatMap
                        (\(Approver who decision by) ->
                            if decision == DecisionPending then
                                who :: List.filterMap identity [ by ]

                            else
                                []
                        )
            )


viewSteps : (approver -> Avatar.Entry) -> Config approver msg -> Texts -> Freshness -> Flow approver -> List (Step approver) -> ( String, List (Html msg) )
viewSteps person config t freshness theFlow steps =
    let
        current =
            currentStep theFlow

        env =
            { config = config
            , t = t
            , person = person
            , current = current
            , total = List.length steps
            , canDecide =
                case config.viewer of
                    Just who ->
                        List.member who (deciders theFlow)

                    Nothing ->
                        False
            , busy = config.deciding
            }

        currentData =
            steps
                |> List.drop (Maybe.withDefault 0 current)
                |> List.head
                |> Maybe.map (\(Step data) -> data)

        titleOf =
            currentData |> Maybe.map .title |> Maybe.withDefault ""

        -- how far the current step is, so that every decision that counts changes the text
        progressOf =
            case currentData of
                Just data ->
                    let
                        total =
                            1 + List.length data.rest

                        yes =
                            countWhere isApproval data

                        no =
                            countWhere isRejection data
                    in
                    if total < 2 then
                        ""

                    else
                        case data.quorum of
                            Everyone ->
                                ", " ++ t.countApproved yes total

                            AtLeast _ ->
                                ", "
                                    ++ t.countApproved yes total
                                    ++ (if no > 0 then
                                            ", " ++ t.countRejected no total

                                        else
                                            ""
                                       )

                            AnyOne ->
                                if no > 0 then
                                    ", " ++ t.countRejected no total

                                else
                                    ""

                Nothing ->
                    ""

        -- the step that settled the flow was settled by an override: the current step of a
        -- rejected or returned flow, the last step of an approved one (so the override counts)
        byOverride data =
            case Maybe.andThen .override data of
                Just _ ->
                    t.byOverride

                Nothing ->
                    ""

        lastData =
            steps |> List.reverse |> List.head |> Maybe.map (\(Step data) -> data)

        summaryText =
            case status theFlow of
                FlowApproved ->
                    t.summaryApproved ++ byOverride lastData

                FlowRejected ->
                    t.summaryRejected (Maybe.withDefault 0 current + 1) titleOf ++ byOverride currentData

                FlowReturned ->
                    t.summaryReturned (Maybe.withDefault 0 current + 1) titleOf ++ byOverride currentData

                FlowInProgress ->
                    t.summaryInProgress (Maybe.withDefault 0 current + 1) env.total titleOf ++ progressOf

        summaryIcon =
            case status theFlow of
                FlowApproved ->
                    Icon.checkCircle

                FlowRejected ->
                    Icon.xCircle

                FlowReturned ->
                    Icon.undo

                FlowInProgress ->
                    Icon.clock
    in
    ( summaryText
    , [ Html.p
            [ Internal.cls [ "klar-approval__summary", "klar-approval__summary--" ++ flowSuffix (status theFlow) ]
            ]
            [ Icon.view summaryIcon
            , Html.span [] [ Html.text summaryText ]
            ]
      , Html.ol
            [ Internal.cls [ "klar-approval__steps" ]
            , Attr.attribute "role" "list"

            -- a strip that scrolls sideways can be scrolled from the keyboard, also without a button
            -- in it; a stop needs a name
            , Internal.attrIf config.horizontal (Attr.tabindex 0)
            , Internal.attrIf config.horizontal (Attr.attribute "aria-label" (Maybe.withDefault t.label config.label))
            ]
            (List.map2 Tuple.pair steps (stepStatuses theFlow)
                |> List.indexedMap (\index ( each, state ) -> viewStep env index each state)
            )
      ]
    )


flowSuffix : Status -> String
flowSuffix theStatus =
    case theStatus of
        FlowInProgress ->
            "in-progress"

        FlowApproved ->
            "approved"

        FlowRejected ->
            "rejected"

        FlowReturned ->
            "returned"


statusSuffix : StepStatus -> String
statusSuffix state =
    case state of
        StepWaiting ->
            "waiting"

        StepInProgress ->
            "in-progress"

        StepApproved ->
            "approved"

        StepRejected ->
            "rejected"

        StepReturned ->
            "returned"

        StepSkipped ->
            "skipped"


statusIcon : StepStatus -> Icon
statusIcon state =
    case state of
        StepWaiting ->
            Icon.hourglass

        StepInProgress ->
            Icon.clock

        StepApproved ->
            Icon.checkCircle

        StepRejected ->
            Icon.xCircle

        StepReturned ->
            Icon.undo

        StepSkipped ->
            Icon.minusCircle


statusText : Env approver msg -> StepStatus -> String
statusText env state =
    case state of
        StepWaiting ->
            env.t.waitingFor (Maybe.withDefault 0 env.current + 1)

        StepInProgress ->
            env.t.inProgress

        StepApproved ->
            env.t.approved

        StepRejected ->
            env.t.rejected

        StepReturned ->
            env.t.returned

        StepSkipped ->
            env.t.notReached


viewStep : Env approver msg -> Int -> Step approver -> StepStatus -> Html msg
viewStep env index (Step data) state =
    let
        t =
            env.t

        isCurrent =
            env.current == Just index

        people =
            approversOf data

        total =
            List.length people

        yes =
            countWhere isApproval data

        isOverdue =
            state == StepInProgress && Maybe.withDefault False (Maybe.map (isPast env.config.settings) data.due)

        rule =
            if total == 1 then
                Nothing

            else
                Just
                    (case data.quorum of
                        Everyone ->
                            t.everyone

                        AnyOne ->
                            t.anyOne total

                        AtLeast _ ->
                            t.atLeast (needed data.quorum total) total
                    )

        counts =
            case data.quorum of
                AnyOne ->
                    False

                _ ->
                    True

        -- an override counts on a step that was reached, and then settled it
        overrideCounts =
            data.override /= Nothing && state /= StepWaiting && state /= StepSkipped

        progress =
            if overrideCounts then
                Just t.decidedByOverride

            else if total > 1 && counts && (state == StepInProgress || state == StepApproved) then
                Just (t.countApproved yes total)

            else
                Nothing

        dueNote =
            case data.due of
                Just due ->
                    if state == StepInProgress || state == StepWaiting then
                        Just (viewDue env isOverdue due)

                    else
                        Nothing

                Nothing ->
                    Nothing

        notes =
            List.filterMap identity
                [ Maybe.map (\text -> Html.span [] [ Html.text text ]) rule
                , Maybe.map (\text -> Html.span [] [ Html.text text ]) progress
                , dueNote
                ]

        marker =
            Html.span [ Internal.cls [ "klar-approval__marker" ], Attr.attribute "aria-hidden" "true" ]
                [ case state of
                    StepApproved ->
                        Icon.sized Icon.Small Icon.check

                    StepRejected ->
                        Icon.sized Icon.Small Icon.close

                    StepReturned ->
                        Icon.sized Icon.Small Icon.undo

                    StepInProgress ->
                        Icon.sized Icon.Small Icon.clock

                    StepSkipped ->
                        Icon.sized Icon.Small Icon.minus

                    StepWaiting ->
                        Html.text (String.fromInt (index + 1))
                ]
    in
    Html.li
        ([ Internal.cls
            [ "klar-approval__step"
            , "klar-approval__step--" ++ statusSuffix state
            , if isCurrent then
                "klar-approval__step--current"

              else
                ""
            , if isOverdue then
                "klar-approval__step--overdue"

              else
                ""
            ]
         ]
            ++ (if isCurrent then
                    [ Attr.attribute "aria-current" "step" ]

                else
                    []
               )
        )
        [ marker
        , Html.div [ Internal.cls [ "klar-approval__body" ] ]
            [ Html.div [ Internal.cls [ "klar-approval__head" ] ]
                [ Internal.heading env.config.headingLevel
                    [ Internal.cls [ "klar-approval__title" ] ]
                    [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (t.stepNumber (index + 1) ++ ": ") ]
                    , Html.text data.title
                    ]
                , Html.span [ Internal.cls [ "klar-approval__status" ] ]
                    [ Icon.view (statusIcon state)
                    , Html.span [] [ Html.text (statusText env state) ]
                    ]
                , Internal.viewIf isOverdue
                    (Badge.view [ Badge.tone Danger, Badge.icon Icon.warning, Badge.size Small ] t.overdue)
                ]
            , Internal.viewIf (not (List.isEmpty notes))
                (Html.p [ Internal.cls [ "klar-approval__meta" ] ] notes)
            , Html.ul [ Internal.cls [ "klar-approval__people" ], Attr.attribute "role" "list" ]
                (List.map (viewPerson env state) people
                    ++ (case data.override of
                            Just override ->
                                [ viewOverride env overrideCounts override ]

                            Nothing ->
                                []
                       )
                )
            , viewActions env state isCurrent data.title
            ]
        ]


{-| One approver. No decision yet is "Pending" only on the step being decided: on a step
that is decided nobody asks the others any more ("Not needed"), a step that waits has not
asked anyone yet ("Not asked yet"), a step that was returned waits for the author ("Waiting
for changes"), and a step that is not reached never will.

A person with a deputy (`decidedBy`) reads "Bo Berg for Ada Lund", and the picture is the
deputy's, who acts. "(you)" goes right after the name of the viewer, so "Bo Berg (you) for
Ada Lund" cannot be read as if Ada were the viewer.

A return on a step that was not returned (it was met or failed anyway, or it waits) keeps
its words and icon but is drawn muted: it did not decide the step.

-}
viewPerson : Env approver msg -> StepStatus -> Approver approver -> Html msg
viewPerson env stepState (Approver who decision deputy) =
    let
        t =
            env.t

        seat =
            env.person who

        entry =
            Maybe.withDefault seat (Maybe.map env.person deputy)

        you =
            Html.span [ Internal.cls [ "klar-approval__you" ] ] [ Html.text (" (" ++ t.you ++ ")") ]

        viewerIsSeat =
            env.config.viewer == Just who

        viewerIsDeputy =
            deputy /= Nothing && env.config.viewer == deputy

        ( name, nameParts ) =
            case deputy of
                Just _ ->
                    ( t.actingFor (AvatarEntry.name entry) (AvatarEntry.name seat)
                    , if viewerIsDeputy then
                        [ Html.text (AvatarEntry.name entry), you, Html.text (t.forSeat (AvatarEntry.name seat)) ]

                      else
                        [ Html.text (t.actingFor (AvatarEntry.name entry) (AvatarEntry.name seat)), Internal.viewIf viewerIsSeat you ]
                    )

                Nothing ->
                    ( AvatarEntry.name seat
                    , [ Html.text (AvatarEntry.name seat), Internal.viewIf viewerIsSeat you ]
                    )

        idle text =
            { suffix = "idle", glyph = Icon.minus, text = text, details = Nothing }

        shown =
            case decision of
                DecisionPending ->
                    case stepState of
                        StepInProgress ->
                            { suffix = "pending", glyph = Icon.clock, text = t.pending, details = Nothing }

                        StepWaiting ->
                            idle t.notAskedYet

                        StepSkipped ->
                            idle t.notReached

                        StepReturned ->
                            idle t.waitingForChanges

                        _ ->
                            idle t.notNeeded

                DecisionApproved d ->
                    { suffix = "approved", glyph = Icon.check, text = t.approved, details = Just d }

                DecisionRejected d ->
                    { suffix = "rejected", glyph = Icon.close, text = t.rejected, details = Just d }

                DecisionReturned d ->
                    { suffix =
                        if stepState == StepReturned then
                            "returned"

                        else
                            "idle"
                    , glyph = Icon.undo
                    , text = t.returned
                    , details = Just d
                    }
    in
    Html.li [ Internal.cls [ "klar-approval__person", "klar-approval__person--" ++ shown.suffix ] ]
        [ Avatar.view
            (Avatar.extraSmall
                :: Avatar.decorative
                :: List.filterMap identity [ Maybe.map Avatar.image (AvatarEntry.image entry) ]
            )
            (AvatarEntry.name entry)
        , Html.span [ Internal.cls [ "klar-approval__name" ], Attr.title name ] nameParts
        , Html.span [ Internal.cls [ "klar-approval__decision" ] ]
            [ Icon.view shown.glyph
            , Html.span [] [ Html.text shown.text ]
            ]
        , case shown.details of
            Just d ->
                Html.span [ Internal.cls [ "klar-approval__when" ] ]
                    [ Internal.viewMaybe (timeElement env) d.at ]

            Nothing ->
                Html.text ""
        , case Maybe.andThen .comment shown.details of
            Just comment ->
                Html.p [ Internal.cls [ "klar-approval__comment" ] ] [ Html.text comment ]

            Nothing ->
                Html.text ""
        ]


{-| The person who overrode the step (`overriddenBy`), below its approvers: the name with
an "Override" mark, then the decision, the time and the reason like an approver's. An
override on a step that was not reached did not decide it and is drawn muted.
-}
viewOverride : Env approver msg -> Bool -> { by : approver, decision : Decision } -> Html msg
viewOverride env counts override =
    let
        t =
            env.t

        entry =
            env.person override.by

        shown =
            case override.decision of
                DecisionApproved d ->
                    Just { suffix = "approved", glyph = Icon.check, text = t.approved, details = d }

                DecisionRejected d ->
                    Just { suffix = "rejected", glyph = Icon.close, text = t.rejected, details = d }

                DecisionReturned d ->
                    Just { suffix = "returned", glyph = Icon.undo, text = t.returned, details = d }

                DecisionPending ->
                    Nothing
    in
    case shown of
        Just s ->
            Html.li
                [ Internal.cls
                    [ "klar-approval__person"
                    , "klar-approval__person--"
                        ++ (if counts then
                                s.suffix

                            else
                                "idle"
                           )
                    ]
                ]
                [ Avatar.view
                    (Avatar.extraSmall
                        :: Avatar.decorative
                        :: List.filterMap identity [ Maybe.map Avatar.image (AvatarEntry.image entry) ]
                    )
                    (AvatarEntry.name entry)
                , Html.span [ Internal.cls [ "klar-approval__name" ], Attr.title (AvatarEntry.name entry) ]
                    [ Html.text (AvatarEntry.name entry)
                    , Internal.viewIf (env.config.viewer == Just override.by)
                        (Html.span [ Internal.cls [ "klar-approval__you" ] ] [ Html.text (" (" ++ t.you ++ ")") ])
                    ]

                -- beside the name, not in it: the name is cut with an ellipsis, the mark must stay
                , Badge.view [ Badge.tone Warning, Badge.size Small ] t.override
                , Html.span [ Internal.cls [ "klar-approval__decision" ] ]
                    [ Icon.view s.glyph
                    , Html.span [] [ Html.text s.text ]
                    ]
                , Html.span [ Internal.cls [ "klar-approval__when" ] ]
                    [ Internal.viewMaybe (timeElement env) s.details.at ]
                , case s.details.comment of
                    Just comment ->
                        Html.p [ Internal.cls [ "klar-approval__comment" ] ] [ Html.text comment ]

                    Nothing ->
                        Html.text ""
                ]

        Nothing ->
            Html.text ""


viewActions : Env approver msg -> StepStatus -> Bool -> String -> Html msg
viewActions env state isCurrent title =
    let
        t =
            env.t

        -- the openers of the application's dialogs. One step is being decided, so each of the
        -- three is drawn at most once in a flow and the ids are as unique as the flow's own
        button part look text msg =
            Button.view
                ([ Button.small, Button.loading env.busy, Button.onClick msg ]
                    ++ look
                    ++ (case Maybe.andThen Internal.nonEmpty env.config.id of
                            Just flowId ->
                                [ Button.id (flowId ++ "-" ++ part) ]

                            Nothing ->
                                []
                       )
                )
                text

        -- busy while the viewer's decision is on its way: the buttons stay, keep the focus and
        -- ignore a second click (a refresh of the flow does not make them busy)
        buttons =
            List.filterMap identity
                [ Maybe.map (button "approve" [ Button.primary, Button.icon Icon.check ] t.approve) env.config.onApprove
                , Maybe.map (button "return" [ Button.secondary, Button.icon Icon.undo ] t.returnForChanges) env.config.onReturn
                , Maybe.map (button "reject" [ Button.danger, Button.icon Icon.close ] t.reject) env.config.onReject
                ]
    in
    if state == StepInProgress && isCurrent && env.canDecide && not (List.isEmpty buttons) then
        Html.div
            [ Internal.cls [ "klar-approval__actions" ]
            , Attr.attribute "role" "group"
            , Attr.attribute "aria-label" (t.yourDecision title)
            ]
            buttons

    else
        Html.text ""
