module Main exposing (main)

{-| The Klar website: introduction, public documentation and component demonstrations.
Standalone applications own their HTTP transport and Go servers under apps/.
-}

import Browser
import Browser.Navigation as Nav
import Html exposing (Html)
import Klar
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.CommandPalette as Palette
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.SegmentedControl as Segmented
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Blocks as Blocks
import Page.Gallery as Gallery
import Page.Gallery.Catalog as Catalog
import Page.Gallery.Examples as Applications
import Route exposing (Route(..))
import Task
import Time
import Url exposing (Url)


main : Program () Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = subscriptions
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


type alias Model =
    { key : Nav.Key
    , route : Route
    , shell : AppShell.State String
    , gallery : Gallery.Model
    , blocks : Blocks.Model
    , settings : Settings
    , locale : Locale
    , palette : Palette.State
    , shortcuts : Shortcut.State
    }


type Msg
    = ShellMsg AppShell.Msg
    | GalleryMsg Gallery.Msg
    | BlocksMsg Blocks.Msg
    | PaletteMsg Palette.Msg
    | ShortcutMsg Shortcut.Msg
    | OpenSearch
    | Navigate Route
    | SetLocale String
    | SetDensity String
    | SetMode String
    | GotZone Time.Zone
    | NoOp


init : () -> Url -> Nav.Key -> ( Model, Cmd Msg )
init _ url key =
    enter
        { key = key
        , route = Route.fromUrl url
        , shell = AppShell.init { id = "klar-website", key = key, url = url }
        , gallery = Gallery.init
        , blocks = Blocks.init
        , settings = Settings.default
        , locale = Locale.en
        , palette = Palette.init "website-search"
        , shortcuts = Shortcut.init
        }
        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Time.here |> Task.perform GotZone ])


enter : Model -> ( Model, Cmd Msg )
enter model =
    let
        ( gallery, cmd ) =
            section model.route
                |> Maybe.map (\page -> Gallery.ensure page model.gallery)
                |> Maybe.withDefault ( model.gallery, Cmd.none )

        shell =
            AppShell.setPage menu (Route.path (navRoute model.route)) model.shell

        focus =
            case model.route of
                -- a link to one block: its heading takes focus and scrolls into view
                Blocks (Just slug) ->
                    Klar.focus slug NoOp

                _ ->
                    Cmd.map ShellMsg (AppShell.goToContent shell)
    in
    ( { model | gallery = gallery, shell = shell }
    , Cmd.batch [ Cmd.map GalleryMsg cmd, focus ]
    )


{-| The entry of the side navigation that a route belongs to.
-}
navRoute : Route -> Route
navRoute route =
    case route of
        Blocks _ ->
            Blocks Nothing

        _ ->
            route


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ShellMsg inner ->
            let
                ( shell, cmd, changed ) =
                    AppShell.update inner model.shell

                ( next, pageCmd ) =
                    case changed of
                        Just url ->
                            enter { model | shell = shell, route = Route.fromUrl url, gallery = Gallery.leave model.gallery }

                        Nothing ->
                            ( { model | shell = shell }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map ShellMsg cmd, pageCmd ] )

        GalleryMsg inner ->
            Gallery.update inner model.gallery
                |> Tuple.mapFirst (\gallery -> { model | gallery = gallery })
                |> Tuple.mapSecond (Cmd.map GalleryMsg)

        BlocksMsg inner ->
            Blocks.update inner model.blocks
                |> Tuple.mapFirst (\blocks -> { model | blocks = blocks })
                |> Tuple.mapSecond (Cmd.map BlocksMsg)

        PaletteMsg inner ->
            Palette.update inner model.palette
                |> Tuple.mapFirst (\palette -> { model | palette = palette })
                |> Tuple.mapSecond (Cmd.map PaletteMsg)

        OpenSearch ->
            -- klar-lint: verified opened by Ctrl+K or the shell's search box: "" gives focus back to the element that had it
            Palette.open "" model.palette
                |> Tuple.mapFirst (\palette -> { model | palette = palette })
                |> Tuple.mapSecond (Cmd.map PaletteMsg)

        Navigate route ->
            ( model, Nav.pushUrl model.key (Route.path route) )

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update shortcuts inner model.shortcuts
            in
            fired |> Maybe.map (\action -> update action { model | shortcuts = state }) |> Maybe.withDefault ( { model | shortcuts = state }, Cmd.none )

        SetLocale code ->
            ( { model | locale = Locale.fromCode code |> Maybe.withDefault Locale.en }, Cmd.none )

        SetDensity code ->
            ( { model | settings = Settings.withDensity (density code) model.settings }, Cmd.none )

        SetMode code ->
            ( { model | settings = Settings.withMode (Theme.modeFromKey code |> Maybe.withDefault Theme.Light) model.settings }, Cmd.none )

        GotZone zone ->
            ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


density : String -> Theme.Density
density code =
    case code of
        "compact" ->
            Theme.Compact

        "comfortable" ->
            Theme.Comfortable

        _ ->
            Theme.Normal


shortcuts : List (Shortcut.Shortcut Msg)
shortcuts =
    [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) "Navigation" "Search components" OpenSearch |> Shortcut.inInputs ]


menu : List (SideNav.Entry String Msg)
menu =
    [ SideNav.section "Klar"
        [ nav Home "Introduction", nav (Components Nothing) "Component library", nav (Components (Just "examples")) "Applications", nav (Blocks Nothing) "Blocks" ]
    , SideNav.section "Components"
        (Catalog.all
            |> List.filter ((/=) Catalog.Examples)
            |> List.map
                (\page ->
                    SideNav.group Ids.string
                        { key = Catalog.slug page, label = Catalog.title page }
                        (List.map (\name -> nav (Components (Just (Catalog.componentSlug name))) name) (Catalog.components page))
                )
        )
    ]


nav : Route -> String -> SideNav.Entry String Msg
nav route label =
    SideNav.item Ids.string { key = Route.path route, label = label, href = Route.path route }


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Sub.map GalleryMsg Gallery.compilerSubscriptions
        , Sub.map GalleryMsg (Gallery.subscriptions (section model.route) model.gallery)
        , Shortcut.subscription ShortcutMsg shortcuts model.shortcuts
        ]


section : Route -> Maybe Catalog.Section
section route =
    case route of
        Components (Just slug) ->
            Catalog.fromSlug slug

        _ ->
            Nothing


{-| The settings of the application with the language chosen in the header, which is
what every component and page takes its language from.
-}
pageSettings : Model -> Settings
pageSettings model =
    Settings.withLocale model.locale model.settings


view : Model -> Browser.Document Msg
view model =
    { title = Route.title model.route ++ " · Klar — Elm UI library"
    , body =
        [ Klar.stylesheetFor model.settings
        , AppShell.view
            [ AppShell.state ShellMsg model.shell
            , AppShell.settings (pageSettings model)
            , AppShell.brand (AppShell.brandLink { name = "Klar", href = "#/", logo = Just (Icon.sized Icon.Large Icon.layers) })
            , AppShell.pageTitle (Route.title model.route)
            , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries menu ] model.shell)
            , AppShell.onSearch OpenSearch
            , AppShell.searchPlaceholder "Search components (Ctrl K)"
            , AppShell.actions (controls model)
            , AppShell.contentMaxWidth 1280
            , AppShell.onStrayDrop NoOp
            , AppShell.shortcuts (Shortcut.listen ShortcutMsg shortcuts model.shortcuts)
            , AppShell.overlays
                [ Palette.view PaletteMsg
                    [ Palette.settings (pageSettings model)
                    , Palette.sections
                        [ Palette.section "Pages" [ Palette.item "Introduction" (Navigate Home), Palette.item "Applications" (Navigate (Components (Just "examples"))), Palette.item "Blocks" (Navigate (Blocks Nothing)) ]
                        , Palette.section "Components"
                            (List.concatMap Catalog.components Catalog.all
                                |> List.map (\name -> Palette.item name (Navigate (Components (Just (Catalog.componentSlug name)))))
                            )
                        ]
                    ]
                    model.palette
                ]
            ]
            [ content model ]
        ]
    }


controls : Model -> List (Html Msg)
controls model =
    [ Segmented.view
        [ Segmented.label "Component language", Segmented.labelHidden, Segmented.options [ Segmented.option "en" "EN", Segmented.option "nb" "NO" ], Segmented.selected (Locale.toCode model.locale), Segmented.onChange SetLocale ]
    , Segmented.view
        [ Segmented.label "Density", Segmented.labelHidden, Segmented.options [ Segmented.option "compact" "Compact", Segmented.option "normal" "Normal", Segmented.option "comfortable" "Roomy" ], Segmented.selected (densityCode (Settings.density model.settings)), Segmented.onChange SetDensity ]
    , Segmented.view
        [ Segmented.label "Color mode", Segmented.labelHidden, Segmented.options [ Segmented.option "light" "Light", Segmented.option "dark" "Dark" ], Segmented.selected (Theme.modeKey (Settings.mode model.settings)), Segmented.onChange SetMode ]
    ]


content : Model -> Html Msg
content model =
    case model.route of
        Home ->
            Layout.stack [ Layout.gap 6 ]
                [ Text.overline "ELM · PRECISE · DATA-DENSE"
                , Text.title "Clear interfaces. Ready for real work."
                , Text.lead "Klar is an Elm UI library for applications where people work with tables, forms, filters, dates and decisions all day. Small component APIs, with the difficult interaction details built in."
                , Layout.row [ Layout.gap 3, Layout.wrap ]
                    [ Button.view [ Button.primary, Button.href (Link.internal "#/components") ] "Explore the components"
                    , Button.view [ Button.secondary, Button.href (Link.internal "#/components/examples") ] "Try the applications"
                    , Button.view [ Button.secondary, Button.href (Link.internal "#/blocks") ] "Copy a block"
                    , Button.view [ Button.href (Link.internal "AI.md"), Button.newTab ] "Build with Klar"
                    ]
                , Layout.grid [ Layout.minColumn 260, Layout.gap 5 ]
                    [ feature "One Elm architecture" "Typed attributes, opaque component state and ordinary update functions. Klar owns interaction; your application owns its data and business rules."
                    , feature "Built for real data" "Loading, failure, retry, empty results and retained data during refresh. Keyboard navigation, focus and accessibility are part of the components."
                    , feature "For people and agents" "Live demonstrations and configurable previews for people. Searchable public contracts, examples and a machine-readable index for application builders."
                    ]
                , Text.heading "Start building"
                , Text.paragraph "Klar is in development before its first package publication. Use a pinned source checkout today; install davidtoska/elm-klar after publication."
                , Text.codeBlock "Klar.stylesheetFor model.settings\n\nButton.view\n    [ Button.primary, Button.onClick Save ]\n    \"Save changes\""
                , Layout.row [ Layout.gap 3, Layout.wrap ]
                    [ Link.view [] (Link.internal "reference/index.html") "Public API reference"
                    , Link.view [] (Link.internal "klar-index.json") "Machine-readable module index"
                    , Link.view [] (Link.external "https://github.com/davidtoska/elm-klar" |> Maybe.withDefault (Link.internal "#/")) "Source on GitHub"
                    ]
                , Applications.preview
                ]

        Components maybeSlug ->
            if maybeSlug /= Nothing && section model.route == Nothing then
                missing

            else
                Html.map GalleryMsg (Gallery.view (pageSettings model) model.locale (section model.route) model.gallery)

        Blocks _ ->
            Html.map BlocksMsg (Blocks.view (pageSettings model) model.blocks)

        NotFound ->
            missing


feature : String -> String -> Html msg
feature title description =
    Layout.stack [ Layout.gap 2 ] [ Text.heading title, Text.paragraph description ]


densityCode : Theme.Density -> String
densityCode value =
    case value of
        Theme.Compact ->
            "compact"

        Theme.Comfortable ->
            "comfortable"

        Theme.Normal ->
            "normal"


missing : Html msg
missing =
    Layout.stack [ Layout.gap 3 ] [ Text.title "Page not found", Button.view [ Button.href (Link.internal "#/") ] "Return to Klar" ]
