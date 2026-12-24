module Page.Issue.Sync exposing (endedBy, problem, statusChange, syncControls)

{-| Pure helpers of the issue page's updates: putting the controls back in step with the server and
reading what an answer means.
-}

import Api exposing (Failure, IssueDetail)
import Context exposing (Out(..))
import Dict
import Json.Encode as E
import Klar.InlineEdit as InlineEdit
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote
import Klar.Select as Select
import Page.Issue.Types exposing (Change, Model, statusNameOf)


problem : Result Failure a -> Result Remote.Problem a
problem =
    Result.mapError Api.toProblem


endedBy : Failure -> List Out
endedBy failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


statusChange : IssueDetail -> String -> Maybe Change
statusChange d key =
    if key == d.issue.status then
        Nothing

    else
        Just { field = "status", value = E.string key, text = statusNameOf d key }


{-| Put the controls back in step with what the server holds, except those with a save in flight
or a failure the person has not dealt with.
-}
syncControls : IssueDetail -> Model -> Model
syncControls d model =
    let
        free field =
            not (Dict.member field model.saves)

        issue =
            d.issue
    in
    { model
        | title = InlineEdit.setValue issue.title model.title
        , due = InlineEdit.setValue issue.dueDate model.due
        , status =
            if free "status" then
                Select.setValue (Just issue.status) model.status

            else
                model.status
        , priority =
            if free "priority" then
                Select.setValue (Just issue.priority) model.priority

            else
                model.priority
        , assignee =
            if free "assigneeId" then
                Select.setValue issue.assigneeId model.assignee

            else
                model.assignee
        , estimate =
            if free "estimate" then
                Select.setValue (Just issue.estimate) model.estimate

            else
                model.estimate
        , sprint =
            if free "sprintId" then
                Select.setValue issue.sprintId model.sprint

            else
                model.sprint
        , release =
            if free "releaseId" then
                Select.setValue d.releaseId model.release

            else
                model.release
        , parent =
            if free "parentId" then
                Select.setValue issue.parentId model.parent

            else
                model.parent
        , labels =
            if free "labels" then
                MultiSelect.setValues issue.labels model.labels

            else
                model.labels
    }
