module Palette exposing (Command(..), Env, Msg, Out(..), State, init, open, openHelp, overlays, update)

{-| The command palette (`Mod+K`) and the shortcut help (`?`). The palette lists places and
actions, takes command words with an argument (`ticket 120`, `status solved`), and asks
`GET /api/search` for tickets, messages, customers and organisations as the text settles.
It never imports `Types`: what an item does is a `Command` that Main carries out.
-}

import Api
import Api.Search as SearchApi exposing (Hit)
import Copy
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Route exposing (Route(..))
import Route.Sla


type Command
    = GoTo Route
    | TakeNext
    | SetLanguage String
    | SetMode String
    | TicketStatus String
    | AssignMe


type Out
    = Stay
    | Run Command
    | Expired


{-| What decides which items exist: the settings, the page, the permissions.
-}
type alias Env =
    { settings : Settings
    , route : Route
    , can : String -> Bool
    , singleKeys : Bool
    }


type alias State =
    { palette : CommandPalette.State
    , help : ShortcutHelp.State
    , hits : Remote (List Hit)
    , recent : List Hit
    }


type Msg
    = PaletteMsg CommandPalette.Msg
    | HelpMsg ShortcutHelp.Msg
    | GotHits String (Result Remote.Problem (List Hit))
    | Retry
    | Pick (Maybe Hit) Command
    | PickHelp


init : State
init =
    { palette = CommandPalette.init "palette"
    , help = ShortcutHelp.init "shortcut-help"
    , hits = Remote.NotAsked
    , recent = []
    }


open : State -> ( State, Cmd Msg )
open state =
    let
        ( palette, cmd ) =
            CommandPalette.open "" state.palette
    in
    ( { state | palette = palette, hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd )


openHelp : State -> ( State, Cmd Msg )
openHelp state =
    let
        ( help, cmd ) =
            ShortcutHelp.open "" state.help
    in
    ( { state | help = help }, Cmd.map HelpMsg cmd )


update : Locale -> Env -> Msg -> State -> ( State, Cmd Msg, Out )
update l env msg state =
    case msg of
        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner state.palette

                text =
                    CommandPalette.argument (commandItems l env "") palette

                changed =
                    CommandPalette.query palette /= CommandPalette.query state.palette
            in
            if changed && String.length (String.trim text) < 2 then
                ( { state | palette = palette, hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd, Stay )

            else if changed then
                ( { state | palette = palette, hits = Remote.Loading }
                , Cmd.batch [ Cmd.map PaletteMsg cmd, ask l text ]
                , Stay
                )

            else
                ( { state | palette = palette }, Cmd.map PaletteMsg cmd, Stay )

        HelpMsg inner ->
            let
                ( help, cmd ) =
                    ShortcutHelp.update inner state.help
            in
            ( { state | help = help }, Cmd.map HelpMsg cmd, Stay )

        GotHits text result ->
            if text == CommandPalette.argument (commandItems l env "") state.palette then
                case result of
                    Err error ->
                        if KlarApi.sessionEnded error then
                            ( state, Cmd.none, Expired )

                        else
                            ( { state | hits = Remote.settle state.hits (Err error) }, Cmd.none, Stay )

                    Ok hits ->
                        ( { state | hits = Remote.settle state.hits (Ok hits) }, Cmd.none, Stay )

            else
                ( state, Cmd.none, Stay )

        Retry ->
            let
                text =
                    CommandPalette.argument (commandItems l env "") state.palette
            in
            ( { state | hits = Remote.Loading }, ask l text, Stay )

        Pick hit command ->
            ( { state | recent = remember hit state.recent }, Cmd.none, Run command )

        PickHelp ->
            let
                ( next, cmd ) =
                    openHelp state
            in
            ( next, cmd, Stay )


remember : Maybe Hit -> List Hit -> List Hit
remember hit recent =
    case hit of
        Just h ->
            h :: List.filter (\r -> not (r.kind == h.kind && r.id == h.id)) recent |> List.take 5

        Nothing ->
            recent


ask : Locale -> String -> Cmd Msg
ask l text =
    Api.get l (SearchApi.url "" text 1) (D.map .items SearchApi.answer) (GotHits text)


overlays : Env -> List (Shortcut a) -> State -> List (Overlay.Overlay Msg)
overlays env shortcuts state =
    let
        l =
            Settings.locale env.settings

        text =
            CommandPalette.argument (commandItems l env "") state.palette
    in
    [ CommandPalette.view PaletteMsg
        [ CommandPalette.sections (sections l env text state)
        , CommandPalette.recent (List.map (hitItem l) state.recent)
        , CommandPalette.placeholder (Copy.p l "Søk eller skriv en kommando ..." "Search or type a command ...")
        , CommandPalette.ariaLabel (Copy.p l "Kommandopalett" "Command palette")
        , CommandPalette.settings env.settings
        ]
        state.palette
    , ShortcutHelp.view HelpMsg
        [ ShortcutHelp.title
            (if env.singleKeys then
                Copy.p l "Hurtigtaster" "Keyboard shortcuts"

             else
                Copy.p l "Hurtigtaster (enkelttaster er av i innstillingene)" "Keyboard shortcuts (single-key shortcuts are off in Settings)"
            )
        , ShortcutHelp.extra (editorKeys l env.route)
        , ShortcutHelp.settings env.settings
        ]
        shortcuts
        state.help
    ]


{-| The reply box's own key, where there is a reply box: the editor listens to it, not the page.
-}
editorKeys : Locale -> Route -> List { group : String, label : String, keys : Shortcut.Keys }
editorKeys l route =
    let
        send =
            [ { group = Copy.p l "Svar" "Reply", label = Copy.p l "Send svaret, i svarfeltet" "Send the reply, in the reply box", keys = Shortcut.mod Shortcut.enter } ]
    in
    case route of
        Ticket _ ->
            send

        TicketAssist _ ->
            send

        Inbox _ _ ->
            send

        _ ->
            []


sections : Locale -> Env -> String -> State -> List (CommandPalette.Section Msg)
sections l env text state =
    let
        arg =
            text

        searchAll =
            if String.length (String.trim text) >= 2 then
                [ CommandPalette.section (Copy.p l "Søk" "Search")
                    [ CommandPalette.item (Copy.p l "Søk overalt etter «" "Search everywhere for \"" ++ text ++ Copy.p l "»" "\"")
                        (Pick Nothing (GoTo (Search text)))
                        |> CommandPalette.withIcon Icon.search
                        |> CommandPalette.withKeywords [ text ]
                    ]
                ]

            else
                []
    in
    [ CommandPalette.section (Copy.p l "Gå til" "Go to") (navigation l env)
    , CommandPalette.section (Copy.p l "Handlinger" "Actions") (actions l env arg)
    ]
        ++ ticketSection l env
        ++ searchAll
        ++ hitSections l state.hits


commandItems : Locale -> Env -> String -> List (CommandPalette.Item Msg)
commandItems l env arg =
    navigation l env ++ actions l env arg


go : Route -> Msg
go route =
    Pick Nothing (GoTo route)


navigation : Locale -> Env -> List (CommandPalette.Item Msg)
navigation l env =
    let
        entry route icon keys =
            CommandPalette.item (Route.title l route) (go route)
                |> CommandPalette.withIcon icon
                |> (case keys of
                        Just k ->
                            CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char k ])

                        Nothing ->
                            identity
                   )
                |> CommandPalette.withKeywords [ Route.href route ]

        keyed route icon k =
            entry route
                icon
                (if env.singleKeys then
                    Just k

                 else
                    Nothing
                )
    in
    [ keyed Dashboard Icon.barChart 'd'
    , keyed (Inbox "needsReply" Nothing) Icon.checkCircle 'i'
    , keyed (Tickets "") Icon.inbox 't'
    , keyed (Customers "") Icon.users 'c'
    , keyed (Organisations "") Icon.building 'o'
    , keyed (Search "") Icon.search 's'
    , keyed (Kb Nothing) Icon.book 'k'
    , entry Views Icon.search Nothing
    , entry (Shifts "") Icon.calendar Nothing
    , entry Settings Icon.settings Nothing
    ]
        ++ List.filterMap
            (\( route, icon ) ->
                if Route.permission route |> Maybe.map env.can |> Maybe.withDefault True then
                    Just (entry route icon Nothing)

                else
                    Nothing
            )
            [ ( Macros, Icon.messageSquare ), ( Sla Route.Sla.Overview, Icon.shieldCheck ), ( Automations, Icon.zap ), ( Audit, Icon.inbox ), ( CustomerImport, Icon.upload ), ( OrganisationNew, Icon.building ) ]


actions : Locale -> Env -> String -> List (CommandPalette.Item Msg)
actions l env arg =
    let
        mode =
            Theme.modeKey (Settings.mode env.settings)

        number =
            String.toInt (String.replace "#" "" arg)

        openTicket =
            case number of
                Just n ->
                    CommandPalette.item (Copy.p l "Åpne sak #" "Open ticket #" ++ String.fromInt n) (go (Ticket n))

                Nothing ->
                    CommandPalette.item (Copy.p l "Åpne sak ..." "Open ticket ...") (go NotFound)
                        |> CommandPalette.withDisabled (Copy.p l "Skriv saksnummeret etter «sak»" "Type the ticket number after \"ticket\"")
    in
    List.filterMap identity
        [ if env.can "ticket.create" then
            Just
                (CommandPalette.item (Copy.p l "Ny sak" "New ticket") (go NewTicket)
                    |> CommandPalette.withIcon Icon.plus
                    |> (if env.singleKeys then
                            CommandPalette.withShortcut (Shortcut.char 'c')

                        else
                            identity
                       )
                )

          else
            Nothing
        , if env.can "ticket.assignSelf" then
            Just
                (CommandPalette.item (Copy.p l "Ta neste sak" "Take next ticket") (Pick Nothing TakeNext)
                    |> CommandPalette.withKeywords [ "next", "neste", "take" ]
                )

          else
            Nothing
        , Just (openTicket |> CommandPalette.withCommand "ticket" |> CommandPalette.withCommand "sak" |> CommandPalette.withIcon Icon.inbox)
        , Just
            (if Settings.locale env.settings == Locale.nb then
                CommandPalette.item "Switch to English" (Pick Nothing (SetLanguage "en")) |> CommandPalette.withKeywords [ "language", "språk", "english" ]

             else
                CommandPalette.item "Bytt til norsk" (Pick Nothing (SetLanguage "nb")) |> CommandPalette.withKeywords [ "language", "språk", "norwegian", "norsk" ]
            )
        , Just
            (if mode == "dark" then
                CommandPalette.item (Copy.p l "Lyst tema" "Light mode") (Pick Nothing (SetMode "light")) |> CommandPalette.withKeywords [ "theme", "tema" ]

             else
                CommandPalette.item (Copy.p l "Mørkt tema" "Dark mode") (Pick Nothing (SetMode "dark")) |> CommandPalette.withKeywords [ "theme", "tema" ]
            )
        , Just
            (CommandPalette.item (Copy.p l "Hurtigtaster" "Keyboard shortcuts") PickHelp
                |> CommandPalette.withKeywords [ "help", "hjelp", "keys", "?" ]
            )
        ]


ticketSection : Locale -> Env -> List (CommandPalette.Section Msg)
ticketSection l env =
    let
        onTicket =
            case env.route of
                Ticket _ ->
                    True

                TicketAssist _ ->
                    True

                Inbox _ (Just _) ->
                    True

                _ ->
                    False

        status code label =
            CommandPalette.item (Copy.p l "Sett status: " "Set status: " ++ label) (Pick Nothing (TicketStatus code))
                |> CommandPalette.withKeywords [ "status " ++ code ]
    in
    if onTicket && env.can "ticket.update" then
        [ CommandPalette.section (Copy.p l "Denne saken" "This ticket")
            (mergeItem l env
                ++ [ CommandPalette.item (Copy.p l "Tildel meg" "Assign to me") (Pick Nothing AssignMe)
                        |> CommandPalette.withKeywords [ "assign", "tildel" ]
                   , status "open" (Copy.p l "åpen" "open")
                   , status "pending" (Copy.p l "venter" "pending")
                   , status "solved" (Copy.p l "løst" "solved")
                   ]
            )
        ]

    else
        []


{-| `merge`: open the merge screen of the ticket on the page (S31).
-}
mergeItem : Locale -> Env -> List (CommandPalette.Item Msg)
mergeItem l env =
    let
        ticket =
            case env.route of
                Ticket id ->
                    Just id

                TicketAssist id ->
                    Just id

                Inbox _ (Just id) ->
                    Just id

                _ ->
                    Nothing
    in
    case ticket of
        Just id ->
            if env.can "ticket.merge" then
                [ CommandPalette.item (Copy.p l "Slå sammen med en annen sak" "Merge into another ticket") (go (TicketMerge id Nothing))
                    |> CommandPalette.withKeywords [ "merge", "slå sammen" ]
                ]

            else
                []

        Nothing ->
            []


hitItem : Locale -> Hit -> CommandPalette.Item Msg
hitItem l hit =
    let
        route =
            case hit.kind of
                "ticket" ->
                    Ticket hit.id

                "message" ->
                    Ticket hit.ticketId

                "customer" ->
                    Customer hit.id

                "article" ->
                    KbArticle hit.id

                _ ->
                    Organisation hit.id

        label =
            if hit.kind == "ticket" then
                "#" ++ String.fromInt hit.id ++ " " ++ hit.title

            else
                hit.title
    in
    CommandPalette.item label (Pick (Just hit) (GoTo route))
        |> CommandPalette.withDescription
            (if hit.kind == "ticket" then
                Copy.statusName l hit.hint

             else
                hit.hint
            )
        |> CommandPalette.withId (hit.kind ++ "-" ++ String.fromInt hit.id)
        |> CommandPalette.withIcon
            (case hit.kind of
                "customer" ->
                    Icon.users

                "organisation" ->
                    Icon.building

                "article" ->
                    Icon.book

                _ ->
                    Icon.inbox
            )


hitSections : Locale -> Remote (List Hit) -> List (CommandPalette.Section Msg)
hitSections l hits =
    let
        title kind =
            case kind of
                "ticket" ->
                    Copy.p l "Saker" "Tickets"

                "message" ->
                    Copy.p l "Meldinger" "Messages"

                "customer" ->
                    Copy.p l "Kunder" "Customers"

                "article" ->
                    Copy.p l "Artikler" "Articles"

                _ ->
                    Copy.p l "Organisasjoner" "Organisations"

        ofKind kind list =
            List.filter (\h -> h.kind == kind) list |> List.map (hitItem l)
    in
    case hits of
        Remote.Loaded list ->
            case List.filter (\kind -> not (List.isEmpty (ofKind kind list))) SearchApi.kinds of
                [] ->
                    [ CommandPalette.remote (Copy.p l "Treff" "Hits") (Remote.map (\_ -> []) hits) ]

                present ->
                    List.map (\kind -> CommandPalette.remote (title kind) (Remote.Loaded (ofKind kind list))) present

        _ ->
            [ CommandPalette.remote (Copy.p l "Treff" "Hits") (Remote.map (\_ -> []) hits)
                |> CommandPalette.onRetry Retry
            ]
