module Chrome exposing (Command(..), Env, Msg, State, announce, announceExcused, bell, caution, clearToasts, focusShell, forPerson, init, listen, overlays, reset, saved, start, subscription, update)

{-| The parts of the frame that belong to no page: the command palette, the shortcut sheet, the
toasts and the global shortcuts. Main owns one `State`, passes the settings and permissions in an
`Env` and acts on the route the update asks for.
-}

import Api
import Api.Catalogue exposing (SearchGroup)
import Api.Views
import Bell
import Copy.Chrome as Copy
import Html
import Klar
import Klar.Api as KlarApi
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.Search
import Route exposing (Route)
import RouteTitle
import Url.Builder


{-| `writes` holds the `Idempotency-Key`s of the Undo; `keys` is the keyboard's.
-}
type alias State =
    { palette : CommandPalette.State
    , help : ShortcutHelp.State
    , toasts : Toast.State Msg
    , keys : Shortcut.State
    , hits : Remote (List SearchGroup)
    , bell : Bell.Model
    , writes : KlarApi.Keys
    }


{-| What the chrome needs to know about the person: the settings and the permissions.
-}
type alias Env =
    { settings : Settings
    , permissions : List String
    , guardian : Bool
    , route : Route
    }


{-| What the chrome asks of the application: open a page, or save the form on the page.
-}
type Command
    = Open Route
    | SaveForm
    | Step Int
    | Changed
    | Undone
    | Ended


{-| The settings and permissions of the person, and the page they are on.
-}
forPerson : Settings -> List String -> Route -> Env
forPerson settings granted route =
    { settings = settings, permissions = granted, guardian = List.member "portal.read" granted, route = route }


type Msg
    = OpenPalette
    | OpenHelp
    | Go Route
    | Save
    | StepDate Int
    | PaletteMsg CommandPalette.Msg
    | HelpMsg ShortcutHelp.Msg
    | ToastMsg Toast.Msg
    | KeysMsg Shortcut.Msg
    | Focused
    | GotHits String (Result Remote.Problem (List SearchGroup))
    | RetryHits
    | BellMsg Bell.Msg
    | UndoExcuse Int
    | GotUndo (KlarApi.Reply Int)
    | FocusToasts


{-| The seed of the visit; the keys of the Undo and those of the bell are made from it.
-}
init : String -> State
init seed =
    from { writes = KlarApi.keys (seed ++ "-undo"), bell = Bell.init (KlarApi.keys (seed ++ "-bell")) }


{-| The state for the next person. The keys go on where they were, so none is used again.
-}
reset : State -> State
reset state =
    from { writes = state.writes, bell = Bell.reset state.bell }


from : { writes : KlarApi.Keys, bell : Bell.Model } -> State
from kept =
    { palette = CommandPalette.init "palette"
    , help = ShortcutHelp.init "shortcut-help"
    , toasts = Toast.init "toasts"
    , keys = Shortcut.init
    , hits = Remote.NotAsked
    , bell = kept.bell
    , writes = kept.writes
    }


{-| The places the person may go to by keyboard: every route of the navigation they may open. The daily ones have
keys of their own; the rest are in the command palette.
-}
type alias Place =
    { route : Route, title : String, icon : Icon.Icon, keys : Maybe Shortcut.Keys }


places : Env -> List Place
places env =
    let
        place ( route, icon, second ) =
            { route = route
            , title = RouteTitle.title (Settings.locale env.settings) route
            , icon = icon
            , keys = second |> Maybe.map (\char -> Shortcut.sequence [ Shortcut.char 'g', Shortcut.char char ])
            }
    in
    [ ( Route.home env.guardian, Icon.home, Just 'h' )
    , ( Route.Students, Icon.users, Just 's' )
    , ( Route.Guardians, Icon.userCircle, Just 'g' )
    , ( Route.Admissions, Icon.userPlus, Just 'a' )
    , ( Route.Courses, Icon.book, Just 'c' )
    , ( Route.Sections, Icon.layers, Just 'e' )
    , ( Route.Rooms, Icon.building, Just 'r' )
    , ( Route.Timetable, Icon.calendar, Just 'l' )
    , ( Route.TermCalendar, Icon.calendar, Nothing )
    , ( Route.Cover, Icon.userCheck, Just 'u' )
    , ( Route.Registers, Icon.check, Just 'd' )
    , ( Route.Notices, Icon.fileText, Nothing )
    , ( Route.AbsenceLog, Icon.list, Just 'o' )
    , ( Route.Followups, Icon.users, Nothing )
    , ( Route.Messages, Icon.mail, Just 'm' )
    , ( Route.Gradebooks, Icon.clipboard, Just 'b' )
    , ( Route.Approvals, Icon.check, Just 'p' )
    , ( Route.ReportCards, Icon.fileText, Just 'k' )
    , ( Route.AttendanceReport, Icon.barChart, Nothing )
    , ( Route.GradesReport, Icon.barChart, Nothing )
    , ( Route.Invoices, Icon.creditCard, Just 'v' )
    , ( Route.Payments, Icon.fileText, Just 'y' )
    , ( Route.FeeItems, Icon.list, Nothing )
    , ( Route.FeesReport, Icon.barChart, Nothing )
    , ( Route.BillingRun, Icon.receipt, Nothing )
    , ( Route.StaffList, Icon.users, Just 't' )
    , ( Route.AdminUsers, Icon.key, Nothing )
    , ( Route.AdminRoles, Icon.shieldCheck, Nothing )
    , ( Route.AuditLog, Icon.shield, Nothing )
    , ( Route.AdminSchool, Icon.settings, Nothing )
    , ( Route.PortalAbsence, Icon.fileText, Nothing )
    , ( Route.PortalMessages, Icon.mail, Just 'm' )
    , ( Route.Search, Icon.search, Just 'q' )
    , ( Route.Settings, Icon.settings, Just 'i' )
    ]
        |> List.filter (\( route, _, _ ) -> Route.allowed env.permissions route)
        |> List.map place


shortcuts : Env -> List (Shortcut.Shortcut Msg)
shortcuts env =
    let
        locale =
            Settings.locale env.settings
    in
    (Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (Copy.groupGeneral locale) (Copy.openPalette locale) OpenPalette
        |> Shortcut.inInputs
    )
        :: (Shortcut.shortcut (Shortcut.function 8) (Copy.groupGeneral locale) (Copy.goToNotices locale) FocusToasts |> Shortcut.inInputs)
        :: Shortcut.shortcut (Shortcut.char '?') (Copy.groupGeneral locale) (Copy.showShortcuts locale) OpenHelp
        :: (List.filterMap
                (\place ->
                    place.keys
                        |> Maybe.map (\keys -> Shortcut.shortcut keys (Copy.groupNavigation locale) (Copy.goTo locale place.title) (Go place.route))
                )
                (places env)
                ++ formShortcuts env
           )


{-| `n` on the students list opens the form for a new student; Ctrl+S saves a student form, also from a field.
-}
formShortcuts : Env -> List (Shortcut.Shortcut Msg)
formShortcuts env =
    let
        locale =
            Settings.locale env.settings
    in
    case env.route of
        Route.Students ->
            if List.member "student.write" env.permissions then
                [ Shortcut.shortcut (Shortcut.char 'n') (Copy.groupForms locale) (Copy.newStudent locale) (Go Route.StudentNew) ]

            else
                []

        Route.Timetable ->
            [ Shortcut.shortcut (Shortcut.char 't') (Copy.groupTimetable locale) (Copy.keyToday locale) (StepDate 0)
            , Shortcut.shortcut (Shortcut.char '[') (Copy.groupTimetable locale) (Copy.keyPrevious locale) (StepDate -1)
            , Shortcut.shortcut (Shortcut.char ']') (Copy.groupTimetable locale) (Copy.keyNext locale) (StepDate 1)
            ]

        Route.Register _ ->
            [ saveShortcut locale ]

        Route.Gradebook _ ->
            [ saveShortcut locale ]

        Route.StudentNew ->
            [ saveShortcut locale ]

        Route.ApplicationNew ->
            [ saveShortcut locale ]

        Route.InvoiceNew ->
            [ saveShortcut locale ]

        Route.InvoiceEdit _ ->
            [ saveShortcut locale ]

        Route.ApplicationEdit _ ->
            [ saveShortcut locale ]

        Route.StudentEdit _ ->
            [ saveShortcut locale ]

        _ ->
            []


saveShortcut : Locale -> Shortcut.Shortcut Msg
saveShortcut locale =
    Shortcut.shortcut (Shortcut.mod (Shortcut.char 's')) (Copy.groupForms locale) (Copy.saveForm locale) Save
        |> Shortcut.inInputs


{-| Takes away the toasts still showing, when a page starts a new save: an old "saved" must not read as the new one.
-}
clearToasts : State -> State
clearToasts state =
    { state | toasts = Toast.dismissAll state.toasts }


{-| A success toast for something the person did on a page, with a title of the page's own.
-}
announce : String -> String -> State -> ( State, Cmd Msg )
announce =
    announceIn Theme.Success


{-| A warning toast for something that was not done, or that someone else did meanwhile.
-}
caution : String -> String -> State -> ( State, Cmd Msg )
caution =
    announceIn Theme.Warning


announceIn : Theme.Tone -> String -> String -> State -> ( State, Cmd Msg )
announceIn tone title body state =
    let
        ( toasts, cmd ) =
            Toast.push [ Toast.tone tone, Toast.title title, Toast.message body ] state.toasts
    in
    ( { state | toasts = toasts }, Cmd.map ToastMsg cmd )


{-| "12 absences marked as excused" with an Undo that takes the batch back (S34).
-}
announceExcused : Settings -> String -> String -> Int -> State -> ( State, Cmd Msg )
announceExcused settings title body batch state =
    let
        ( toasts, cmd ) =
            Toast.push
                [ Toast.tone Theme.Success
                , Toast.title title
                , Toast.message body
                , Toast.key "excuse-batch"
                , Toast.duration 20000
                , Toast.action (Copy.undo (Settings.locale settings)) (UndoExcuse batch)
                ]
                state.toasts
    in
    ( { state | toasts = toasts }, Cmd.map ToastMsg cmd )


{-| The attribute for `AppShell.shortcuts`.
-}
listen : Env -> State -> Html.Attribute Msg
listen env state =
    Shortcut.listen KeysMsg (shortcuts env) state.keys


{-| Key presses while nothing has focus (the page has just loaded); `listen` takes the rest.
-}
subscription : Env -> State -> Sub Msg
subscription e state =
    Sub.batch
        [ Shortcut.subscription KeysMsg (shortcuts e) state.keys
        , if hasBell e then
            Sub.map BellMsg (Bell.subscription state.bell)

          else
            Sub.none
        ]


hasBell : Env -> Bool
hasBell e =
    List.member "student.read" e.permissions


{-| The first read of the bell, when a member of staff has signed in.
-}
start : Env -> State -> Cmd Msg
start e state =
    if hasBell e then
        Cmd.map BellMsg (Bell.start e.settings state.bell)

    else
        Cmd.none


{-| The bell for the header, empty for a guardian.
-}
bell : Env -> State -> Html.Html Msg
bell e state =
    if hasBell e then
        Html.map BellMsg (Bell.view e.settings state.bell)

    else
        Html.text ""


{-| Puts focus on the shell root (`app-shell`, focusable through `AppShell.shortcuts`) when a
session starts. With focus on the page body only `subscription` hears a key, and it cannot stop
the browser: Ctrl+K would also reach the browser's own address-bar shortcut and take focus away
from the palette it opened. Inside the shell `listen` hears it and prevents that.
-}
focusShell : Cmd Msg
focusShell =
    Klar.focus "app-shell" Focused


{-| The answer to saving the preferences on the server: a toast either way.
-}
saved : Settings -> Result e () -> State -> ( State, Cmd Msg )
saved settings result state =
    let
        locale =
            Settings.locale settings

        ( tone, title, message ) =
            case result of
                Ok () ->
                    ( Theme.Success, Copy.toastSavedTitle locale, Copy.toastSavedBody locale )

                Err _ ->
                    ( Theme.Danger, Copy.toastFailedTitle locale, Copy.toastFailedBody locale )

        ( toasts, cmd ) =
            Toast.push [ Toast.tone tone, Toast.title title, Toast.message message ] state.toasts
    in
    ( { state | toasts = toasts }, Cmd.map ToastMsg cmd )


canSearch : Env -> Bool
canSearch env =
    List.member "student.read" env.permissions


searchHits : Env -> String -> Cmd Msg
searchHits env typed =
    Api.get (Settings.locale env.settings)
        (Url.Builder.absolute [ "api", "search" ] [ Url.Builder.string "q" typed ])
        Api.Catalogue.searchDecoder
        (GotHits typed)


{-| The hits of the server's search as palette items: the pages that exist, with the kind and the detail as the description.
-}
hitItems : Locale -> List SearchGroup -> List (CommandPalette.Item Msg)
hitItems locale groups =
    Page.Search.items groups
        |> List.concatMap
            (\g ->
                List.map
                    (\h ->
                        CommandPalette.item h.label (Go (Route.fromPath h.path))
                            |> CommandPalette.withDescription (Page.Search.groupName locale g.kind ++ " - " ++ h.detail)
                            |> CommandPalette.withKeywords [ h.label ]
                    )
                    g.items
            )


{-| The answer is the route to open, when the person picked a place.
-}
update : Env -> Msg -> State -> ( State, Cmd Msg, Maybe Command )
update env msg state =
    case msg of
        OpenPalette ->
            let
                ( palette, cmd ) =
                    CommandPalette.open "" state.palette
            in
            ( { state | palette = palette, hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd, Nothing )

        OpenHelp ->
            let
                ( help, cmd ) =
                    ShortcutHelp.open "" state.help
            in
            ( { state | help = help }, Cmd.map HelpMsg cmd, Nothing )

        Go route ->
            ( state, Cmd.none, Just (Open route) )

        Save ->
            ( state, Cmd.none, Just SaveForm )

        StepDate n ->
            ( state, Cmd.none, Just (Step n) )

        Focused ->
            ( state, Cmd.none, Nothing )

        BellMsg inner ->
            let
                ( next, cmd, out ) =
                    Bell.update env.settings inner state.bell
            in
            ( { state | bell = next }
            , Cmd.map BellMsg cmd
            , case out of
                Bell.Moved ->
                    Just Changed

                Bell.Open route ->
                    Just (Open route)

                Bell.Ended ->
                    Just Ended

                Bell.Stay ->
                    Nothing
            )

        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner state.palette

                typed =
                    String.trim (CommandPalette.query palette)

                searching =
                    typed /= String.trim (CommandPalette.query state.palette) && canSearch env && String.length typed >= 2 && String.length typed <= 100
            in
            if searching then
                ( { state | palette = palette, hits = Remote.Loading }
                , Cmd.batch [ Cmd.map PaletteMsg cmd, searchHits env typed ]
                , Nothing
                )

            else if typed /= String.trim (CommandPalette.query state.palette) then
                ( { state | palette = palette, hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd, Nothing )

            else
                ( { state | palette = palette }, Cmd.map PaletteMsg cmd, Nothing )

        GotHits asked result ->
            if asked /= String.trim (CommandPalette.query state.palette) then
                ( state, Cmd.none, Nothing )

            else
                ( { state | hits = Remote.fromResult result }, Cmd.none, Nothing )

        RetryHits ->
            let
                typed =
                    String.trim (CommandPalette.query state.palette)
            in
            ( { state | hits = Remote.Loading }, searchHits env typed, Nothing )

        HelpMsg inner ->
            let
                ( help, cmd ) =
                    ShortcutHelp.update inner state.help
            in
            ( { state | help = help }, Cmd.map HelpMsg cmd, Nothing )

        FocusToasts ->
            ( state, Cmd.map ToastMsg (Toast.focus state.toasts), Nothing )

        UndoExcuse batch ->
            let
                ( writes, sending ) =
                    Api.Views.revertExcuse (Settings.locale env.settings) batch GotUndo state.writes
            in
            ( { state | writes = writes }, sending, Nothing )

        GotUndo reply ->
            let
                ( writes, result ) =
                    KlarApi.settle reply state.writes

                locale =
                    Settings.locale env.settings

                ( toasts, cmd ) =
                    Toast.push
                        (case result of
                            Ok count ->
                                [ Toast.tone Theme.Success, Toast.message (Copy.undone locale count) ]

                            Err failure ->
                                [ Toast.tone Theme.Danger, Toast.message (Api.reason locale failure) ]
                        )
                        state.toasts
            in
            ( { state | toasts = toasts, writes = writes }
            , Cmd.map ToastMsg cmd
            , case result of
                Err failure ->
                    if KlarApi.sessionEnded failure then
                        Just Ended

                    else
                        Just Undone

                Ok _ ->
                    Just Undone
            )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner state.toasts
            in
            ( { state | toasts = toasts }, Cmd.map ToastMsg cmd, Nothing )

        KeysMsg inner ->
            let
                ( keys, fired ) =
                    Shortcut.update (shortcuts env) inner state.keys

                next =
                    { state | keys = keys }
            in
            case fired of
                Just again ->
                    update env again next

                Nothing ->
                    ( next, Cmd.none, Nothing )


{-| The three overlays, for `AppShell.overlays`: always all three, the toasts are a live region.
-}
overlays : Env -> State -> List (Overlay.Overlay Msg)
overlays env state =
    let
        locale =
            Settings.locale env.settings

        navigation =
            CommandPalette.section (Copy.groupNavigation locale)
                (List.map
                    (\place ->
                        CommandPalette.item (Copy.goTo locale place.title) (Go place.route)
                            |> CommandPalette.withIcon place.icon
                            |> (place.keys |> Maybe.map CommandPalette.withShortcut |> Maybe.withDefault identity)
                            |> CommandPalette.withKeywords [ place.title ]
                    )
                    (places env)
                )

        general =
            CommandPalette.section (Copy.groupGeneral locale)
                (CommandPalette.item (Copy.showShortcuts locale) OpenHelp
                    |> CommandPalette.withIcon Icon.keyboard
                    |> CommandPalette.withShortcut (Shortcut.char '?')
                    |> List.singleton
                    |> (\items ->
                            if List.member "student.write" env.permissions then
                                items ++ [ CommandPalette.item (Copy.newStudent locale) (Go Route.StudentNew) |> CommandPalette.withIcon Icon.plus ]

                            else
                                items
                       )
                    |> (\items ->
                            if List.member "attendance.amend" env.permissions then
                                items ++ [ CommandPalette.item (RouteTitle.title locale Route.NoticeNew) (Go Route.NoticeNew) |> CommandPalette.withIcon Icon.plus ]

                            else
                                items
                       )
                )
    in
    [ CommandPalette.view PaletteMsg
        [ CommandPalette.sections
            (if canSearch env then
                [ navigation
                , general
                , CommandPalette.remote (RouteTitle.title locale Route.Search) (Remote.map (hitItems locale) state.hits)
                    |> CommandPalette.onRetry RetryHits
                    |> CommandPalette.withEmptyText (Locale.pick locale { nb = "Ingen treff", en = "No results" })
                ]

             else
                [ navigation, general ]
            )
        , CommandPalette.placeholder (Copy.palettePlaceholder locale)
        , CommandPalette.settings env.settings
        ]
        state.palette
    , ShortcutHelp.view HelpMsg
        [ ShortcutHelp.title (Copy.helpTitle locale), ShortcutHelp.settings env.settings ]
        (shortcuts env)
        state.help
    , Toast.view ToastMsg [ Toast.settings env.settings ] state.toasts
    ]
