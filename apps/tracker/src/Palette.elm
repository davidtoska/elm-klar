module Palette exposing (Choice(..), Input, Model, Msg, init, isOpen, open, overlay, update)

{-| The command palette (Ctrl+K): navigation, create, "Switch project", the commands of the open issue
(`assign ola`, `status done`) and the server's search, with the issue whose key was typed exactly
first. The palette owns its state and its requests; what a pick means is Main's (`Choice`).
-}

import Api exposing (Failure)
import Api.Search exposing (Hits)
import Context exposing (Context)
import Copy.Flow as Flow
import Copy.Frame as F
import Copy.Import as Import
import Copy.Roadmap as R
import Copy.Triage as Triage
import Klar.CommandPalette as CommandPalette exposing (Item)
import Klar.Icon as Icon
import Klar.Locale as Locale
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Search as Search
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Page.Issue as Issue
import Route exposing (Route(..))
import Shortcuts exposing (Target(..))
import Url


type Choice
    = GoRoute Route
    | GoTarget Target
    | Switch String
    | Create
    | Help
    | OnIssue Issue.Msg
    | SeeAll String


type alias Model =
    { state : CommandPalette.State
    , hits : Remote Hits
    , projects : List Api.Project
    , generation : Int
    }


type Msg
    = Inner CommandPalette.Msg
    | Pick Choice
    | Got Int (Result Failure Hits)
    | GotProjects (Result Failure (List Api.Project))
    | Retry


{-| What the palette needs of the page it is over.
-}
type alias Input =
    { allowed : Route -> Bool
    , issue : Maybe { key : String, people : List Api.User, moves : List { key : String, name : String } }
    , recent : List String
    }


init : Model
init =
    { state = CommandPalette.init "palette", hits = Remote.NotAsked, projects = [], generation = 0 }


isOpen : Model -> Bool
isOpen model =
    CommandPalette.isOpen model.state


open : Model -> ( Model, Cmd Msg )
open model =
    let
        ( state, cmd ) =
            CommandPalette.open "" model.state
    in
    ( { model | state = state, hits = Remote.NotAsked }
    , Cmd.batch [ Cmd.map Inner cmd, Api.get "projects?pageSize=100" Api.projectsDecoder GotProjects ]
    )


{-| The pick, when there is one.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Choice )
update ctx msg model =
    case msg of
        Inner inner ->
            let
                before =
                    CommandPalette.query model.state

                ( state, cmd ) =
                    CommandPalette.update inner model.state

                text =
                    CommandPalette.query state

                moved =
                    { model | state = state }
            in
            if text /= before then
                ask ctx text moved |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map Inner cmd, c ], Nothing ))

            else
                ( moved, Cmd.map Inner cmd, Nothing )

        Pick choice ->
            ( model, Cmd.none, Just choice )

        Got generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | hits = Remote.settle model.hits (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

        GotProjects (Ok projects) ->
            ( { model | projects = List.filter (not << .archived) projects }, Cmd.none, Nothing )

        GotProjects (Err _) ->
            ( model, Cmd.none, Nothing )

        Retry ->
            let
                ( m, c ) =
                    ask ctx (CommandPalette.query model.state) model
            in
            ( m, c, Nothing )


{-| A search for what was typed, unless it is a command word with an argument.
-}
ask : Context -> String -> Model -> ( Model, Cmd Msg )
ask ctx text model =
    let
        l =
            Settings.locale ctx.settings

        argument =
            CommandPalette.argument (templates l) model.state
    in
    if String.length text < 2 || argument /= text then
        ( { model | hits = Remote.NotAsked }, Cmd.none )

    else
        ( { model | generation = model.generation + 1, hits = Remote.Loading }
        , Api.get ("search?q=" ++ Url.percentEncode text) Api.Search.hitsDecoder (Got (model.generation + 1))
        )


{-| Items that only carry the command words, to find the argument of what was typed.
-}
templates : Locale.Locale -> List (Item Msg)
templates l =
    List.map (\word -> CommandPalette.item word Retry |> CommandPalette.withCommand word) [ F.assignWord l, F.statusWord l, F.switchWord l ]


overlay : Context -> Input -> Model -> Overlay Msg
overlay ctx input model =
    let
        l =
            Settings.locale ctx.settings

        argument =
            CommandPalette.argument (templates l) model.state

        typed =
            CommandPalette.query model.state

        command word =
            String.toLower typed |> String.startsWith (String.toLower word)

        pick label choice =
            CommandPalette.item label (Pick choice)

        keys target =
            case target of
                Dashboard ->
                    'd'

                Issues ->
                    'i'

                Backlog ->
                    'l'

                Board ->
                    'b'

                Sprints ->
                    's'

                Roadmap ->
                    'r'

                Projects ->
                    'p'

                Activity ->
                    'a'

                Audit ->
                    'u'

                Flow ->
                    'f'

                Triage ->
                    't'

                Trash ->
                    'x'

                Calendar ->
                    'k'

                Import ->
                    'm'

        go target label =
            if input.allowed (Shortcuts.routeOf target) then
                Just (pick label (GoTarget target) |> CommandPalette.withIcon Icon.arrowRight |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char (keys target) ]))

            else
                Nothing

        navigation =
            List.filterMap identity
                [ go Dashboard (F.goDashboard l)
                , go Issues (F.goIssues l)
                , go Backlog (F.goBacklog l)
                , go Board (F.goBoard l)
                , go Sprints (F.goSprints l)
                , go Roadmap (R.goRoadmap l)
                , go Projects (F.goProjects l)
                , go Activity (F.goActivity l)
                , go Audit (F.goAudit l)
                , go Flow (Flow.goFlow l)
                , go Calendar (R.goCalendar l)
                , go Triage (Triage.goTriage l)
                , go Import (Import.goImport l)
                , go Trash (Flow.goTrash l)
                ]

        create =
            if input.allowed NewIssueRoute then
                [ pick (F.newIssue l) Create
                    |> CommandPalette.withIcon Icon.plus
                    |> CommandPalette.withShortcut (Shortcut.char 'c')
                    |> CommandPalette.withKeywords [ "new", "create", "add", "ny", "opprett" ]
                ]

            else
                []

        help =
            pick (F.helpLabel l) Help |> CommandPalette.withIcon Icon.help |> CommandPalette.withShortcut (Shortcut.char '?')

        -- A project is chosen to work in it, and the board opens: nothing for one who may not see it.
        switches =
            input.allowed BoardRoute

        switch =
            model.projects
                |> List.filter (\p -> switches && (argument == typed || Search.matches argument (p.key ++ " " ++ p.name)))
                |> List.map (\p -> pick (F.switchProject l (p.key ++ " " ++ p.name)) (Switch p.key) |> CommandPalette.withCommand (F.switchWord l) |> CommandPalette.withId ("switch-" ++ p.key))

        issueSection =
            case input.issue of
                Just issue ->
                    if not (input.allowed (EditIssueRoute issue.key)) then
                        []

                    else
                        [ CommandPalette.section (F.sectionThisIssue l issue.key)
                            (List.map
                                (\u -> pick (F.assignTo l u.name) (OnIssue (Issue.assignMsg u.id)) |> CommandPalette.withCommand (F.assignWord l) |> CommandPalette.withId ("assign-" ++ String.fromInt u.id))
                                (List.filter (\u -> argument == typed || Search.matches argument u.name) issue.people)
                                ++ List.map
                                    (\m -> pick (F.moveTo l m.name) (OnIssue (Issue.moveMsg m.key)) |> CommandPalette.withCommand (F.statusWord l) |> CommandPalette.withId ("move-" ++ m.key))
                                    (List.filter (\m -> argument == typed || Search.matches argument m.name) issue.moves)
                                ++ [ pick (F.editLabel l) (GoRoute (EditIssueRoute issue.key)) |> CommandPalette.withIcon Icon.edit ]
                            )
                        ]

                Nothing ->
                    []

        -- An issue key opens its issue without waiting for the search, until the search says there is none.
        typedKey =
            issueKeyOf typed
                |> Maybe.andThen
                    (\key ->
                        case Remote.toMaybe model.hits of
                            Just _ ->
                                Nothing

                            Nothing ->
                                Just (pick key (GoRoute (IssueRoute key)) |> CommandPalette.withIcon Icon.arrowUpRight |> CommandPalette.withId ("typed-" ++ key))
                    )

        found =
            if command (F.assignWord l) || command (F.statusWord l) || command (F.switchWord l) then
                []

            else
                [ CommandPalette.remote (F.sectionIssues l) (Remote.map (.issues >> List.map issueItem) model.hits)
                    |> CommandPalette.onRetry Retry
                    |> CommandPalette.withEmptyText (F.searchNothing l)
                ]
                    ++ (if switches then
                            [ CommandPalette.remote (F.sectionProjects l) (Remote.map (.projects >> List.map projectItem) model.hits)
                                |> CommandPalette.withEmptyText (F.searchNothing l)
                            ]

                        else
                            []
                       )
                    ++ [ CommandPalette.section ""
                            (if String.length typed >= 2 then
                                [ pick (F.searchAll l typed) (SeeAll typed) |> CommandPalette.withIcon Icon.search |> CommandPalette.withId "see-all" ]

                             else
                                []
                            )
                       ]

        issueItem i =
            pick i.key (GoRoute (IssueRoute i.key)) |> CommandPalette.withDescription i.title |> CommandPalette.withId ("issue-" ++ i.key)

        projectItem p =
            pick (F.switchProject l (p.key ++ " " ++ p.name)) (Switch p.key) |> CommandPalette.withId ("hit-" ++ p.key)
    in
    CommandPalette.view Inner
        [ CommandPalette.sections
            (CommandPalette.section (F.sectionIssues l) (List.filterMap identity [ typedKey ])
                :: issueSection
                ++ [ CommandPalette.section (F.groupGoTo l) navigation
                   , CommandPalette.section (F.groupCreate l) (create ++ [ help ])
                   , CommandPalette.section (F.sectionProjects l) switch
                   ]
                ++ found
            )
        , CommandPalette.recent (List.map (\key -> pick key (GoRoute (IssueRoute key)) |> CommandPalette.withIcon Icon.arrowUpRight |> CommandPalette.withId ("recent-" ++ key)) input.recent)
        , CommandPalette.placeholder (F.palettePlaceholder l)
        , CommandPalette.ariaLabel (F.paletteHint l)
        , CommandPalette.settings ctx.settings
        ]
        model.state


{-| `web-12` is the key `WEB-12`; anything else is no issue key.
-}
issueKeyOf : String -> Maybe String
issueKeyOf text =
    case String.split "-" (String.toUpper (String.trim text)) of
        [ project, number ] ->
            if String.length project >= 2 && String.length project <= 6 && String.all Char.isAlphaNum project && String.toInt number /= Nothing then
                Just (project ++ "-" ++ number)

            else
                Nothing

        _ ->
            Nothing
