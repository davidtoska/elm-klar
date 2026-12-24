module Palette exposing (Do(..), Env, Model, Msg, Out(..), button, here, init, overlays, shortcuts, update, visited)

{-| The command palette (Mod+K), the overview of the shortcuts (?) and the shortcuts themselves.
Everything offered here is built from the person's own permissions, as the navigation is.
-}

import Api exposing (Failure)
import Api.Search exposing (Group, Hit)
import Context exposing (Context)
import Copy
import Copy.Find as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Locale as Locale
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Route
import Ui
import Url.Builder


type alias Model =
    { palette : CommandPalette.State
    , help : ShortcutHelp.State
    , hits : Remote (List Group)
    , recent : List Hit
    }


type Msg
    = Open
    | Help
    | PaletteMsg CommandPalette.Msg
    | HelpMsg ShortcutHelp.Msg
    | Hits String (Result Failure (List Group))
    | Seen (Result Failure (List Group))
    | Retry
    | Go String
    | Run Do


{-| What only Main can do.
-}
type Do
    = SwitchLanguage
    | Mode Theme.Mode
    | Density Theme.Density
    | SignOut
    | Create String
    | FocusSearch


type Out
    = Stay
    | Follow String
    | Perform Do
    | SignedOut Failure


{-| `href`: the page of a record for this person. `canLeave`: nothing unsaved is open.
-}
type alias Env =
    { ctx : Context, scope : String -> String, href : String -> String -> String, canLeave : Bool }


init : Model
init =
    { palette = CommandPalette.init "palette", help = ShortcutHelp.init "shortcut-help", hits = Remote.NotAsked, recent = [] }


{-| A record page was opened: its name comes from the search, and it is first among the recent.
-}
visited : (String -> String) -> String -> String -> Model -> ( Model, Cmd Msg )
visited scope kind id model =
    case List.filter (\hit -> hit.id == id) model.recent of
        hit :: _ ->
            ( { model | recent = remember hit model.recent }, Cmd.none )

        [] ->
            ( model
            , if List.member kind searched then
                Api.Search.one scope kind id Seen

              else
                Cmd.none
            )


{-| The kinds the server's search covers.
-}
searched : List String
searched =
    [ "customers", "requests", "quotations", "orders", "purchases", "suppliers", "products", "shipments", "invoices", "returns" ]


remember : Hit -> List Hit -> List Hit
remember hit recent =
    List.take 8 (hit :: List.filter (\other -> other.id /= hit.id) recent)


update : (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update scope msg model =
    case msg of
        Open ->
            let
                ( palette, cmd ) =
                    CommandPalette.open "" model.palette
            in
            ( { model | palette = palette, hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd, Stay )

        Help ->
            ShortcutHelp.open "" model.help |> (\( help, cmd ) -> ( { model | help = help }, Cmd.map HelpMsg cmd, Stay ))

        HelpMsg inner ->
            ShortcutHelp.update inner model.help |> (\( help, cmd ) -> ( { model | help = help }, Cmd.map HelpMsg cmd, Stay ))

        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner model.palette

                next =
                    { model | palette = palette }
            in
            if text palette == text model.palette then
                ( next, Cmd.map PaletteMsg cmd, Stay )

            else
                ask scope next |> (\( asked, request ) -> ( asked, Cmd.batch [ Cmd.map PaletteMsg cmd, request ], Stay ))

        Retry ->
            ask scope model |> (\( asked, request ) -> ( asked, request, Stay ))

        Hits asked result ->
            if asked /= text model.palette then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Err failure ->
                        if failure.status == 401 then
                            ( { model | palette = Tuple.first (CommandPalette.close model.palette) }, Cmd.none, SignedOut failure )

                        else
                            ( { model | hits = Remote.Failed (Api.failureProblem failure) }, Cmd.none, Stay )

                    Ok groups ->
                        ( { model | hits = Remote.Loaded groups }, Cmd.none, Stay )

        Seen (Ok groups) ->
            ( { model | recent = List.concatMap .items groups |> List.foldl remember model.recent }, Cmd.none, Stay )

        Seen (Err _) ->
            -- Only the list of recent records misses it; the page itself says what went wrong.
            ( model, Cmd.none, Stay )

        Go href ->
            ( model, Cmd.none, Follow href )

        Run what ->
            ( model, Cmd.none, Perform what )


text : CommandPalette.State -> String
text palette =
    String.trim (CommandPalette.query palette)


ask : (String -> String) -> Model -> ( Model, Cmd Msg )
ask scope model =
    let
        query =
            text model.palette
    in
    if String.length query < 2 then
        ( { model | hits = Remote.NotAsked }, Cmd.none )

    else
        ( { model | hits = Remote.Loading }, Api.Search.search scope query (Hits query) )


{-| The search button of the top bar, for those who do not know the key.
-}
button : Context -> Html Msg
button ctx =
    Button.iconOnly [ Button.ghost, Button.small, Button.id "open-palette", Button.onClick Open, Button.settings ctx.settings ] Icon.search (T.open ctx.locale)


{-| What the page of the address offers by keyboard: a list to search, a form for a new record, a
record to edit.
-}
type alias Here =
    { search : Bool, create : Bool, edit : Maybe String }


here : Here
here =
    { search = False, create = False, edit = Nothing }


{-| The keys that go to a page, `g` first; a page the person may not open has none.
-}
goKeys : List ( Char, String )
goKeys =
    [ ( 'h', "home" ), ( 'w', "work" ), ( 'o', "orders" ), ( 'q', "quotations" ), ( 'c', "customers" ), ( 'p', "products" ), ( 's', "stock" ), ( 'd', "delivery-board" ), ( 'i', "invoices" ) ]


places : Context -> List String
places ctx =
    List.concatMap Tuple.second (Ui.places ctx)


shortcuts : (Msg -> msg) -> Context -> Here -> List (Shortcut msg)
shortcuts toMsg ctx page =
    let
        locale =
            ctx.locale

        when condition shortcut =
            if condition then
                [ shortcut ]

            else
                []

        visible =
            places ctx
    in
    List.concat
        [ [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (T.groupMain locale) (T.open locale) (toMsg Open) |> Shortcut.inInputs
          , Shortcut.shortcut (Shortcut.char '?') (T.groupMain locale) (T.help locale) (toMsg Help)
          ]
        , when page.search (Shortcut.shortcut (Shortcut.char '/') (T.groupHere locale) (T.focusSearch locale) (toMsg (Run FocusSearch)))
        , when page.create (Shortcut.shortcut (Shortcut.char 'n') (T.groupHere locale) (T.newHere locale) (toMsg (Run (Create ""))))
        , case page.edit of
            Just href ->
                [ Shortcut.shortcut (Shortcut.char 'e') (T.groupHere locale) (T.editRecord locale) (toMsg (Go href)) ]

            Nothing ->
                []
        , goKeys
            |> List.filter (\( _, kind ) -> List.member kind visible)
            |> List.map (\( key, kind ) -> Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char key ]) (T.groupGo locale) (Copy.kind locale kind) (toMsg (Go (pageHref ctx kind))))
        ]


pageHref : Context -> String -> String
pageHref ctx kind =
    Route.href (Route.forKind ctx.user.actor.org kind)


{-| The kinds with a form for a new record; the server names the right to each `<kind>.create`.
-}
creatable : List String
creatable =
    [ "quotations", "orders", "customers", "requests", "products", "suppliers", "rfqs", "invoices", "returns", "work-items", "incidents", "documents" ]


overlays : Env -> List (Shortcut a) -> Model -> List (Overlay.Overlay Msg)
overlays env keys model =
    [ CommandPalette.view PaletteMsg
        [ CommandPalette.sections (sections env model)
        , CommandPalette.recent (List.map (hitItem env) model.recent)
        , CommandPalette.placeholder (T.placeholder env.ctx.locale)
        , CommandPalette.ariaLabel (T.open env.ctx.locale)
        , CommandPalette.settings env.ctx.settings
        ]
        model.palette
    , ShortcutHelp.view HelpMsg [ ShortcutHelp.title (T.help env.ctx.locale), ShortcutHelp.settings env.ctx.settings ] keys model.help
    ]


sections : Env -> Model -> List (CommandPalette.Section Msg)
sections env model =
    let
        ctx =
            env.ctx

        locale =
            ctx.locale

        settings =
            ctx.settings

        query =
            text model.palette

        found =
            case model.hits of
                Remote.NotAsked ->
                    []

                Remote.Loaded [] ->
                    [ CommandPalette.remote (T.results locale) (Remote.Loaded []) |> CommandPalette.withEmptyText (T.noHits locale query) ]

                Remote.Loaded groups ->
                    List.map (\group -> CommandPalette.remote (Copy.kind locale group.kind) (Remote.Loaded (List.map (hitItem env) group.items))) groups
                        ++ [ CommandPalette.remote (T.results locale)
                                (Remote.Loaded
                                    [ CommandPalette.item (T.searchFor locale query) (Go (Route.listHref ctx.user.actor.org "search" (String.dropLeft 1 (Url.Builder.toQuery [ Url.Builder.string "q" query ]))))
                                        |> CommandPalette.withIcon Icon.search
                                    ]
                                )
                           ]

                waiting ->
                    [ CommandPalette.remote (T.results locale) (Remote.map (always []) waiting) |> CommandPalette.onRetry Retry ]

        screens =
            CommandPalette.section (T.groupGo locale)
                (List.map
                    (\kind ->
                        CommandPalette.item (Copy.kind locale kind) (Go (pageHref ctx kind))
                            |> CommandPalette.withIcon (Ui.kindIcon kind)
                            |> CommandPalette.withId ("go-" ++ kind)
                            |> withKeys kind
                    )
                    (places ctx)
                    ++ [ CommandPalette.item (Copy.settings locale) (Go (Route.href (Route.Route ctx.user.actor.org Route.Settings))) |> CommandPalette.withIcon Icon.settings ]
                )

        create =
            case List.filter (\kind -> ctx.can (kind ++ ".create")) creatable of
                [] ->
                    []

                kinds ->
                    [ CommandPalette.section (T.groupCreate locale) (List.map (\kind -> CommandPalette.item (T.create locale kind) (Run (Create kind)) |> CommandPalette.withIcon Icon.plus) kinds) ]

        account =
            CommandPalette.section (T.groupSettings locale)
                [ CommandPalette.item (T.switchLanguage locale) (Run SwitchLanguage) |> CommandPalette.withKeywords [ "English", "Norsk", "language", "språk" ]
                , if Settings.mode settings == Theme.Dark then
                    CommandPalette.item (T.light locale) (Run (Mode Theme.Light))

                  else
                    CommandPalette.item (T.dark locale) (Run (Mode Theme.Dark))
                , if Settings.density settings == Theme.Compact then
                    CommandPalette.item (T.normal locale) (Run (Density Theme.Normal))

                  else
                    CommandPalette.item (T.compact locale) (Run (Density Theme.Compact))
                , CommandPalette.item (T.help locale) Help |> CommandPalette.withShortcut (Shortcut.char '?')
                , if env.canLeave then
                    CommandPalette.item (Copy.signOut locale) (Run SignOut)

                  else
                    CommandPalette.item (Copy.signOut locale) (Run SignOut) |> CommandPalette.withDisabled (T.unsaved locale)
                ]
    in
    found ++ [ screens ] ++ create ++ [ account ]


withKeys : String -> CommandPalette.Item msg -> CommandPalette.Item msg
withKeys kind item =
    case List.filter (\( _, name ) -> name == kind) goKeys of
        ( key, _ ) :: _ ->
            item |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char key ])

        [] ->
            item


hitItem : Env -> Hit -> CommandPalette.Item Msg
hitItem env hit =
    CommandPalette.item hit.title (Go (env.href hit.kind hit.id))
        |> CommandPalette.withIcon (Ui.kindIcon hit.kind)
        |> CommandPalette.withDescription
            ([ hit.number, hit.status ] |> List.filter ((/=) "") |> String.join " · ")
        |> CommandPalette.withId hit.id
