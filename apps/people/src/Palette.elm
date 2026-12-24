module Palette exposing (Config, Model, Msg(..), close, help, init, open, shortcuts, update, view, visited)

{-| The command palette (Mod+K) and the shortcuts of the application. The palette has the
sections Go to (by permission), Actions, then what the server finds for the text (people,
departments, leave requests: the first three of each kind and "All results"), and the
last five records that were opened.
-}

import Api exposing (Failure)
import Api.Home exposing (SearchResult)
import Copy.Leave as C
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Route exposing (Route)
import Ui


type alias Config msg =
    { settings : Settings
    , permissions : List String
    , toMsg : Msg -> msg
    , go : Route -> msg
    , visit : String -> Route -> msg
    , search : String -> msg
    , toggleLanguage : msg
    , toggleMode : msg
    }


{-| The palette, what the server found for its text, the last records opened and the
shortcut help. The shell holds one of these and passes its messages on.
-}
type alias Model =
    { palette : CommandPalette.State
    , hits : Remote SearchResult
    , recent : List ( String, Route )
    , help : ShortcutHelp.State
    }


type Msg
    = Open
    | Inner CommandPalette.Msg
    | GotHits String (Result Failure SearchResult)
    | Retry
    | OpenHelp
    | HelpMsg ShortcutHelp.Msg


init : Model
init =
    { palette = CommandPalette.init "palette"
    , hits = Remote.NotAsked
    , recent = []
    , help = ShortcutHelp.init "shortcut-help"
    }


open : Model -> ( Model, Cmd Msg )
open model =
    CommandPalette.open "" model.palette
        |> Tuple.mapBoth (\palette -> { model | palette = palette, hits = Remote.NotAsked }) (Cmd.map Inner)


{-| A picked item closes the palette, whichever way it was picked.
-}
close : Model -> ( Model, Cmd Msg )
close model =
    CommandPalette.close model.palette
        |> Tuple.mapBoth (\palette -> { model | palette = palette }) (Cmd.map Inner)


{-| The record is remembered, the last five.
-}
visited : String -> Route -> Model -> Model
visited label route model =
    { model | recent = ( label, route ) :: List.filter (\( _, other ) -> other /= route) model.recent |> List.take 5 }


{-| The last value says the session has ended (a 401 from the search).
-}
update : Locale -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update lang msg model =
    case msg of
        Open ->
            open model |> withoutEnd

        Inner inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner model.palette

                text =
                    String.trim (CommandPalette.query palette)
            in
            if CommandPalette.query palette /= CommandPalette.query model.palette then
                if text == "" then
                    ( { model | palette = palette, hits = Remote.NotAsked }, Cmd.map Inner cmd, False )

                else
                    ( { model | palette = palette, hits = Remote.Loading }, Cmd.batch [ Cmd.map Inner cmd, Api.Home.search lang text GotHits ], False )

            else
                ( { model | palette = palette }, Cmd.map Inner cmd, False )

        GotHits asked result ->
            -- An answer to a text that is no longer the palette's comes too late.
            if asked == String.trim (CommandPalette.query model.palette) then
                ( { model | hits = Ui.settle model.hits result }, Cmd.none, Ui.expired result )

            else
                ( model, Cmd.none, False )

        Retry ->
            ( { model | hits = Remote.Loading }, Api.Home.search lang (String.trim (CommandPalette.query model.palette)) GotHits, False )

        OpenHelp ->
            ShortcutHelp.open "" model.help
                |> Tuple.mapBoth (\help_ -> { model | help = help_ }) (Cmd.map HelpMsg)
                |> withoutEnd

        HelpMsg inner ->
            ShortcutHelp.update inner model.help
                |> Tuple.mapBoth (\help_ -> { model | help = help_ }) (Cmd.map HelpMsg)
                |> withoutEnd


withoutEnd : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Bool )
withoutEnd ( model, cmd ) =
    ( model, cmd, False )


{-| The dialog that lists the shortcuts.
-}
help : { settings : Settings, toMsg : Msg -> msg } -> List (Shortcut.Shortcut msg) -> Model -> Overlay msg
help config list model =
    ShortcutHelp.view (HelpMsg >> config.toMsg)
        [ ShortcutHelp.settings config.settings
        , ShortcutHelp.title (Locale.pick (Settings.locale config.settings) { nb = "Hurtigtaster", en = "Keyboard shortcuts" })
        , ShortcutHelp.extra (pageKeys (Settings.locale config.settings))
        ]
        list
        model.help


{-| Keys that work inside one part of a page: the part listens to them itself, the help only
lists them.
-}
pageKeys : Locale -> List { group : String, label : String, keys : Shortcut.Keys }
pageKeys lang =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        inbox label keys =
            { group = pick "I innboksen" "In the Inbox", label = label, keys = keys }

        grid label keys =
            { group = pick "I rutenett (lønnsbånd, lønnsoppgjør, kalibrering)" "In a grid (bands, pay round, calibration)", label = label, keys = keys }

        tree label keys =
            { group = pick "I organisasjonstreet" "In the organization tree", label = label, keys = keys }
    in
    [ inbox (pick "Godkjenn" "Approve") (Shortcut.char 'a')
    , inbox (pick "Avslå" "Reject") (Shortcut.char 'x')
    , inbox (pick "Angre siste avgjørelse" "Undo my last decision") (Shortcut.char 'u')
    , inbox (pick "Åpne" "Open") (Shortcut.char 'e')
    , grid (pick "Rediger cellen, og bekreft" "Edit the cell, and confirm") Shortcut.enter
    , grid (pick "Fyll nedover" "Fill down") (Shortcut.mod (Shortcut.char 'd'))
    , grid (pick "Angre" "Undo") (Shortcut.mod (Shortcut.char 'z'))
    , tree (pick "Velg avdelingen eller personen" "Choose the department or the person") Shortcut.space
    ]


perKind : Int
perKind =
    3


view : Config msg -> Model -> Overlay msg
view config model =
    let
        state =
            model.palette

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
                ++ permitted "calendar.view" [ go (pick "Fraværskalender" "Absence calendar") Icon.calendar Route.LeaveCalendar |> CommandPalette.withKeywords [ "calendar", "absence", "kalender" ] |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'c' ]) ]
                ++ permitted "leave.viewAll" [ go (pick "Saldo" "Leave balances") Icon.list Route.LeaveBalances |> CommandPalette.withKeywords [ "balances", "saldo" ] ]
                ++ permitted "reports.compensation" [ go (pick "Likestillingsredegjørelse" "Equality statement") Icon.barChart Route.ReportEquality ]
                ++ permitted "documents.manage" [ go (pick "Dokumenter" "Documents") Icon.fileText Route.Documents ]
                ++ permitted "leave.manage" [ go (pick "Permisjonsregler" "Leave policies") Icon.settings Route.LeavePolicies |> CommandPalette.withKeywords [ "policies", "regler" ] ]
                ++ permitted "checklists.work" [ go (pick "Opplæring og avslutning" "Onboarding and offboarding") Icon.check Route.Checklists |> CommandPalette.withKeywords [ "checklists", "onboarding", "offboarding", "sjekklister" ] ]
                ++ permitted "audit.view" [ go (pick "Revisjonslogg" "Audit log") Icon.list Route.Audit |> CommandPalette.withKeywords [ "audit", "log" ] ]
                ++ permitted "users.manage" [ go (pick "Brukere" "Users") Icon.users Route.AdminUsers ]
                ++ permitted "roles.manage" [ go (pick "Roller og tillatelser" "Roles and permissions") Icon.lock (Route.AdminRoles Nothing) ]

        actions =
            permitted "leave.request"
                [ go (pick "Søk om fravær" "Request time off") Icon.calendar Route.LeaveNew
                , go (pick "Meld sykdom" "Report sick") Icon.calendar (Route.AbsenceNew Nothing)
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

        documents hits =
            List.map
                (\d -> visit d.title d.employeeName Icon.file (Route.EmployeeDocuments d.employeeId))
                (List.take perKind hits.documents)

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
    CommandPalette.view (Inner >> config.toMsg)
        [ CommandPalette.settings config.settings
        , CommandPalette.placeholder (pick "Søk etter ansatte, avdelinger og sider" "Search people, departments and screens")
        , CommandPalette.ariaLabel (pick "Kommandopalett" "Command palette")
        , CommandPalette.recent (List.map (\( label, route ) -> CommandPalette.item label (config.go route) |> CommandPalette.withIcon Icon.clock) model.recent)
        , CommandPalette.sections
            ([ CommandPalette.section (pick "Gå til" "Go to") screens
             , CommandPalette.section (pick "Handlinger" "Actions") actions
             , CommandPalette.remote (pick "Ansatte" "People") (Remote.map people model.hits)
                |> CommandPalette.onRetry (config.toMsg Retry)
                |> CommandPalette.withEmptyText (pick "Ingen ansatte" "No people")
             , CommandPalette.remote (pick "Avdelinger" "Departments") (Remote.map departments model.hits)
                |> CommandPalette.withEmptyText (pick "Ingen avdelinger" "No departments")
             , CommandPalette.remote (pick "Fraværssøknader" "Leave requests") (Remote.map leave model.hits)
                |> CommandPalette.withEmptyText (pick "Ingen fraværssøknader" "No leave requests")
             , CommandPalette.remote (pick "Dokumenter" "Documents") (Remote.map documents model.hits)
                |> CommandPalette.withEmptyText (pick "Ingen dokumenter" "No documents")
             ]
                ++ everything
            )
        ]
        state


{-| Every shortcut of the application, in one list: the palette, the help, the go-to
sequences (`g` then a letter) and "request time off" (`n` then `l`). The help lists the
same list.
-}
shortcuts : Locale -> List String -> { palette : msg, help : msg, search : msg, go : Route -> msg } -> List (Shortcut.Shortcut msg)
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
    , Shortcut.shortcut (Shortcut.char '/') (pick "Navigasjon" "Navigation") (pick "Gå til søkefeltet i listen, ellers kommandopaletten" "Go to the search box of the list, otherwise the command palette") msgs.search
    , sequence 'g' 'h' (pick "Navigasjon" "Navigation") (pick "Gå til oversikten" "Go to Home") (msgs.go Route.Dashboard)
    , sequence 'g' 'i' (pick "Navigasjon" "Navigation") (pick "Gå til innboksen" "Go to Inbox") (msgs.go Route.Inbox)
    , sequence 'g' 'p' (pick "Navigasjon" "Navigation") (pick "Gå til ansatte" "Go to People") (msgs.go Route.Directory)
    , sequence 'g' 'o' (pick "Navigasjon" "Navigation") (pick "Gå til organisasjonen" "Go to Organization") (msgs.go Route.Org)
    , sequence 'g' 'r' (pick "Navigasjon" "Navigation") (pick "Gå til vurderinger" "Go to Reviews") (msgs.go Route.Reviews)
    ]
        ++ (if List.member "calendar.view" permissions then
                [ sequence 'g' 'c' (pick "Navigasjon" "Navigation") (pick "Gå til fraværskalenderen" "Go to the absence calendar") (msgs.go Route.LeaveCalendar) ]

            else
                []
           )
        ++ (if List.member "leave.request" permissions then
                [ sequence 'g' 'l' (pick "Navigasjon" "Navigation") (pick "Gå til mitt fravær" "Go to My time off") (msgs.go Route.Leave)
                , sequence 'n' 'l' (pick "Handlinger" "Actions") (pick "Søk om fravær" "Request time off") (msgs.go Route.LeaveNew)
                ]

            else
                []
           )
