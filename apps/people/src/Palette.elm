module Palette exposing (view)

{-| The command palette (Ctrl+K): the screens a person may open, then the employees
and departments the server finds for the text.
-}

import Api.Employee exposing (SearchResult)
import Copy
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Route exposing (Route)


view :
    { settings : Settings
    , permissions : List String
    , hits : Remote SearchResult
    , toMsg : CommandPalette.Msg -> msg
    , go : Route -> msg
    , retry : msg
    }
    -> CommandPalette.State
    -> Overlay msg
view config state =
    let
        lang : Locale
        lang =
            Settings.locale config.settings

        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        go label icon route =
            CommandPalette.item label (config.go route) |> CommandPalette.withIcon icon

        permitted permission entries =
            if List.member permission config.permissions then
                entries

            else
                []

        screens =
            [ go (Copy.navDashboard lang) Icon.home Route.Dashboard |> CommandPalette.withKeywords [ "home", "dashboard" ]
            , go (Copy.navDirectory lang) Icon.users Route.Directory |> CommandPalette.withKeywords [ "employees", "people", "ansatte" ]
            , go (pick "Organisasjon" "Organization") Icon.building Route.Departments |> CommandPalette.withKeywords [ "departments", "avdelinger", "org chart" ]
            , go (Copy.navLeave lang) Icon.calendar Route.Leave
            , go (Copy.navReviews lang) Icon.layers Route.Reviews
            , go (Copy.navSettings lang) Icon.settings Route.Settings
            ]
                ++ permitted "leave.approve" [ go (pick "Godkjenninger" "Leave approvals") Icon.check Route.Approvals |> CommandPalette.withKeywords [ "approve", "godkjenn" ] ]
                ++ permitted "audit.view" [ go (pick "Revisjonslogg" "Audit log") Icon.list Route.Audit |> CommandPalette.withKeywords [ "audit", "log" ] ]

        employeeItems : SearchResult -> List (CommandPalette.Item msg)
        employeeItems hits =
            List.map
                (\e ->
                    go (e.firstName ++ " " ++ e.lastName) Icon.user (Route.Employee e.id)
                        |> CommandPalette.withDescription (e.title ++ ", " ++ e.departmentName)
                )
                hits.employees

        departmentItems : SearchResult -> List (CommandPalette.Item msg)
        departmentItems hits =
            List.map (\d -> go d.name Icon.building (Route.Department d.id) |> CommandPalette.withDescription d.headName) hits.departments
    in
    CommandPalette.view config.toMsg
        [ CommandPalette.settings config.settings
        , CommandPalette.placeholder (pick "Søk etter ansatte, avdelinger og sider" "Search people, departments and screens")
        , CommandPalette.ariaLabel (pick "Kommandopalett" "Command palette")
        , CommandPalette.sections
            [ CommandPalette.section (pick "Sider" "Screens") screens
            , CommandPalette.remote (pick "Ansatte" "Employees") (Remote.map employeeItems config.hits)
                |> CommandPalette.onRetry config.retry
                |> CommandPalette.withEmptyText (pick "Ingen ansatte" "No employees")
            , CommandPalette.remote (pick "Avdelinger" "Departments") (Remote.map departmentItems config.hits)
                |> CommandPalette.withEmptyText (pick "Ingen avdelinger" "No departments")
            ]
        ]
        state
