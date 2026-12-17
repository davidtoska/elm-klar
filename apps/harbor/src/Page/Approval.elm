module Page.Approval exposing (Approval, Person, blockReason, decoder, view)

{-| The approval panel of the quotation workspace (H14, signature C): the steps the policies
add, with the people who can decide each and the decisions so far, as `ApprovalFlow`. The panel
shows the process; the decisions are the server's `approve` and `reject` actions, which the
workspace header opens as typed forms.
-}

import Context exposing (Context)
import Copy.Approval as A
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Date as Date
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Text as Text
import Klar.Theme as Theme


type alias Person =
    { id : String, name : String }


type alias Decision =
    { actor : String, at : String, reason : String }


type alias Step =
    { title : String
    , role : String
    , quorum : String
    , seats : List Person
    , decisions : List Decision
    , state : String
    }


type alias Approval =
    { state : String
    , steps : List Step
    , current : Int
    , problem : String
    , preparers : List String
    }


decoder : Decoder Approval
decoder =
    D.map5 Approval
        (D.field "state" D.string)
        (D.field "steps" (D.list stepDecoder))
        (D.field "current" D.int)
        (D.field "problem" D.string)
        (D.field "preparers" (D.list D.string))


stepDecoder : Decoder Step
stepDecoder =
    D.map6 Step
        (D.field "title" D.string)
        (D.field "role" D.string)
        (D.field "quorum" D.string)
        (D.field "seats" (D.list (D.map2 Person (D.field "actor" D.string) (D.field "name" D.string))))
        (D.field "decisions" (D.list (D.map3 Decision (D.field "actor" D.string) (D.field "at" D.string) (D.oneOf [ D.field "reason" D.string, D.succeed "" ]))))
        (D.field "state" D.string)


{-| Why the signed-in person cannot take the `approve` action now, or Nothing when they can: the
preparer never decides their own offer, and only the seats of the current step may.
-}
blockReason : Context -> Approval -> Maybe String
blockReason ctx approval =
    let
        me =
            ctx.user.actor.id

        current =
            approval.steps |> List.drop approval.current |> List.head
    in
    if List.member me approval.preparers then
        Just (A.preparerCannot ctx.locale)

    else
        case current of
            Just step ->
                if List.any (\p -> p.id == me) step.seats then
                    Nothing

                else
                    Just (A.onlySeats ctx.locale (List.map .name step.seats))

            Nothing ->
                Nothing


view : Context -> Approval -> Html msg
view ctx approval =
    let
        locale =
            ctx.locale

        steps =
            List.filterMap (flowStep locale) approval.steps
    in
    Layout.stack [ Layout.gap 3 ]
        [ Text.heading (A.title locale)
        , if approval.problem /= "" then
            Alert.view [ Alert.tone Theme.Danger, Alert.id "quotation-approval-problem", Alert.settings ctx.settings ] approval.problem

          else if approval.state == "preview" && not (List.isEmpty steps) then
            Alert.view [ Alert.tone Theme.Info, Alert.id "quotation-approval-preview", Alert.settings ctx.settings ] (A.preview locale)

          else
            Html.text ""
        , ApprovalFlow.view personOf
            [ ApprovalFlow.id "quotation-approval"
            , ApprovalFlow.ariaLabel (A.title locale)
            , ApprovalFlow.headingLevel 3
            , ApprovalFlow.settings ctx.settings
            ]
            (ApprovalFlow.flow steps)
        ]


personOf : Person -> Avatar.Entry
personOf person =
    Avatar.entry person.name


{-| A step with no seat cannot be drawn (a step needs an approver); the alert above says so.
-}
flowStep : Locale -> Step -> Maybe (ApprovalFlow.Step Person)
flowStep locale step =
    case List.map (approver step) step.seats of
        first :: rest ->
            Just (ApprovalFlow.step step.title (quorumOf step.quorum) first rest)

        [] ->
            Nothing


approver : Step -> Person -> ApprovalFlow.Approver Person
approver step person =
    case List.filter (\d -> d.actor == person.id) step.decisions of
        d :: _ ->
            ApprovalFlow.approver person
                (ApprovalFlow.approved
                    { at = Date.posixFromIso d.at
                    , comment =
                        if d.reason == "" then
                            Nothing

                        else
                            Just d.reason
                    }
                )

        [] ->
            ApprovalFlow.approver person ApprovalFlow.pending


quorumOf : String -> ApprovalFlow.Quorum
quorumOf quorum =
    if quorum == "all" then
        ApprovalFlow.all

    else
        ApprovalFlow.any
