module Chrome exposing (Command(..), Env, Msg, State, announce, focusShell, forPerson, init, listen, notify, overlays, saved, subscription, update)

{-| The parts of the frame that belong to no page: the command palette, the shortcut sheet, the
toasts and the global shortcuts. Main owns one `State`, passes the settings and permissions in an
`Env` and acts on the route the update asks for.
-}

import Copy.Chrome as Copy
import Html
import Klar
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Klar.Toast as Toast
import Route exposing (Route)


type alias State =
    { palette : CommandPalette.State
    , help : ShortcutHelp.State
    , toasts : Toast.State Msg
    , keys : Shortcut.State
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
    | PaletteMsg CommandPalette.Msg
    | HelpMsg ShortcutHelp.Msg
    | ToastMsg Toast.Msg
    | KeysMsg Shortcut.Msg
    | Focused


init : State
init =
    { palette = CommandPalette.init "palette"
    , help = ShortcutHelp.init "shortcut-help"
    , toasts = Toast.init "toasts"
    , keys = Shortcut.init
    }


{-| The places the person may go to by keyboard: the routes of the navigation they may open.
-}
type alias Place =
    { route : Route, title : String, icon : Icon.Icon, keys : Shortcut.Keys }


places : Env -> List Place
places env =
    let
        locale =
            Settings.locale env.settings

        sequence second =
            Shortcut.sequence [ Shortcut.char 'g', Shortcut.char second ]
    in
    List.filterMap identity
        [ Just { route = Route.home env.guardian, title = Route.title locale (Route.home env.guardian), icon = Icon.home, keys = sequence 'h' }
        , if List.member "student.read" env.permissions then
            Just { route = Route.Students, title = Route.title locale Route.Students, icon = Icon.users, keys = sequence 's' }

          else
            Nothing
        , if List.member "guardian.read" env.permissions then
            Just { route = Route.Guardians, title = Route.title locale Route.Guardians, icon = Icon.userCircle, keys = sequence 'g' }

          else
            Nothing
        , Just { route = Route.Settings, title = Route.title locale Route.Settings, icon = Icon.settings, keys = sequence 'i' }
        ]


shortcuts : Env -> List (Shortcut.Shortcut Msg)
shortcuts env =
    let
        locale =
            Settings.locale env.settings
    in
    (Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (Copy.groupGeneral locale) (Copy.openPalette locale) OpenPalette
        |> Shortcut.inInputs
    )
        :: Shortcut.shortcut (Shortcut.char '?') (Copy.groupGeneral locale) (Copy.showShortcuts locale) OpenHelp
        :: (List.map
                (\place ->
                    Shortcut.shortcut place.keys (Copy.groupNavigation locale) (Copy.goTo locale place.title) (Go place.route)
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

        Route.StudentNew ->
            [ saveShortcut locale ]

        Route.StudentEdit _ ->
            [ saveShortcut locale ]

        _ ->
            []


saveShortcut : Locale -> Shortcut.Shortcut Msg
saveShortcut locale =
    Shortcut.shortcut (Shortcut.mod (Shortcut.char 's')) (Copy.groupForms locale) (Copy.saveForm locale) Save
        |> Shortcut.inInputs


{-| A toast for something the person did on a page (a student saved).
-}
notify : Settings -> String -> State -> ( State, Cmd Msg )
notify settings body state =
    let
        ( toasts, cmd ) =
            Toast.push [ Toast.tone Theme.Success, Toast.title (Copy.studentSaved (Settings.locale settings)), Toast.message body ] state.toasts
    in
    ( { state | toasts = toasts }, Cmd.map ToastMsg cmd )


{-| A success toast with a title of the page's own (a bulk change).
-}
announce : String -> String -> State -> ( State, Cmd Msg )
announce title body state =
    let
        ( toasts, cmd ) =
            Toast.push [ Toast.tone Theme.Success, Toast.title title, Toast.message body ] state.toasts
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
    Shortcut.subscription KeysMsg (shortcuts e) state.keys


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
            ( { state | palette = palette }, Cmd.map PaletteMsg cmd, Nothing )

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

        Focused ->
            ( state, Cmd.none, Nothing )

        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner state.palette
            in
            ( { state | palette = palette }, Cmd.map PaletteMsg cmd, Nothing )

        HelpMsg inner ->
            let
                ( help, cmd ) =
                    ShortcutHelp.update inner state.help
            in
            ( { state | help = help }, Cmd.map HelpMsg cmd, Nothing )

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
                            |> CommandPalette.withShortcut place.keys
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
                )
    in
    [ CommandPalette.view PaletteMsg
        [ CommandPalette.sections [ navigation, general ]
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
