module Page.Issue.Settle exposing (conflicted, failed, saved)

{-| What the answer to a field save means for the issue page: the saved issue, a failure shown
under the control, and a 409 that opens the conflict view (or marks the field).
-}

import Api exposing (Failure, IssueDetail)
import Context exposing (Context, Out)
import Copy
import Copy.Failure
import Copy.IssuePage as IP
import Dict
import Klar
import Klar.InlineEdit as InlineEdit
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.Issue.Override as Override
import Page.Issue.Send exposing (addCmd, labelsChange, loadActivity, send)
import Page.Issue.Sync exposing (endedBy, syncControls)
import Page.Issue.Types exposing (Change, Model, Msg(..), Save(..), theirsText)


saved : Context -> Int -> Change -> IssueDetail -> Model -> ( Model, Cmd Msg, List Out )
saved ctx generation change detail model =
    if generation /= model.generation then
        ( model, Cmd.none, [] )

    else
        let
            cleared =
                { model
                    | detail = Remote.settle model.detail (Ok detail)
                    , saves = Dict.remove change.field model.saves
                    , changes = Dict.remove change.field model.changes
                    , title =
                        if change.field == "title" then
                            InlineEdit.saved model.title

                        else
                            model.title
                    , due =
                        if change.field == "dueDate" then
                            InlineEdit.saved model.due

                        else
                            model.due
                    , descEditor =
                        if change.field == "description" then
                            Nothing

                        else
                            model.descEditor
                    , conflict = Nothing
                }
                    |> syncControls detail

            ( afterToast, toastCmd ) =
                if change.field == "status" then
                    Toast.push
                        [ Toast.tone Theme.Success
                        , Toast.message (IP.moved (Settings.locale ctx.settings) change.text)
                        , Toast.action (IP.undo (Settings.locale ctx.settings)) UndoLast
                        , Toast.key "undo-status"
                        , Toast.settings ctx.settings
                        ]
                        cleared.toasts

                else
                    ( cleared.toasts, Cmd.none )

            ( withToast, cmd ) =
                loadActivity { cleared | toasts = afterToast }
                    |> addCmd (Cmd.map ToastMsg toastCmd)
                    |> addCmd
                        (if change.field == "description" then
                            -- The editor went away with its Save button.
                            Klar.focus "edit-description" NoFocus

                         else
                            Cmd.none
                        )

            chosen =
                MultiSelect.values model.labels
        in
        if change.field == "labels" && List.sort chosen /= List.sort detail.issue.labels then
            -- The list stays open while it saves; what was chosen meanwhile is sent now.
            let
                ( again, sent ) =
                    send ctx (labelsChange chosen) { withToast | labels = model.labels } |> addCmd cmd
            in
            ( again, sent, [] )

        else
            ( withToast, cmd, [] )


failed : Context -> Int -> Change -> Failure -> Model -> ( Model, Cmd Msg, List Out )
failed ctx generation change failure model =
    if generation /= model.generation then
        ( model, Cmd.none, [] )

    else if failure.code == "wipLimitReached" && change.field == "status" && ctx.can "board.override" then
        Override.ask ctx change failure model

    else if failure.code == "conflict" then
        -- The 409 carries the issue as it is now (Remote.extension "current"): no second GET.
        case Remote.extension "current" Api.issueDetailDecoder (Api.toProblem failure) of
            Just current ->
                conflicted ctx generation change current model

            Nothing ->
                ( { model | saves = Dict.insert change.field (Failed (Copy.Failure.message (Settings.locale ctx.settings) failure)) model.saves }, Cmd.none, [] )

    else
        let
            message =
                Dict.get change.field failure.fields |> Maybe.withDefault (Copy.Failure.message (Settings.locale ctx.settings) failure)

            moved =
                { model
                    | saves = Dict.insert change.field (Failed message) model.saves
                    , title =
                        if change.field == "title" then
                            InlineEdit.failed (Api.toProblem failure) model.title

                        else
                            model.title
                    , due =
                        if change.field == "dueDate" then
                            InlineEdit.failed (Api.toProblem failure) model.due

                        else
                            model.due
                }
        in
        ( moved, Cmd.none, endedBy failure )


conflicted : Context -> Int -> Change -> IssueDetail -> Model -> ( Model, Cmd Msg, List Out )
conflicted ctx generation change current model =
    if generation /= model.generation then
        ( model, Cmd.none, [] )

    else
        let
            theirs =
                theirsText current change.field

            moved =
                { model | detail = Remote.settle model.detail (Ok current) }
        in
        if change.field == "description" then
            let
                ( modal, cmd ) =
                    Modal.open "issue-detail" model.conflictModal
            in
            ( { moved | descVersion = current.issue.version, conflict = Just { change = change, theirs = theirs }, conflictModal = modal }
            , Cmd.map ConflictModalMsg cmd
            , []
            )

        else
            ( { moved
                | saves = Dict.insert change.field (Failed (IP.conflictTitle (Settings.locale ctx.settings) (Copy.fieldName (Settings.locale ctx.settings) change.field))) moved.saves
                , title =
                    if change.field == "title" then
                        InlineEdit.failed (Remote.problem Remote.network |> Remote.withDetail (IP.conflictBody (Settings.locale ctx.settings))) model.title

                    else
                        model.title
                , due =
                    if change.field == "dueDate" then
                        InlineEdit.failed (Remote.problem Remote.network |> Remote.withDetail (IP.conflictBody (Settings.locale ctx.settings))) model.due

                    else
                        model.due
              }
            , Cmd.none
            , []
            )
