module Pages exposing (Pages, none)

{-| The model of the page the person is on. Main holds one `Pages`; entering a route fills the
field of its page and leaving it (a new route, a sign-out) empties them all, so no data of
another page or another person stays.
-}

import Page.Account as Account
import Page.Admin as Admin
import Page.Backlog as Backlog
import Page.Board as Board
import Page.Home as Home
import Page.Issue as Issue
import Page.IssueForm as IssueForm
import Page.Issues.Types as IssuesT
import Page.Logs as Logs
import Page.Projects as Projects
import Page.ReportVelocity as ReportVelocity
import Page.Search as Search
import Page.Sprints.Types as SprintsT
import Page.Views as Views
import Page.Workspace as Workspace


type alias Pages =
    { account : Maybe Account.Model
    , admin : Maybe Admin.Model
    , issues : Maybe IssuesT.Model
    , my : Maybe IssuesT.Model
    , views : Maybe Views.Model
    , issue : Maybe Issue.Model
    , issueForm : Maybe IssueForm.Model
    , projects : Maybe Projects.Model
    , sprints : Maybe SprintsT.Model
    , board : Maybe Board.Model
    , backlog : Maybe Backlog.Model
    , dashboard : Maybe Home.Model
    , velocity : Maybe ReportVelocity.Model
    , workspace : Maybe Workspace.Model
    , logs : Maybe Logs.Model
    , search : Maybe Search.Model
    }


none : Pages
none =
    { account = Nothing
    , admin = Nothing
    , issues = Nothing
    , my = Nothing
    , views = Nothing
    , issue = Nothing
    , issueForm = Nothing
    , projects = Nothing
    , sprints = Nothing
    , board = Nothing
    , backlog = Nothing
    , dashboard = Nothing
    , velocity = Nothing
    , workspace = Nothing
    , logs = Nothing
    , search = Nothing
    }
