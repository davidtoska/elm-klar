module Palette exposing (Config, shortcuts, view)

{-| The command palette (Mod+K) and the shortcuts of the application. The palette has the
sections Go to (by permission), Actions, then what the server finds for the text (people,
departments, leave requests: the first three of each kind and "All results"), and the
last five records that were opened.
-}

import Api.Home exposing (SearchResult)
import Copy.Leave as C
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Route exposing (Route)


type alias Config msg =
    { settings : Settings
    , permissions : List String
    , hits : Remote SearchResult
    , recent : List ( String, Route )
    , toMsg : CommandPalette.Msg -> msg
    , go : Route -> msg
    , visit : String -> Route -> msg
    , search : String -> msg
    , retry : msg
    , toggleLanguage : msg
    , toggleMode : msg
    }


perKind : Int
perKind =
    3


view : Config msg -> CommandPalette.State -> Overlay msg
view config state =
    let
        lang : Locale
        lang =
            Settings.locale config.settings

        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        can permission =
            List.member permission config.permissions

        permitted permission entries =
            if can permission then
                entries

            else
                []

        go label icon route =
            CommandPalette.item label (config.go route) |> CommandPalette.withIcon icon

        visit label description icon route =
            CommandPalette.item label (config.visit label route)
                |> CommandPalette.withIcon icon
                |> CommandPalette.withDescription description

        screens =
            [ go (pick "Oversikt" "Home") Icon.home Route.Dashboard |> CommandPalette.withKeywords [ "home", "dashboard", "hjem" ] |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'h' ])
            , go (pick "Innboks" "Inbox") Icon.inbox Route.Inbox |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'i' ])
            , go (pick "Ansatte" "Directory") Icon.users Route.Directory |> CommandPalette.withKeywords [ "employees", "people", "ansatte" ] |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'p' ])
            , go (pick "Organisasjon" "Organization") Icon.building Route.Org |> CommandPalette.withKeywords [ "departments", "avdelinger" ] |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'o' ])
            , go (pick "Vurderinger" "Reviews") Icon.layers Route.Reviews |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'r' ])
            , go (pick "Søk" "Search") Icon.search Route.Search
            , go (pick "Innstillinger" "Settings") Icon.settings Route.Settings
            ]
                ++ permitted "leave.request" [ go (pick "Mitt fravær" "My time off") Icon.calendar Route.Leave |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'l' ]) ]
                ++ (if can "leave.viewTeam" || can "leave.viewAll" then
                        [ go (pick "Fraværssøknader" "Leave requests") Icon.list Route.LeaveRequests ]

                    else
                        []
                   )
                ++ permitted "audit.view" [ go (pick "Revisjonslogg" "Audit log") Icon.list Route.Audit |> CommandPalette.withKeywords [ "audit", "log" ] ]
                ++ permitted "users.manage" [ go (pick "Brukere" "Users") Icon.users Route.AdminUsers ]
                ++ permitted "roles.manage" [ go (pick "Roller og tillatelser" "Roles and permissions") Icon.lock (Route.AdminRoles Nothing) ]

        actions =
            permitted "leave.request"
                [ go (pick "Søk om fravær" "Request time off") Icon.calendar Route.LeaveNew
                    |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'n', Shortcut.char 'l' ])
                ]
                ++ [ CommandPalette.item (pick "Bytt språk" "Switch language") config.toggleLanguage |> CommandPalette.withIcon Icon.globe |> CommandPalette.withKeywords [ "language", "norsk", "english" ]
                   , CommandPalette.item (pick "Mørk modus" "Dark mode") config.toggleMode |> CommandPalette.withIcon Icon.settings |> CommandPalette.withKeywords [ "dark", "light", "mode", "mørk", "lys" ]
                   ]

        people hits =
            List.map (\e -> visit (e.firstName ++ " " ++ e.lastName) (e.title ++ ", " ++ e.departmentName) Icon.user (Route.Employee e.id)) (List.take perKind hits.people)

        departments hits =
            List.map (\d -> visit d.name d.headName Icon.building (Route.Department d.id)) (List.take perKind hits.departments)

        leave hits =
            List.map
                (\l -> visit l.employeeName (C.kindName lang l.kind ++ ", " ++ C.dateRange lang l.startDate l.endDate) Icon.calendar (Route.LeaveRequest l.id))
                (List.take perKind hits.leave)

        text =
            String.trim (CommandPalette.query state)

        everything =
            if text == "" then
                []

            else
                [ CommandPalette.section (pick "Alle treff" "All results")
                    [ CommandPalette.item (pick "Alle treff for «" "All results for \"" ++ text ++ pick "»" "\"") (config.search text)
                        |> CommandPalette.withIcon Icon.search
                        |> CommandPalette.withKeywords [ text ]
                    ]
                ]
    in
    CommandPalette.view config.toMsg
        [ CommandPalette.settings config.settings
        , CommandPalette.placeholder (pick "Søk etter ansatte, avdelinger og sider" "Search people, departments and screens")
        , CommandPalette.ariaLabel (pick "Kommandopalett" "Command palette")
        , CommandPalette.recent (List.map (\( label, route ) -> CommandPalette.item label (config.go route) |> CommandPalette.withIcon Icon.clock) config.recent)
        , CommandPalette.sections
            ([ CommandPalette.section (pick "Gå til" "Go to") screens
             , CommandPalette.section (pick "Handlinger" "Actions") actions
             , CommandPalette.remote (pick "Ansatte" "People") (Remote.map people config.hits)
                |> CommandPalette.onRetry config.retry
                |> CommandPalette.withEmptyText (pick "Ingen ansatte" "No people")
             , CommandPalette.remote (pick "Avdelinger" "Departments") (Remote.map departments config.hits)
                |> CommandPalette.withEmptyText (pick "Ingen avdelinger" "No departments")
             , CommandPalette.remote (pick "Fraværssøknader" "Leave requests") (Remote.map leave config.hits)
                |> CommandPalette.withEmptyText (pick "Ingen fraværssøknader" "No leave requests")
             ]
                ++ everything
            )
        ]
        state


{-| Every shortcut of the application, in one list: the palette, the help, the go-to
sequences (`g` then a letter) and "request time off" (`n` then `l`). The help lists the
same list.
-}
shortcuts : Locale -> List String -> { palette : msg, help : msg, go : Route -> msg } -> List (Shortcut.Shortcut msg)
shortcuts lang permissions msgs =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        sequence first second group label message =
            Shortcut.shortcut (Shortcut.sequence [ Shortcut.char first, Shortcut.char second ]) group label message
    in
    [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (pick "Navigasjon" "Navigation") (pick "Åpne kommandopaletten" "Open the command palette") msgs.palette
        |> Shortcut.inInputs
    , Shortcut.shortcut (Shortcut.char '?') (pick "Hjelp" "Help") (pick "Vis hurtigtaster" "Show the keyboard shortcuts") msgs.help
    , sequence 'g' 'h' (pick "Navigasjon" "Navigation") (pick "Gå til oversikten" "Go to Home") (msgs.go Route.Dashboard)
    , sequence 'g' 'i' (pick "Navigasjon" "Navigation") (pick "Gå til innboksen" "Go to Inbox") (msgs.go Route.Inbox)
    , sequence 'g' 'p' (pick "Navigasjon" "Navigation") (pick "Gå til ansatte" "Go to People") (msgs.go Route.Directory)
    , sequence 'g' 'o' (pick "Navigasjon" "Navigation") (pick "Gå til organisasjonen" "Go to Organization") (msgs.go Route.Org)
    , sequence 'g' 'r' (pick "Navigasjon" "Navigation") (pick "Gå til vurderinger" "Go to Reviews") (msgs.go Route.Reviews)
    ]
        ++ (if List.member "leave.request" permissions then
                [ sequence 'g' 'l' (pick "Navigasjon" "Navigation") (pick "Gå til mitt fravær" "Go to My time off") (msgs.go Route.Leave)
                , sequence 'n' 'l' (pick "Handlinger" "Actions") (pick "Søk om fravær" "Request time off") (msgs.go Route.LeaveNew)
                ]

            else
                []
           )
