module Palette exposing (Action(..), Env, Model, Msg, Out(..), init, open, overlays, shellAttributes, subscription, update)

{-| The command palette (`Mod+K`), the keyboard shortcuts of the application and of the page shown,
and their help (`?`). What an item or a key does is an `Action` that Main carries out. Every
shortcut is in the one list of `shortcuts`, so the help always says what the keys do, and `g r`
cannot also be the `r` of the exception queue.
-}

import Api exposing (User)
import Api.Search as Search exposing (Hit)
import Context exposing (Context)
import Copy.Palette as Words
import Html.Attributes
import Klar
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.CommandPalette as CommandPalette
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Icon.Calendar as Calendar
import Klar.Icon.Logistics as Logistics
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Navigation
import Page.Exceptions as Exceptions
import Route exposing (Route)
import RoutePages


type Action
    = Open Route
    | SetLocale Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | ToggleLive
    | SignOut
    | ToRoutes RoutePages.Msg
    | ToExceptions Exceptions.Msg


type Out
    = Stay
    | Run Action
    | Expired Remote.Problem


type alias Env =
    { context : Context, user : User, route : Route, paused : Bool }


type alias Model =
    { palette : CommandPalette.State
    , help : ShortcutHelp.State
    , keys : Shortcut.State
    , hits : Remote (List Hit)
    , recent : List Hit
    }


type Msg
    = PaletteMsg CommandPalette.Msg
    | HelpMsg ShortcutHelp.Msg
    | KeyMsg Shortcut.Msg
    | Got String (Result Remote.Problem (List Hit))
    | Retry
    | Pick (Maybe Hit) Action
    | OpenPalette
    | OpenHelp
    | FindInList
    | Focused


init : Model
init =
    { palette = CommandPalette.init "palette"
    , help = ShortcutHelp.init "shortcut-help"
    , keys = Shortcut.init
    , hits = Remote.NotAsked
    , recent = []
    }


{-| Opens the palette, for the search field of the top bar.
-}
open : Msg
open =
    OpenPalette


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner model.palette

                text =
                    String.trim (CommandPalette.query palette)

                next =
                    { model | palette = palette }
            in
            if CommandPalette.query palette == CommandPalette.query model.palette then
                ( next, Cmd.map PaletteMsg cmd, Stay )

            else if String.length text < 2 then
                ( { next | hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd, Stay )

            else
                ( { next | hits = Remote.Loading }, Cmd.batch [ Cmd.map PaletteMsg cmd, Search.find text (Got text) ], Stay )

        HelpMsg inner ->
            let
                ( help, cmd ) =
                    ShortcutHelp.update inner model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd, Stay )

        KeyMsg inner ->
            let
                ( keys, fired ) =
                    Shortcut.update (shortcuts env) inner model.keys
            in
            case fired of
                Just next ->
                    update env next { model | keys = keys }

                Nothing ->
                    ( { model | keys = keys }, Cmd.none, Stay )

        Got asked result ->
            if asked /= String.trim (CommandPalette.query model.palette) then
                -- the answer to a text that is no longer there
                ( model, Cmd.none, Stay )

            else
                ( { model | hits = Remote.settle model.hits result }
                , Cmd.none
                , case result of
                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            Expired failure

                        else
                            Stay

                    Ok _ ->
                        Stay
                )

        Retry ->
            let
                text =
                    String.trim (CommandPalette.query model.palette)
            in
            ( { model | hits = Remote.Loading }, Search.find text (Got text), Stay )

        Pick hit action ->
            ( { model
                | recent =
                    case hit of
                        Just h ->
                            h :: List.filter (\r -> ( r.kind, r.id ) /= ( h.kind, h.id )) model.recent |> List.take 5

                        Nothing ->
                            model.recent
              }
            , Cmd.none
            , Run action
            )

        OpenPalette ->
            let
                ( palette, cmd ) =
                    CommandPalette.open "" model.palette
            in
            ( { model | palette = palette, hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd, Stay )

        OpenHelp ->
            let
                ( help, cmd ) =
                    ShortcutHelp.open "" model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd, Stay )

        FindInList ->
            ( model, listSearch env.route |> Maybe.map (\id -> Klar.focus id Focused) |> Maybe.withDefault Cmd.none, Stay )

        Focused ->
            ( model, Cmd.none, Stay )


{-| The DOM id of the search field of the list shown.
-}
listSearch : Route -> Maybe String
listSearch route =
    if Route.key route == "search" then
        Just "search-text"

    else if List.member route [ Route.Orders, Route.Routes, Route.Customers, Route.Drivers, Route.Vehicles, Route.Audit ] then
        Just (Route.key route ++ "-search")

    else
        Nothing



-- KEYS


can : Env -> String -> Bool
can env permission =
    env.user.role /= "driver" && List.member permission env.user.permissions


day : Env -> Int -> String
day env offset =
    Date.fromPosix (Settings.zone env.context.settings) env.context.now |> Date.addDays offset |> Date.toIso


shortcuts : Env -> List (Shortcut Msg)
shortcuts env =
    let
        word =
            Words.word env.context.locale

        go permission letter route label =
            if can env permission then
                [ Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char letter ]) (word "goTo") label (Pick Nothing (Open route)) ]

            else
                []

        title =
            Route.title env.context.locale
    in
    List.concat
        [ [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (word "helpGroup") (word "openPalette") OpenPalette |> Shortcut.inInputs
          , Shortcut.shortcut (Shortcut.char '?') (word "helpGroup") (word "help") OpenHelp
          ]
        , go "order.read" 'o' Route.Orders (title Route.Orders)
        , go "route.read" 'p' (Route.Plan (day env 1) Nothing) (word "planTomorrow")
        , go "route.read" 'd' (Route.Dispatch (day env 0) Nothing) (title (Route.Dispatch "" Nothing))
        , go "exception.read" 'e' Route.Exceptions (title Route.Exceptions)
        , go "shift.read" 's' Route.Schedule (title Route.Schedule)
        , go "report.read" 'r' Route.ReportOnTime (title Route.ReportOnTime)
        , if can env "order.write" then
            [ Shortcut.shortcut (Shortcut.char 'n') (word "create") (word "newOrder") (Pick Nothing (Open Route.OrderNew)) ]

          else
            []
        , if listSearch env.route == Nothing then
            []

          else
            [ Shortcut.shortcut (Shortcut.char '/') (word "page") (word "find") FindInList ]
        , pageShortcuts env
        ]


{-| The keys of the page shown. They are here and not on the page, because a key reaches only what
is around the focus, and after a navigation the focus is on the shell's content, outside the page.
-}
pageShortcuts : Env -> List (Shortcut Msg)
pageShortcuts env =
    let
        key keys label action =
            Shortcut.shortcut keys (Words.word env.context.locale "page") (Words.word env.context.locale label) (Pick Nothing action)

        days toRoute date =
            case Date.fromIso date of
                Just current ->
                    [ key (Shortcut.char '[') "previousDay" (Open (toRoute (Date.toIso (Date.addDays -1 current))))
                    , key (Shortcut.char ']') "nextDay" (Open (toRoute (Date.toIso (Date.addDays 1 current))))
                    ]

                Nothing ->
                    []
    in
    case env.route of
        Route.Plan date depot ->
            days (\next -> Route.Plan next depot) date

        Route.Dispatch date depot ->
            days (\next -> Route.Dispatch next depot) date

        Route.RouteSequence _ ->
            if can env "route.plan" then
                [ key (Shortcut.mod (Shortcut.char 'z')) "undo" (ToRoutes RoutePages.undo)
                , key (Shortcut.mod (Shortcut.shift (Shortcut.char 'z'))) "redo" (ToRoutes RoutePages.redo)
                , key (Shortcut.mod (Shortcut.char 's')) "save" (ToRoutes RoutePages.save) |> Shortcut.inInputs
                ]

            else
                []

        _ ->
            if Route.key env.route == "exceptions" && can env "exception.resolve" then
                [ key (Shortcut.char 'a') "acknowledge" (ToExceptions Exceptions.AcknowledgeSelected)
                , key (Shortcut.char 'r') "resolve" (ToExceptions Exceptions.ToResolution)
                ]

            else
                []


subscription : Env -> Model -> Sub Msg
subscription env model =
    Shortcut.subscription KeyMsg (shortcuts env) model.keys


{-| What the shell takes: the search field of the top bar, and the keys on its root.
-}
shellAttributes : Env -> (Msg -> msg) -> Model -> List (AppShell.Attribute msg)
shellAttributes env toMsg model =
    [ AppShell.onSearch (toMsg OpenPalette)
    , AppShell.searchPlaceholder (Words.word env.context.locale "topBar")
    , AppShell.shortcuts (Html.Attributes.map toMsg (Shortcut.listen KeyMsg (shortcuts env) model.keys))
    ]



-- VIEW


overlays : Env -> Model -> List (Overlay.Overlay Msg)
overlays env model =
    let
        locale =
            env.context.locale

        word =
            Words.word locale

        text =
            String.trim (CommandPalette.query model.palette)
    in
    [ CommandPalette.view PaletteMsg
        [ CommandPalette.sections
            (List.concat
                [ if String.length text < 2 then
                    []

                  else
                    [ CommandPalette.remote (word "hits")
                        (Remote.map (\hits -> List.map (hitItem locale) hits ++ allItem env text) model.hits)
                        |> CommandPalette.onRetry Retry
                        |> CommandPalette.withEmptyText (word "noHits")
                    ]
                , [ CommandPalette.section (word "goTo") (places env) ]
                , case creations env of
                    [] ->
                        []

                    items ->
                        [ CommandPalette.section (word "create") items ]
                , [ CommandPalette.section (word "actions") (actions env) ]
                ]
            )
        , CommandPalette.recent (List.map (hitItem locale) model.recent)
        , CommandPalette.placeholder (word "placeholder")
        , CommandPalette.ariaLabel (word "palette")
        , CommandPalette.settings env.context.settings
        ]
        model.palette
    , ShortcutHelp.view HelpMsg
        [ ShortcutHelp.title (word "helpTitle")
        , ShortcutHelp.extra (componentKeys env)
        , ShortcutHelp.settings env.context.settings
        ]
        (shortcuts env)
        model.help
    ]


{-| Keys that Klar's own components handle on the page shown.
-}
componentKeys : Env -> List { group : String, label : String, keys : Shortcut.Keys }
componentKeys env =
    let
        entry label keys =
            { group = Words.word env.context.locale "page", label = Words.word env.context.locale label, keys = keys }
    in
    case Route.key env.route of
        "exceptions" ->
            [ entry "queueMove" (Shortcut.char 'j'), entry "queueBack" (Shortcut.char 'k') ]

        "schedule" ->
            [ entry "scheduleMove" Shortcut.right ]

        _ ->
            []


hitItem : Locale -> Hit -> CommandPalette.Item Msg
hitItem locale hit =
    CommandPalette.item hit.title (Pick (Just hit) (Open (Search.path hit)))
        |> CommandPalette.withDescription (Words.describe locale hit)
        |> CommandPalette.withId (hit.kind ++ "-" ++ String.fromInt hit.id)
        |> CommandPalette.withIcon
            (case hit.kind of
                "order" ->
                    Icon.package

                "customer" ->
                    Icon.users

                "route" ->
                    Logistics.route

                "driver" ->
                    Icon.userCheck

                _ ->
                    Icon.truck
            )


allItem : Env -> String -> List (CommandPalette.Item Msg)
allItem env text =
    [ CommandPalette.item (Words.showAll env.context.locale text) (Pick Nothing (Open (Route.Search (Just text))))
        |> CommandPalette.withIcon Icon.search
    ]


places : Env -> List (CommandPalette.Item Msg)
places env =
    Navigation.places env.context env.user
        |> List.map
            (\place ->
                CommandPalette.item place.label (Pick Nothing (Open place.route))
                    |> CommandPalette.withIcon place.icon
                    |> CommandPalette.withId ("go-" ++ Route.key place.route)
            )


creations : Env -> List (CommandPalette.Item Msg)
creations env =
    let
        new permission label route icon =
            if can env permission then
                Just (CommandPalette.item (Words.word env.context.locale label) (Pick Nothing (Open route)) |> CommandPalette.withIcon icon)

            else
                Nothing
    in
    List.filterMap identity
        [ new "order.write" "newOrder" Route.OrderNew Icon.package
        , new "customer.write" "newCustomer" Route.CustomerNew Icon.users
        , new "route.plan" "newRoute" (Route.Plan (day env 1) Nothing) Logistics.route
        , new "shift.write" "newShift" Route.Schedule Calendar.calendarClock
        , new "maintenance.write" "newWorkOrder" Route.WorkOrderNew Icon.wrench
        ]


actions : Env -> List (CommandPalette.Item Msg)
actions env =
    let
        word =
            Words.word env.context.locale

        item label icon action =
            CommandPalette.item (word label) (Pick Nothing action) |> CommandPalette.withIcon icon
    in
    [ item "language"
        Icon.globe
        (SetLocale
            (if env.context.locale == Locale.nb then
                Locale.en

             else
                Locale.nb
            )
        )
    , if Settings.mode env.context.settings == Theme.Dark then
        item "light" Icon.sun (SetMode Theme.Light)

      else
        item "dark" Icon.moon (SetMode Theme.Dark)
    , if Settings.density env.context.settings == Theme.Compact then
        item "normal" Icon.rows (SetDensity Theme.Normal)

      else
        item "compact" Icon.rows (SetDensity Theme.Compact)
    , if env.paused then
        item "resume" Icon.play ToggleLive

      else
        item "pause" Icon.pause ToggleLive
    , CommandPalette.item (word "help") OpenHelp |> CommandPalette.withIcon Icon.keyboard |> CommandPalette.withShortcut (Shortcut.char '?')
    , item "signOut" Icon.logOut SignOut
    ]
