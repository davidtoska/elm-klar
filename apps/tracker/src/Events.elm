module Events exposing
    ( backlogOuts
    , boardOuts
    , expiredOuts
    , homeOuts
    , issueFormOuts
    , outs
    , projectsOuts
    , quickOuts
    , searchOuts
    , sprintsOuts
    )

{-| Pages that answer with an event of their own (`Saved`, `Open`, `Expired`) are turned into
the requests every page makes of Main (`Context.Out`).
-}

import Context exposing (Context, Out(..))
import Copy.IssueForm as CopyForm
import Klar.Locale exposing (Locale)
import Page.Backlog as Backlog
import Page.Board as Board
import Page.Home as Home
import Page.IssueForm as IssueForm
import Page.Projects.Event as ProjectsEvent
import Page.QuickCreate as QuickCreate
import Page.Search as Search
import Page.Sprints.Types as SprintsT
import Route exposing (ProjectsTarget(..), Route(..), SprintsTarget(..))


{-| Run a page's update and turn its event into requests.
-}
outs :
    (Context -> pmsg -> page -> ( page, Cmd pmsg, Maybe event ))
    -> Context
    -> pmsg
    -> page
    -> (Maybe event -> List Out)
    -> ( page, Cmd pmsg, List Out )
outs run ctx inner page toOuts =
    let
        ( next, cmd, event ) =
            run ctx inner page
    in
    ( next, cmd, toOuts event )


issueFormOuts : Locale -> Maybe IssueForm.Event -> List Out
issueFormOuts l event =
    case event of
        Just (IssueForm.Saved (IssueForm.Edit _) detail) ->
            [ Notify (CopyForm.saved l detail.issue.key), Go (IssueRoute detail.issue.key) ]

        Just (IssueForm.Saved IssueForm.Create detail) ->
            [ Notify (CopyForm.created l detail.issue.key), Go (IssueRoute detail.issue.key) ]

        Just (IssueForm.SavedAnother detail) ->
            [ Notify (CopyForm.created l detail.issue.key) ]

        Just (IssueForm.Expired draft) ->
            [ KeepDraft draft, SessionEnded ]

        Nothing ->
            []


quickOuts : Locale -> Maybe QuickCreate.Event -> List Out
quickOuts l event =
    case event of
        Just (QuickCreate.Created detail) ->
            [ Notify (CopyForm.created l detail.issue.key), Go (IssueRoute detail.issue.key) ]

        Just (QuickCreate.FullForm typed) ->
            [ OpenIssueForm typed ]

        Just QuickCreate.Expired ->
            [ SessionEnded ]

        Nothing ->
            []


projectsOuts : Maybe ProjectsEvent.Event -> List Out
projectsOuts event =
    case event of
        Just (ProjectsEvent.Saved detail) ->
            [ Go (ProjectsRoute (ProjectsOverview detail.project.key)) ]

        Just (ProjectsEvent.GoTo target) ->
            [ Go (ProjectsRoute target) ]

        Just (ProjectsEvent.Told text) ->
            [ Notify text ]

        Just ProjectsEvent.Expired ->
            [ SessionEnded ]

        Just (ProjectsEvent.ExpiredWith draft) ->
            [ KeepDraft draft, SessionEnded ]

        Nothing ->
            []


sprintsOuts : Maybe SprintsT.Event -> List Out
sprintsOuts event =
    case event of
        Just (SprintsT.Saved sprint) ->
            [ Go (SprintsRoute (SprintsDetail sprint.id)) ]

        Just SprintsT.Expired ->
            [ SessionEnded ]

        Nothing ->
            []


backlogOuts : Maybe Backlog.Event -> List Out
backlogOuts event =
    case event of
        Just (Backlog.Chosen key) ->
            [ WorkIn key ]

        Just Backlog.Expired ->
            [ SessionEnded ]

        Nothing ->
            []


boardOuts : Maybe Board.Event -> List Out
boardOuts event =
    case event of
        Just (Board.Open issueKey) ->
            [ Go (IssueRoute issueKey) ]

        Just Board.Expired ->
            [ SessionEnded ]

        Nothing ->
            []


{-| Home opens a list or the session ended.
-}
homeOuts : Maybe Home.Event -> List Out
homeOuts event =
    case event of
        Just Home.Expired ->
            [ SessionEnded ]

        Just (Home.Open address) ->
            [ PushAddress address ]

        Nothing ->
            []


{-| The logs have one event: the session ended.
-}
expiredOuts : Maybe a -> List Out
expiredOuts event =
    case event of
        Just _ ->
            [ SessionEnded ]

        Nothing ->
            []


searchOuts : Maybe Search.Event -> List Out
searchOuts event =
    case event of
        Just Search.Expired ->
            [ SessionEnded ]

        Just (Search.Address address) ->
            [ ReplaceAddress address ]

        Nothing ->
            []
