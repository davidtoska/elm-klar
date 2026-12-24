module Klar.AppShell exposing
    ( State, init, setPage, Msg, update, state, sideNav, onUrlRequest, onUrlChange, follow, toggleSidebar, goToContent
    , isSidebarCollapsed, setSidebarCollapsed, isDrawerOpen, closeDrawer
    , view, Attribute
    , brand, brandLink, onSearch, searchPlaceholder, searchShortcut, actions, userName, userRole, userAvatar, userMenu, banner
    , sidebar
    , pageTitle, pageKey, contentMaxWidth, contentPadding
    , overlays
    , shortcuts
    , id, height, width, onStrayDrop
    , settings
    , sidebarCollapsed, onToggleSidebar, drawerOpen, onToggleDrawer, onCloseDrawer, onSkipToContent
    , focusMenuButton, focusContent, resetScroll
    )

{-| The frame of a whole application: a top bar, a sidebar and a content area
that scrolls on its own. Use it as the root of the `view` of a
`Browser.application`.

Use when: the application needs a frame with a top bar, a sidebar and a content area, as the root of a `Browser.application` view.
Do not use when: you only need a single page without navigation chrome (build it from `Klar.Layout` and `Klar.PageHeader`).
Quick path: `init`, `update`, `view`, `onUrlRequest`, `onUrlChange`, `setPage`

You tell the shell what to draw (the brand, the sidebar, the user) and an
`AppShell.State` keeps what the user changes in it: whether the sidebar is collapsed
or the drawer is open, the side menu and the current page. The parts normally come
from other modules: a [Klar.SideNav](Klar-SideNav) for the
sidebar, a [Klar.Menu](Klar-Menu) for the user menu and a
[Klar.PageHeader](Klar-PageHeader) at the top of every page.

The density, the language and the time zone of the application are stated once, in a
[Klar.Settings](Klar-Settings) that you keep in the model: `AppShell.settings
model.settings` makes everything inside the shell follow the density, and the shell's
own text and `lang` follow the language.

A small application, "Acme Operations", with the pages Orders, Customers and
Reports needs this model and these messages. The shell keeps the sidebar, the drawer,
the side menu and the skip link in one `AppShell.State`, and all its messages are one
`AppShell.Msg`:

    type alias Model =
        { page : Page
        , shell : AppShell.State Page
        , userMenu : Menu.State -- Menu.init "user-menu"
        }

    type Msg
        = ShellMsg AppShell.Msg
        | UserMenuMsg Menu.Msg
        | SignOut
        | OpenSearch

    main : Program () Model Msg
    main =
        Browser.application
            { init = init
            , view = view
            , update = update
            , subscriptions = \_ -> Sub.none
            , onUrlRequest = AppShell.onUrlRequest ShellMsg
            , onUrlChange = AppShell.onUrlChange ShellMsg
            }

    init : () -> Url -> Nav.Key -> ( Model, Cmd Msg )
    init _ url key =
        let
            page =
                pageFromUrl url
        in
        ( { page = page
          , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage navigation page
          , userMenu = Menu.init "user-menu"
          }
        , Cmd.none
        )

The one place that learns of a route change is the third part of `AppShell.update`,
the address:

    update : Msg -> Model -> ( Model, Cmd Msg )
    update msg model =
        case msg of
            ShellMsg m ->
                let
                    ( shell, cmd, address ) =
                        AppShell.update m model.shell
                in
                case address of
                    Just url ->
                        let
                            page =
                                pageFromUrl url
                        in
                        ( { model | page = page, shell = AppShell.setPage navigation page shell }
                        , Cmd.map ShellMsg cmd
                        )

                    Nothing ->
                        ( { model | shell = shell }, Cmd.map ShellMsg cmd )

            ...

That is the one wiring of the frame, and the only one to write (not a `SideNav.init`, a
`LinkClicked` and a `pushUrl` of your own). It is all of it:

  - A link is followed: `pushUrl` for another address of the application, `load` for an
    address elsewhere. A link to the address the user is on (the current page in the side
    menu) enters the page again with `replaceUrl`, so Back never needs one press per click.
  - **A route in the fragment starts with `/`** (`#/orders`, `#/orders/10482`). Any other
    fragment (`#field-id`, `#totals`) is an element of the page: the content scrolls to it,
    it gets focus when it can take focus, and nothing is added to the history. So write
    every hash route as `#/...`: a link to `#orders` never changes the page.
    Which to prefer: path routes (`/orders`, recipe 10 in `website/RECIPES.md`) for a
    new application served by a server that falls back to `index.html`; `#/orders`
    when it is served as a static file. The shell wiring is the same.
  - A new page (another path, or another route before the `?` of a `#/route?query`) closes
    the side menu that is open as a drawer on a phone, and scrolls the content to the
    top. An open [Klar.Drawer](Klar-Drawer) or [Klar.Modal](Klar-Modal) of yours stays
    open over the new page: close it (`Drawer.close`) in the update that navigates. After a link that the shell followed,
    focus goes to the content, because the element that had it went with the old page;
    when the user chose the page with Enter on a link of the side menu, focus stays on
    that link. An address that only changes the query (filters, the sort, a tab kept in
    the address with `replaceUrl`) keeps the scroll position, the side menu and the focus; it
    is still reported to you.
  - **Focus after a new page.** Whatever brought the new page (a link, a `pushUrl` of
    yours from a `Klar.Shortcut` such as `g o`, the Back button), focus never stays on
    nothing: when nothing has focus once the new page is drawn (focus was on the body
    already, as before anything was clicked or after a click on empty space, or the
    focused element went with the old page), the shell moves it to the content area
    (`<main tabindex="-1">`, as the skip link does), so the next Tab starts in the new
    page and a screen reader is in it. A control that is still there keeps focus (route
    tabs, a row that opened its detail beside the list, the side menu link chosen with
    Enter). **The page has the first word**: a field that it focuses itself
    (`Klar.focus "search-field" NoOp` when it opens, or when its data comes) keeps the
    focus, and no second call or pause is needed. The shell watches for one second after
    the new page, so a page that waits a
    moment for its data before it replaces the old one is covered. Focus on the shell
    itself (with `AppShell.shortcuts`, a click on empty space in the top bar) counts as
    nothing. Moving focus to the content may scroll the window to it when the shell is
    framed inside a longer page (plain Elm cannot ask for `preventScroll`). This needs
    `AppShell.state`; a shell wired by hand calls `focusContent` itself.
  - The sidebar toggle, the drawer, the skip link and the focus that goes with each (the
    current link when the drawer opens, the menu button when it closes) are done for you.

The view is one `AppShell.view`. The first list holds the parts of the frame, the second
the content of the current page:

    import Browser
    import Klar
    import Klar.AppShell as AppShell
    import Klar.Icon as Icon
    import Klar.Ids as Ids exposing (Ids)
    import Klar.Menu as Menu
    import Klar.SideNav as SideNav

    view : Model -> Browser.Document Msg
    view model =
        { title = "Acme Operations"
        , body =
            [ Klar.stylesheet
            , AppShell.view
                [ AppShell.state ShellMsg model.shell
                , AppShell.brand
                    (AppShell.brandLink
                        { name = "Acme Operations"
                        , href = "#/"
                        , logo = Just (Icon.sized Icon.Large Icon.layers)
                        }
                    )
                , AppShell.sidebar
                    (AppShell.sideNav ShellMsg [ SideNav.entries navigation ] model.shell)
                , AppShell.onSearch OpenSearch
                , AppShell.userName "Ada Lovelace"
                , AppShell.userRole "Operations manager"
                , AppShell.userMenu
                    (Menu.view UserMenuMsg
                        [ Menu.kebab "Account menu"
                        , Menu.alignEnd
                        , Menu.items [ Menu.item "Sign out" SignOut ]
                        ]
                        model.userMenu
                    )
                , AppShell.pageTitle (pageTitle model.page)
                , AppShell.pageKey (pageToString model.page)
                , AppShell.contentMaxWidth 1280
                ]
                [ viewPage model ]
            ]
        }

    pageIds : Ids Page
    pageIds =
        Ids.list pageToString [ Orders, Customers, Reports ]

    navigation : List (SideNav.Entry Page msg)
    navigation =
        [ SideNav.section "Workspace"
            [ SideNav.item pageIds { key = Orders, label = "Orders", href = "#/orders" }
                |> SideNav.withIcon Icon.clipboardCheck
            , SideNav.item pageIds { key = Customers, label = "Customers", href = "#/customers" }
                |> SideNav.withIcon Icon.users
            , SideNav.item pageIds { key = Reports, label = "Reports", href = "#/reports" }
                |> SideNav.withIcon Icon.barChart
            ]
        ]

`Page` (here `Orders | Customers | Reports`) is also the key type of the menu,
`pageToString` writes a page as text and `Ids.list` (from [Klar.Ids](Klar-Ids)) reads it back;
the same text is the `pageKey`, so a switch to another page replaces the page's elements
instead of patching them (see `pageKey` for why every page needs it). `pageFromUrl`,
`pageTitle` (the title of a page, also for `Browser.Document.title` and the
`PageHeader.title`) and `viewPage` stand for your own routing and page views. `elm/url` must be a direct
dependency of the application, as for every `Browser.application`.

The same wiring serves path routes (`/orders/10482`) instead of fragments; the parser, the
`href`s and the server's index.html fallback for deep links are in
[recipe 10](https://github.com/davidtoska/elm-klar/blob/main/website/RECIPES.md).

An address you push yourself (`Nav.pushUrl` from tabs that choose a route, a row that
opens its order, a step) and the Back and Forward buttons keep focus where it is, because
the control that has it usually stays: the next arrow key still works in the tabs. When
the control that pushed goes with the page (a Save button that opens the new order, a
command of the palette), send focus to the content in the same update with
`AppShell.goToContent`, as you do for a command that replaces the page without a new
address. (Focus that is left on nothing after a new page goes to the content by itself,
see "Focus after a new page" above; `goToContent` does it at once and also for a page
replaced without a new address.) A shortcut that hides the sidebar is `AppShell.toggleSidebar`.

**Links that must ask first.** When a click on a link must be held back (a
[Klar.LeaveGuard](Klar-LeaveGuard) asks about unsaved changes), give `Browser.application`
a message of your own as `onUrlRequest` and hand the request to `AppShell.follow` when it
may go on. `onUrlChange` stays the shell's, and the address that `update` reports goes to
`LeaveGuard.onUrlChange` (the whole wiring of the guard is in its docs):

    LinkClicked (Browser.Internal url) ->
        case LeaveGuard.request (pageFromUrl url) model.guard of
            Proceed _ ->
                followLink (Browser.Internal url) model

            Hold guard cmd ->
                ( { model | guard = guard }, Cmd.map GuardMsg cmd )

    LinkClicked request ->
        followLink request model

    followLink : Browser.UrlRequest -> { app | shell : AppShell.State Page } -> ( { app | shell : AppShell.State Page }, Cmd Msg )
    followLink request app =
        let
            ( shell, cmd ) =
                AppShell.follow request app.shell
        in
        ( { app | shell = shell }, Cmd.map ShellMsg cmd )

**The sidebar is any `Html`.** `AppShell.sideNav` draws a `SideNav`, but `sidebar` takes any
`Html msg`: a `Tree` of regions, a list of saved views, a filter form.

**Without a `State`.** A program without addresses (`Browser.document`, `Browser.element`, a
demo in a gallery) has no `Nav.Key` for `init`. It can still draw the frame: the attributes
of the last section (`sidebarCollapsed`, `onToggleSidebar`, `drawerOpen`, `onToggleDrawer`,
`onCloseDrawer`, `onSkipToContent`) and the commands `focusMenuButton`, `focusContent` and
`resetScroll` are what `AppShell.state` is made of. Such a shell keeps its flags in the model
and never moves focus by itself. With `AppShell.state` in the list they are not needed, and
`state` wins over them wherever it stands.

**Layout.** The shell fills the viewport and the page itself never scrolls: the
top bar stays in place, the sidebar scrolls if it is long, and the content area
scrolls on its own. Give the shell a `height` (and a `width`) to draw it as a framed box
inside another page instead, for a demo; a framed shell is a named region, not the `main`
landmark of the page.

**Top bar.** From left to right: the sidebar toggle, the `brand`, the search
field (`onSearch`), your `actions`, and the signed-in user (`userName`,
`userRole`, `userAvatar`, `userMenu`). A `banner` sits above the bar. Every part
appears only when you give it. On narrower shells the bar gives way step by step:
below 900px the search field shrinks to an icon button and `actions` that do not fit
beside the rest go on a line of their own (the bar grows, nothing overlaps), at 640px
or less the name and role of the user disappear, and below 430px the brand name too,
when `brandLink` has a logo to stand for it. The search field is a button that looks
like a text field: connect `onSearch` to whatever opens your search, such as a
command palette. The shell only draws the key caps (`searchShortcut`); the
keyboard shortcut itself belongs to the application (see
[Klar.Shortcut](Klar-Shortcut) and `shortcuts`).

**Sidebar.** On wide shells (900px or more) it sits to the left, at full width or
collapsed to icons by the toggle in the top bar (`isSidebarCollapsed` reads it and
`setSidebarCollapsed` restores a saved preference). Below 900px it turns into an
off-canvas drawer that the menu button opens. A click on the backdrop, Escape (unless a
control inside, such as an open popup, used it already) or a link closes it, and so does
`closeDrawer`. The switch between the two layouts is pure CSS, a container query on the
shell itself, so the application never needs to know the window width. A shell
that is narrower than 900px because of its `width` uses the drawer whatever the
size of the window.

**Tooltips.** With `state`, an Escape that nothing else used (no open drawer, popup
or field took it) hides the tooltips ([Klar.Tooltip](Klar-Tooltip)) until the pointer
or the focus moves, so a tip that covers something can be dismissed where it stands.

The drawer is not modal (the top bar stays usable). When it opens, focus goes to the
current link (the links come after the whole top bar in the tab order); when it closes,
back to the menu button, because the links of a closed drawer cannot hold it; after a
page was chosen in it, to the content.

**Modals.** Give the dialogs, drawers, the palette and the toasts to `overlays`,
which draws them outside the page. While any of them is open the banner, top bar,
sidebar and content are `inert`: focus cannot leave an open dialog and screen
readers ignore the page behind it. The shell finds that out from the list itself;
there is no flag to keep in step. This takes the place of
[`Overlay.host`](Klar-Overlay#host) for an application that uses the shell.

**Skip link.** The first Tab stop is a skip link, "Skip to main content", which
is visible only while it has focus. It is a button that moves focus to the content area,
the `main` landmark of the page.

**Stray file drops.** A file dropped anywhere that is not a
[Klar.FileDrop](Klar-FileDrop) zone is opened by the browser, which replaces the
whole application with the file. Pass `onStrayDrop` with a message that does
nothing and the shell cancels such drops.

**Language.** The built-in text (the skip link, the search field, the toggle
buttons) follows the language of `settings`, English by default. The
shell also puts the matching
`lang` on its own root element, because the `lang` of the `html` element cannot
change without JavaScript: `<html lang>` stays as `index.html` has it. To keep it in
step with the language, see recipe 21 in `website/RECIPES.md` (one port, `setLang`).


# Wiring: one state, one message

@docs State, init, setPage, Msg, update, state, sideNav, onUrlRequest, onUrlChange, follow, toggleSidebar, goToContent


# What the state keeps

@docs isSidebarCollapsed, setSidebarCollapsed, isDrawerOpen, closeDrawer


# View

@docs view, Attribute


# Top bar

@docs brand, brandLink, onSearch, searchPlaceholder, searchShortcut, actions, userName, userRole, userAvatar, userMenu, banner


# Sidebar

@docs sidebar


# Content

@docs pageTitle, pageKey, contentMaxWidth, contentPadding


# Overlays and modals

@docs overlays


# Shortcuts

@docs shortcuts


# Frame

@docs id, height, width, onStrayDrop


# Language

@docs settings


# Without a State

Only for a shell that has no `AppShell.state` (a program without addresses, a demo in a
gallery): the parts that `state` sets, given one by one from a model of your own, and the
focus and scroll commands that `update` sends for you otherwise.

@docs sidebarCollapsed, onToggleSidebar, drawerOpen, onToggleDrawer, onCloseDrawer, onSkipToContent
@docs focusMenuButton, focusContent, resetScroll

-}

import Browser
import Browser.Dom as Dom
import Browser.Navigation as Nav
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode exposing (Decoder)
import Klar.AppShell.Address as Address
import Klar.AppShell.Helpers exposing (contentId, firstJust, initials, isJust, menuButtonId, searchId, sidebarId, spaceStep)
import Klar.AppShell.Page as Page
import Klar.AppShell.Text exposing (Texts, texts)
import Klar.AppShell.Types exposing (Config, Inner, StateParts, applyState, defaults)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Escape as Escape
import Klar.Internal.Event as Event
import Klar.Kbd as Kbd
import Klar.Kbd.Aria as Aria
import Klar.Locale as Locale
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Overlay.Focus as Focus
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Process
import Task
import Url exposing (Url)



-- ATTRIBUTES


{-| A part or a setting of the shell. Make them with the functions below and pass
a list to `view`; later attributes win over earlier ones, except `state`, which wins
wherever it stands, and the order of the parts does not matter. The `msg` is your
message type.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config) defaults attributes
        |> applyState


{-| A DOM id for the shell, unique on the page, for a shell without a `State` (with
one, the id is the one given to `init`, and `state` sets it). Default `klar-app-shell`.
Pass the same id to `focusContent`, `focusMenuButton` and `resetScroll`; the content
area, the sidebar, the search button and the menu button get ids made of it plus a
suffix: `-content`, `-sidebar`, `-search` and `-menu`.
-}
id : String -> Attribute msg
id value =
    Attribute (\config -> { config | id = value })


{-| The product name or logo at the left of the top bar, after the sidebar toggle.
For a name, pass the result of `brandLink`, with a logo for phones: a name that does
not fit is cut with an ellipsis, and on a shell narrower than 430px only the logo is
left.

    AppShell.brand
        (AppShell.brandLink
            { name = "Acme Operations"
            , href = "#/"
            , logo = Just (Icon.sized Icon.Large Icon.layers)
            }
        )

Other Html is drawn as it is. Nothing shortens it: what does not fit on a phone is cut
off at the first button of the bar, so it must fit there itself. With `actions`, a
search and a user there is room for little more than a logo at 390px. Never a `Text.title` or another heading: the
page has the `h1`.

-}
brand : Html msg -> Attribute msg
brand value =
    Attribute (\config -> { config | brand = Just value })


{-| The content of the sidebar, normally a `SideNav.view` from
[Klar.SideNav](Klar-SideNav), with anything else you want in it (a caption, a filter
tree). The sidebar is an `aside` landmark named "Sidebar" ("Sidepanel" in Norwegian),
so everything in it is inside a landmark; the `SideNav` is its own `nav` inside it. The
sidebar scrolls on its own when it is long.
Without it the shell has no sidebar and no toggle buttons.
-}
sidebar : Html msg -> Attribute msg
sidebar value =
    Attribute (\config -> { config | sidebar = Just value })


{-| Only for a shell without `AppShell.state` (`isSidebarCollapsed` and
`setSidebarCollapsed` are the way with one). Collapses the sidebar to a narrow strip of
icons when the shell is 900px wide or more (default `False`). Pass the same flag to
`SideNav.collapsed`, so that the menu itself draws icons only, and flip it in your model
when `onToggleSidebar` arrives; on narrow shells the sidebar is a drawer, which always
shows the full menu.
-}
sidebarCollapsed : Bool -> Attribute msg
sidebarCollapsed value =
    Attribute (\config -> { config | collapsed = value })


{-| Only for a shell without `AppShell.state`, which sends its own message. Sent by the
sidebar toggle in the top bar on wide shells (900px or more). Its accessible name is
"Hide the sidebar" or "Show the sidebar", and `aria-expanded` follows
`sidebarCollapsed`. Without `onToggleSidebar` there is no toggle there and the sidebar
keeps its size; the menu button on narrow shells sends it too when you give no
`onToggleDrawer`.
-}
onToggleSidebar : msg -> Attribute msg
onToggleSidebar msg =
    Attribute (\config -> { config | onToggleSidebar = Just msg })


{-| Only for a shell without `AppShell.state` (`isDrawerOpen` and `closeDrawer` are the
way with one). Whether the sidebar drawer is open (default `False`). It only matters on
narrow shells, below 900px; on wide ones the sidebar is always in place. Set it in your
model when `onToggleDrawer` arrives, and clear it on `onCloseDrawer` and when the route
changes.
-}
drawerOpen : Bool -> Attribute msg
drawerOpen value =
    Attribute (\config -> { config | drawerOpen = value })


{-| Only for a shell without `AppShell.state`, which sends its own message. Sent by the
menu button ("Menu") in the top bar on narrow shells (below 900px), the only way to open
the drawer; its `aria-expanded` follows `drawerOpen`. If you give only `onToggleSidebar`,
that message is used there too. The button also sends it when the drawer is open, so one
message can both open and close the drawer.
-}
onToggleDrawer : msg -> Attribute msg
onToggleDrawer msg =
    Attribute (\config -> { config | onToggleDrawer = Just msg })


{-| Only for a shell without `AppShell.state`, which sends its own message. Sent when
the open drawer should close: a click on the backdrop, or Escape pressed while the
drawer is open and focus is in the top bar, the sidebar or the content (an Escape that a
control inside used already, such as an open popup closing, does not count). Without it
the backdrop and Escape do nothing, and the menu button is the only way to close the
drawer.
-}
onCloseDrawer : msg -> Attribute msg
onCloseDrawer msg =
    Attribute (\config -> { config | onCloseDrawer = Just msg })


{-| Shows the global search field in the middle of the top bar and sends the
message when it is clicked. It is a button that looks like a search field, so
connect it to whatever opens your search, such as a command palette; the keyboard
shortcut belongs to the application (see [Klar.Shortcut](Klar-Shortcut)). On
narrow shells the field shrinks to an icon button, and without `onSearch` there
is no field at all.
-}
onSearch : msg -> Attribute msg
onSearch msg =
    Attribute (\config -> { config | onSearch = Just msg })


{-| The text in the search field, which is also its accessible name. Default
"Search ..." (in the language of `settings`).
-}
searchPlaceholder : String -> Attribute msg
searchPlaceholder value =
    Attribute (\config -> { config | searchPlaceholder = Just value })


{-| The keys shown at the right of the search field, the same `Shortcut.Keys`
you bind with [Klar.Shortcut](Klar-Shortcut). Default
`Shortcut.mod (Shortcut.char 'k')`; `Shortcut.sequence []` shows none. One
value draws the caps (with [Klar.Kbd](Klar-Kbd)), the tooltip and
`aria-keyshortcuts`, so on a Mac (`Settings.withPlatform Settings.mac` in
`settings`) all three say ⌘ K. The keys only describe the shortcut: the shell does
not listen for them, so bind the same value yourself.

    AppShell.searchShortcut (Shortcut.mod (Shortcut.char 'k'))

-}
searchShortcut : Shortcut.Keys -> Attribute msg
searchShortcut value =
    Attribute (\config -> { config | searchShortcut = value })


{-| Buttons at the right of the top bar, before the user: a language switch, help,
notifications. Default: none.

On a phone there is room for two or three icon buttons beside the logo, the search and
the user. So pass `Button.iconOnly` buttons, and put what is rarely used in `userMenu`
or in one [`Menu.kebab`](Klar-Menu#kebab):

    AppShell.actions
        [ Button.iconOnly [ Button.ghost, Button.onClick OpenHelp ] Icon.help "Help"
        , Menu.view MoreMsg
            [ Menu.kebab "More"
            , Menu.alignEnd
            , Menu.items [ Menu.item "Keyboard shortcuts" OpenShortcuts ]
            ]
            model.moreMenu
        ]

Below 900px actions that do not fit go under the search and the user, on one line or
more, and the top bar grows with them: labelled buttons are never drawn over the logo,
but they take room from the page.

-}
actions : List (Html msg) -> Attribute msg
actions value =
    Attribute (\config -> { config | actions = value })


{-| The name of the signed-in user, shown at the right end of the top bar next to
a circle with the initials (the first letters of the first and last word: "Ada
Lovelace" gives "AL"). Use `userAvatar` to replace the circle. On shells 640px
wide or less only the circle is shown.
-}
userName : String -> Attribute msg
userName value =
    Attribute (\config -> { config | userName = Just value })


{-| A line of small gray text under the user's name, such as a role or the name of
the organization. It is only shown together with `userName`.
-}
userRole : String -> Attribute msg
userRole value =
    Attribute (\config -> { config | userRole = Just value })


{-| Your own avatar, such as a photo or a [Klar.Avatar](Klar-Avatar), instead of
the circle with initials. It is decorative (hidden from screen readers; the name
is text next to it) and is only shown together with `userName`.
-}
userAvatar : Html msg -> Attribute msg
userAvatar value =
    Attribute (\config -> { config | userAvatar = Just value })


{-| A [Klar.Menu](Klar-Menu) placed after the name, with the actions on the account:
profile, settings, sign out. Without `userName` the menu is shown on its own.

Draw it from the first view, also while the user is being loaded, and let its items
arrive later. A menu that appears moves the buttons in `actions` to the left, under
the pointer of a user who is about to press one:

    AppShell.userMenu
        (Menu.view AccountMsg
            [ Menu.label "Account"
            , Menu.trigger [ Button.ghost ]
            , Menu.alignEnd
            , Menu.items
                (case model.user of
                    Remote.Loaded user ->
                        [ Menu.item ("Profile of " ++ user.name) OpenProfile
                        , Menu.item "Sign out" SignOut
                        ]

                    _ ->
                        [ Menu.item "Sign out" SignOut ]
                )
            ]
            model.accountMenu
        )

The same goes for `userName`: its text takes room at 640px and up.

-}
userMenu : Html msg -> Attribute msg
userMenu value =
    Attribute (\config -> { config | userMenu = Just value })


{-| A full-width message above the top bar, such as a notice about planned
maintenance. Usually an alert from [Klar.Alert](Klar-Alert) with the `banner`
look.

    AppShell.banner
        (Alert.view [ Alert.banner, Alert.tone Warning ] "Maintenance tonight at 22:00.")

No banner by default. When there is nothing to say, leave the attribute out: the
attributes are a list, so add the banner only when there is one.

    AppShell.view
        ([ AppShell.brand (AppShell.brandLink { name = "Orders", href = "#/", logo = Nothing }) ]
            ++ (case model.notice of
                    Just notice ->
                        [ AppShell.banner (Alert.view [ Alert.banner, Alert.tone Warning ] notice) ]

                    Nothing ->
                        []
               )
        )
        [ viewPage model ]

The banner's wrapper is a plain block, never a landmark or a live region, so
`AppShell.banner (Html.text "")` adds nothing a screen reader hears and takes no
room (the empty wrapper is hidden). A banner that appears is announced by what it
holds: an `Alert` with a warning or error tone is `role="alert"`.

-}
banner : Html msg -> Attribute msg
banner value =
    Attribute (\config -> { config | banner = Just value })


{-| The title of the current page, such as "Orders" or "Order 10482": the text of its
`PageHeader.title`, and of `Browser.Document.title` without the name of the application.
The shell keeps it in a hidden polite live region, so a screen reader says the new title
after a route change, as it would after a page load; focus has gone to the content by
then. Without it nothing is announced. Default: none.

    AppShell.pageTitle (pageTitle model.page)

-}
pageTitle : String -> Attribute msg
pageTitle value =
    Attribute (\config -> { config | pageTitle = value })


{-| Names the kind of page the content is, so that a switch to another kind of page
replaces the page's elements instead of reusing them. Give it the kind of page
(`"orders"`, `"order"`, `"order-form"`), and add the entity id
(`"order-form/10482"`) when two pages of the same kind must not share elements,
the text being typed or the focus. Default: none, and the page's elements are
patched in place, as Elm does everywhere else.

    AppShell.pageKey (pageToString model.page)

It prevents a message of the old page from reaching the new page's `update`. Elm
patches a page switch in place and points the shared `Html.map` at the new page's
message; an input that had focus and is removed during that patch sends its blur
through the new mapping, and a component's `update` then gets a message of another
type. With `--optimize` that throws an error such as "reading '$'" (the message is
lost) or stores a value of the wrong type in the model, which can fail later. With a
new key the old page leaves whole, with its own mapping, and the new page gets
elements of its own. The blur arrives as the old page's message, which your `update`
ignores when that page is gone.

  - The `Html.map` of the page goes inside the content given to `view` (the usual
    shape: `[ Html.map OrderFormMsg (OrderForm.view model.form) ]`). A map outside
    the shell is harmless only when its function is the same on every page.
  - Pass it on every render, on every page. The same key on two renders reuses the
    elements as before; a page with no key counts as the key `""`, so a switch
    between it and a page with a key replaces the page's elements too, but two pages
    without a key are patched in place and are not protected.
  - The content area, the skip link and the focus after a route change are the
    same with or without it: the page element that takes the focus, its id and the
    `main` element stay the same elements; only the content inside them is replaced.

For an application without `AppShell`,
[recipe 22](https://github.com/davidtoska/elm-klar/blob/main/website/RECIPES.md)
does the same with `Html.Keyed`.

-}
pageKey : String -> Attribute msg
pageKey value =
    Attribute (\config -> { config | pageKey = Just value })


{-| Limits the width of the page content, in pixels, and centers it in the content
area. Default: no limit, the content uses the full width. Wide screens are easier
to read with a limit, 1280 for example.
-}
contentMaxWidth : Int -> Attribute msg
contentMaxWidth px =
    Attribute (\config -> { config | contentMaxWidth = Just px })


{-| The padding around the content, in steps of the 4px spacing scale; default 6,
which is 24px, and 0 lets the page go edge to edge. The valid steps are 1 to 6, 8,
10 and 12, and other numbers are moved down to the nearest step (7 becomes 6). On
narrow shells, below 900px, the padding never exceeds 16px.
-}
contentPadding : Int -> Attribute msg
contentPadding n =
    Attribute (\config -> { config | contentPadding = n })


{-| The overlays of the page: dialogs, drawers, the command palette, the shortcut
sheet and the toasts, each as the [`Overlay`](Klar-Overlay#Overlay) that its `view`
returns. They are drawn after the page, outside the part that becomes `inert`
while one of them is open. See [Klar.Overlay](Klar-Overlay) for everything the
list takes care of.

    AppShell.overlays
        [ Modal.view ModalMsg [] model.modal "Edit order" [ orderForm model ]
        , Toast.view ToastMsg [] model.toasts
        ]

Closed dialogs stay in the list: that is how they know where focus goes back to. In an
application with many pages, give the dialogs of a page only while that page is shown, for
no more than 32 closed dialogs in one list remember it (see [Klar.Overlay](Klar-Overlay)):

    AppShell.overlays (dialogsOf model ++ [ Toast.view ToastMsg [] model.toasts ])

    type Page
        = Orders
        | Customers
        | Reports

    dialogsOf current =
        case current.page of
            Orders ->
                [ ConfirmDialog.view CancelMsg [] current.cancelDialog "Cancel the order?" ]

            Customers ->
                [ Drawer.view CustomerMsg [] current.customerDrawer "Customer" [ customerForm current ] ]

            Reports ->
                []

-}
overlays : List (Overlay msg) -> Attribute msg
overlays value =
    Attribute (\config -> { config | overlays = value })


{-| Draws the shell as a framed box this many pixels high, with a border and
rounded corners, instead of filling the viewport. For demos and for embedding the
shell in another page. Default: the shell fills the viewport.
-}
height : Int -> Attribute msg
height px =
    Attribute (\config -> { config | height = Just px })


{-| The largest width in pixels of the framed box. It only has an effect together
with `height`. A shell narrower than 900px switches to the drawer layout,
whatever the size of the window.
-}
width : Int -> Attribute msg
width px =
    Attribute (\config -> { config | width = Just px })


{-| Only for a shell without `AppShell.state`, whose skip link works by itself. Makes
the skip link ("Skip to main content") a button that sends this message when it is
used; answer it with `focusContent`. Without it the skip link is an ordinary `#anchor`
link to the content area, which is fine unless you route on the URL fragment (it would
count as a navigation).
-}
onSkipToContent : msg -> Attribute msg
onSkipToContent msg =
    Attribute (\config -> { config | onSkip = Just msg })


{-| Stops the browser from opening a file that is dropped outside a drop zone,
which would replace the whole application. Give it a message that does nothing:
it is sent over and over while a file is dragged across the shell, and once more
for the drop. A [Klar.FileDrop](Klar-FileDrop) zone inside the shell still takes
its own drops, and other drags (text, links) are left alone.

    AppShell.onStrayDrop NoOp

-}
onStrayDrop : msg -> Attribute msg
onStrayDrop msg =
    Attribute (\config -> { config | onStrayDrop = Just msg })


{-| The place for the application's global keyboard shortcuts. Pass the result of
`Shortcut.listen` from [Klar.Shortcut](Klar-Shortcut); the shell root becomes
focusable (`tabindex="-1"`) so that key presses anywhere inside it reach the
listener, and the browser's own action for a key like Ctrl+K is prevented.

    AppShell.shortcuts (Shortcut.listen ShortcutMsg allShortcuts model.shortcuts)

It listens only inside the shell: it hears the key presses whose target is the
shell root or an element in it (its dialogs and other overlays included). A key
pressed while the focus is on the page itself (`<body>`: before anything has been
clicked or focused, or after the focused element was removed, as when a dialog
closes) never passes through the shell, so keep
`Shortcut.subscription ShortcutMsg allShortcuts model.shortcuts` in the
application's subscriptions as well. It handles only the presses whose target is
the page itself (`<body>`, `<html>` or the document), so nothing fires twice, but
it cannot prevent the browser's own action for them.

The shell takes one listener and the application has one `Shortcut.State`, so the
shortcuts of a page do not get a listener or a state of their own: the page exports
`shortcuts : (Msg -> msg) -> List (Shortcut msg)`, and Main gives
`globalShortcuts ++ pageShortcuts` (chosen by the route) to `AppShell.shortcuts`,
`Shortcut.subscription` and `Shortcut.update`. A second `Shortcut.subscription` beside
the shell's would not help: it hears only presses made while nothing has focus. Recipe 27
in `website/RECIPES.md` shows the whole wiring.

-}
shortcuts : Html.Attribute msg -> Attribute msg
shortcuts value =
    Attribute (\config -> { config | shortcuts = Just value })


{-| The density and the language of the application, from its `Klar.Settings`.
Everything inside the shell follows the density (the rows of tables, controls, cards,
lists and trees), with no attribute on the components; a component that is given its
own density (`Table.setDensity`) keeps it. The text of the shell and its `lang` follow
the language (`Settings.withLocale`); English without it. The components inside
take the language from their own `settings`.

    AppShell.settings model.settings

-}
settings : Settings -> Attribute msg
settings value =
    Attribute
        (\config ->
            { config
                | density = Settings.density value
                , locale = Settings.locale value
                , shared = value
            }
        )



-- COMMANDS


{-| Only for a shell without `AppShell.state`, whose `update` does it (or
`closeDrawer`). Moves keyboard focus to the menu button in the top bar (the one that
opens the sidebar drawer on narrow shells). Use it when the drawer closes, so that a
keyboard user does not lose their place: the links of a closed drawer cannot
take focus any more. The first argument is the id of the shell (see `id`); the
message is sent when the command is done, whether the button was found or not,
so use one that changes nothing.

    AppShell.focusMenuButton "app-shell" NoOp

-}
focusMenuButton : String -> msg -> Cmd msg
focusMenuButton shellId done =
    Internal.focus (menuButtonId shellId) done


{-| Only for a shell without `AppShell.state` (with a `State`, use `goToContent`).
Moves keyboard focus to the content area: the answer to `onSkipToContent`, and what to
do after a route change, because the element that had focus went with the old page. The first
argument is the id of the shell (see `id`); the message is sent when the command
is done, whether the content area was found or not, so use one that changes
nothing.

    AppShell.focusContent "app-shell" NoOp

-}
focusContent : String -> msg -> Cmd msg
focusContent shellId done =
    Internal.focus (contentId shellId) done


{-| Only for a shell without `AppShell.state`, whose `update` does it when the page
changes. Scrolls the content area back to the top. The page itself never scrolls, so
the browser does not do this for you when the route changes. The first argument
is the id of the shell (see `id`); the message is sent when the command is done,
whether the content area was found or not, so use one that changes nothing.

    AppShell.resetScroll "app-shell" NoOp

-}
resetScroll : String -> msg -> Cmd msg
resetScroll shellId done =
    Dom.setViewportOf (contentId shellId) 0 0
        |> Task.attempt (\_ -> done)



-- STATE


{-| What the shell remembers for you: whether the sidebar is collapsed to icons,
whether the sidebar drawer is open, the state of the side menu (its open groups) and
the page it shows as current. `page` is the key type of the side menu (see
[Klar.Ids](Klar-Ids)), a custom type of your own such as `Orders | Customers | Reports`.
Keep one in your model, make it with `init`, and give it to `state` and `sideNav`.
-}
type State page
    = State (Inner page)


{-| A shell with the sidebar open, the drawer closed and no page current. The `id` is
the DOM id of the shell, unique on the page; the ids inside it (`-content`, `-sidebar`,
`-search`, `-menu`) and the side menu (`-nav`) start with it. The `key` and the `url`
are the ones `Browser.application` gave to your `init`: the shell pushes the address of
a link with the key, so you do not write the `LinkClicked` branch, and compares every
new address with the last one, to tell a new page from a new query. Routes in the
fragment start with `/` (`#/orders`); any other fragment names an element of the page.

    AppShell.init { id = "app-shell", key = key, url = url }

-}
init : { id : String, key : Nav.Key, url : Url } -> State page
init options =
    State
        { id = options.id
        , key = options.key
        , url = options.url
        , sideNav = SideNav.init (options.id ++ "-nav")
        , current = Nothing
        , collapsed = False
        , drawerOpen = False
        , enterOn = Nothing
        , landing = Address.Stay
        , tipsHidden = False
        , focusWatch = Nothing
        , focusWatches = 0
        , takingFocus = False
        }


{-| Tells the shell which page is current: the link of the side menu that is marked
and gets focus when the drawer opens. It also opens the groups that contain it. Pass
the same entries you give to `sideNav`. Call it when the application starts and when
the route changes; this is the one call a route change needs. The entries are used
only to reveal the page's group; the labels you see come from the entries you give to
`sideNav`, so a change of language needs no new `setPage`.

    AppShell.setPage navigation Orders model.shell

A page that has no entry marks none. Give a page that belongs to an entry (the detail of
an order, a form) as that entry, so the user sees which part of the application it is in:

    type Page
        = Orders
        | OrderDetail String
        | Customers

    section : Page -> Page
    section shown =
        case shown of
            OrderDetail _ ->
                Orders

            _ ->
                shown

    AppShell.setPage navigation (section model.page) model.shell

-}
setPage : List (SideNav.Entry page msg) -> page -> State page -> State page
setPage entries page (State inner) =
    State
        { inner
            | current = Just page
            , sideNav = SideNav.reveal page entries inner.sideNav
        }


{-| The messages of the shell: its toggles, the skip link, the side menu and the
address of the page. Wrap it in one constructor of your own, `ShellMsg`.
-}
type Msg
    = UrlRequested Browser.UrlRequest
    | UrlChanged Url
    | SideNavMsg SideNav.Msg
    | SidebarLinkKey String
    | ToggleSidebar
    | ToggleDrawer
    | CloseDrawer
    | SkipToContent
    | WidthKnown Float
    | TipsHidden Bool
    | FocusLost
    | FocusWatchEnd Int
    | FocusTakenFrom String
    | FocusSettled
    | NoOp


{-| Handles every message of the shell and returns the commands it needs: the
sidebar and the drawer open and close, a drawer that opens sends focus to the current
link, one that closes gives it back to the menu button, the skip link goes to the
content, and a link is followed (see the module docs for the rules). A new page closes
the drawer and scrolls the content to the top. Focus goes to the content after a link
the shell followed (unless the user chose it with Enter in the side menu) and when the
open drawer closes; an address the application pushed itself and the Back and Forward
buttons leave focus where it is, unless nothing has focus once the new page is drawn
(see "Focus after a new page" in the module docs). A new query on the same page changes none
of that.

The third part is the one place where the application learns that the route changed:
it is the address, once, after the browser has changed it (a link, the Back button, a
`pushUrl` or `replaceUrl` of yours), also when only the query changed. Answer it with
your routing and `setPage`.

    ShellMsg m ->
        let
            ( shell, cmd, address ) =
                AppShell.update m model.shell

            next =
                { model | shell = shell }
        in
        case address of
            Just url ->
                enter (routeFromUrl url) next |> addCmd (Cmd.map ShellMsg cmd)

            Nothing ->
                ( next, Cmd.map ShellMsg cmd )

-}
update : Msg -> State page -> ( State page, Cmd Msg, Maybe Url )
update msg (State inner) =
    case msg of
        UrlRequested request ->
            let
                ( next, cmd ) =
                    follow request (State inner)
            in
            ( next, cmd, Nothing )

        UrlChanged url ->
            let
                ( nav, effects ) =
                    Address.arrive url (navOf inner)

                arrived =
                    withNav nav inner
            in
            if List.member Address.WatchFocus effects then
                let
                    watch =
                        inner.focusWatches + 1
                in
                ( State { arrived | focusWatch = Just watch, focusWatches = watch }
                , Cmd.batch
                    [ run inner effects
                    , Process.sleep focusWatchMs |> Task.perform (\_ -> FocusWatchEnd watch)
                    ]
                , Just url
                )

            else
                -- a watch that runs goes on (a page that puts its default query in the
                -- address with `replaceUrl` right away)
                ( State arrived, run inner effects, Just url )

        FocusLost ->
            case inner.focusWatch of
                Just _ ->
                    ( State { inner | focusWatch = Nothing, takingFocus = True }
                    , focusContent inner.id FocusSettled
                    , Nothing
                    )

                Nothing ->
                    ( State inner, Cmd.none, Nothing )

        FocusTakenFrom target ->
            -- The page's own `Klar.focus` ran in the same frame, just before the
            -- shell's: the page has the first word, so its element gets focus back.
            if inner.takingFocus then
                ( State { inner | takingFocus = False }, Internal.focus target NoOp, Nothing )

            else
                ( State inner, Cmd.none, Nothing )

        FocusSettled ->
            ( State { inner | takingFocus = False }, Cmd.none, Nothing )

        FocusWatchEnd watch ->
            if inner.focusWatch == Just watch then
                ( State { inner | focusWatch = Nothing }, Cmd.none, Nothing )

            else
                ( State inner, Cmd.none, Nothing )

        SideNavMsg m ->
            let
                ( menu, cmd ) =
                    SideNav.update m inner.sideNav
            in
            ( State { inner | sideNav = menu }, Cmd.map SideNavMsg cmd, Nothing )

        SidebarLinkKey href ->
            ( State { inner | enterOn = Url.fromString href }, Cmd.none, Nothing )

        ToggleSidebar ->
            ( State { inner | collapsed = not inner.collapsed }, Cmd.none, Nothing )

        ToggleDrawer ->
            if inner.drawerOpen then
                update CloseDrawer (State inner)

            else
                -- The links come after the whole top bar: take the keyboard to the
                -- current page instead of making it tab there.
                ( State { inner | drawerOpen = True }
                , SideNav.focusCurrent inner.sideNav NoOp
                , Nothing
                )

        CloseDrawer ->
            let
                ( next, cmd ) =
                    closeDrawer (State inner)
            in
            ( next, cmd, Nothing )

        SkipToContent ->
            ( State inner, focusContent inner.id NoOp, Nothing )

        WidthKnown pixels ->
            update
                (if pixels < 900 then
                    ToggleDrawer

                 else
                    ToggleSidebar
                )
                (State inner)

        TipsHidden hidden ->
            ( State { inner | tipsHidden = hidden }, Cmd.none, Nothing )

        NoOp ->
            ( State inner, Cmd.none, Nothing )


{-| The shell's own parts of the frame, in one attribute: its id, the toggles of the
sidebar and the drawer, whether they are open, and the skip link with its answer. It
wins over the attributes of the section "Without a State" wherever it stands in the
list.

    AppShell.view [ AppShell.state ShellMsg model.shell, AppShell.brand brand ] [ page ]

-}
state : (Msg -> msg) -> State page -> Attribute msg
state toMsg (State inner) =
    Attribute
        (\config ->
            { config
                | fromState =
                    Just
                        { id = inner.id
                        , collapsed = inner.collapsed
                        , drawerOpen = inner.drawerOpen
                        , onToggleSidebar = toMsg ToggleSidebar
                        , onToggleDrawer = toMsg ToggleDrawer
                        , onCloseDrawer = toMsg CloseDrawer
                        , onSkip = toMsg SkipToContent
                        , onSidebarLinkKey = \href -> toMsg (SidebarLinkKey href)
                        , tipsHidden = inner.tipsHidden
                        , onTipsHidden = \hidden -> toMsg (TipsHidden hidden)
                        , focusWatch = inner.focusWatch
                        , onFocusLost = toMsg FocusLost
                        , takingFocus = inner.takingFocus
                        , onFocusTakenFrom = \target -> toMsg (FocusTakenFrom target)
                        }
            }
        )


{-| Follows a click on a link the way the shell does it: another address of the
application with `pushUrl`, the address the user is on with `replaceUrl` (the page is
entered again, without another entry in the history), a link to an element of the page
(`#field-id`: a fragment that does not start with `/`) by scrolling the content to that
element and moving focus there, and an address elsewhere with `load`. The new page that
comes gets focus in its content. A link chosen in the open drawer closes it and sends
focus to the content.

`AppShell.onUrlRequest` does this for every click. Call it yourself only from an
`onUrlRequest` of your own that asks first, such as a
[`LeaveGuard`](Klar-LeaveGuard) (see "Links that must ask first" above).

    ( shell, cmd ) =
        AppShell.follow request model.shell

-}
follow : Browser.UrlRequest -> State page -> ( State page, Cmd Msg )
follow request (State inner) =
    let
        ( nav, effects ) =
            Address.followLink request (navOf inner)
    in
    ( State (withNav nav inner), run inner effects )


navOf : Inner page -> Address.Nav
navOf inner =
    { url = inner.url
    , drawerOpen = inner.drawerOpen
    , enterOn = inner.enterOn
    , landing = inner.landing
    }


withNav : Address.Nav -> Inner page -> Inner page
withNav nav inner =
    { inner
        | url = nav.url
        , drawerOpen = nav.drawerOpen
        , enterOn = nav.enterOn
        , landing = nav.landing
    }


{-| The commands of the effects that `Address` decided on.
-}
run : Inner page -> List Address.Effect -> Cmd Msg
run inner effects =
    Cmd.batch
        (List.map
            (\effect ->
                case effect of
                    Address.PushUrl href ->
                        Nav.pushUrl inner.key href

                    Address.ReplaceUrl href ->
                        Nav.replaceUrl inner.key href

                    Address.Load href ->
                        Nav.load href

                    Address.FocusContent ->
                        focusContent inner.id NoOp

                    Address.ResetScroll ->
                        resetScroll inner.id NoOp

                    Address.ShowElement target ->
                        showElement inner.id target

                    Address.WatchFocus ->
                        -- the watch is state: see `update`
                        Cmd.none
            )
            effects
        )


{-| A link to an element of the page: the content scrolls so that the element is at its
top (the browser does that for a focusable element only), and the element gets focus
when it can take it (a heading or a section without a `tabindex` cannot; the scroll is
then the whole answer).
-}
showElement : String -> String -> Cmd Msg
showElement shellId target =
    Cmd.batch
        [ Task.map3
            (\area viewport element ->
                ( viewport.viewport.x, viewport.viewport.y + element.element.y - area.element.y )
            )
            (Dom.getElement (contentId shellId))
            (Dom.getViewportOf (contentId shellId))
            (Dom.getElement target)
            |> Task.andThen (\( x, y ) -> Dom.setViewportOf (contentId shellId) x y)
            |> Task.attempt (\_ -> NoOp)
        , Internal.focus target NoOp
        ]


{-| Whether the sidebar is collapsed to icons on a wide shell (the toggle in the top bar
flips it). Save it with the user's settings to restore it with `setSidebarCollapsed`.
-}
isSidebarCollapsed : State page -> Bool
isSidebarCollapsed (State inner) =
    inner.collapsed


{-| Collapses the sidebar to icons (`True`) or shows it at full width (`False`), for
instance to restore the preference the user had last time, right after `init`.

    AppShell.init { id = "app-shell", key = key, url = url }
        |> AppShell.setSidebarCollapsed flags.sidebarCollapsed

-}
setSidebarCollapsed : Bool -> State page -> State page
setSidebarCollapsed value (State inner) =
    State { inner | collapsed = value }


{-| Whether the sidebar drawer of a narrow shell is open.
-}
isDrawerOpen : State page -> Bool
isDrawerOpen (State inner) =
    inner.drawerOpen


{-| Closes the sidebar drawer from your own code (a command of the palette, a shortcut)
and gives keyboard focus back to the menu button, because the links of a closed drawer
cannot hold it. Does nothing when the drawer is closed.

    let
        ( shell, cmd ) =
            AppShell.closeDrawer model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

-}
closeDrawer : State page -> ( State page, Cmd Msg )
closeDrawer (State inner) =
    if inner.drawerOpen then
        ( State { inner | drawerOpen = False }, focusMenuButton inner.id NoOp )

    else
        ( State inner, Cmd.none )


{-| The side menu, to put in the `sidebar` (alone, or with other things under it). It
is a [`SideNav.view`](Klar-SideNav#view) with the state the shell keeps: the page from
`setPage` is the current one, it is collapsed with the sidebar, and its messages are
the shell's. Give it the `entries` and any other attribute of `SideNav`.

    AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries navigation ] model.shell)

-}
sideNav : (Msg -> msg) -> List (SideNav.Attribute page msg) -> State page -> Html msg
sideNav toMsg attributes (State inner) =
    SideNav.view (\m -> toMsg (SideNavMsg m))
        (SideNav.collapsed inner.collapsed
            :: (case inner.current of
                    Just page ->
                        [ SideNav.current page ]

                    Nothing ->
                        []
               )
            ++ attributes
        )
        inner.sideNav


{-| What to give `Browser.application` as `onUrlRequest`, with your constructor of the
shell's message: a click on a link is followed as `follow` describes. Use your own message
instead only when a click must be held back, for example by a
[`LeaveGuard`](Klar-LeaveGuard), and hand the request to `follow` when it may go on. Keep
`onUrlChange` the shell's even then: its `update` reports the `Url`, and that `Url` is what
you give to `LeaveGuard.onUrlChange` (the guard answers the clicks and the Back and Forward
buttons, the shell reports the address).

    Browser.application
        { onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        , ...
        }

-}
onUrlRequest : (Msg -> msg) -> Browser.UrlRequest -> msg
onUrlRequest toMsg request =
    toMsg (UrlRequested request)


{-| What to give `Browser.application` as `onUrlChange`: see `onUrlRequest`. `update`
reports the address.
-}
onUrlChange : (Msg -> msg) -> Url -> msg
onUrlChange toMsg url =
    toMsg (UrlChanged url)


{-| Collapses the sidebar to icons on a wide shell (900px or more) and opens or closes
the drawer on a narrow one: what a shortcut such as `[` should do. The layout follows the
width of the shell itself, not of the window (a framed shell, a shell beside a splitter
pane), so it measures the shell, and the answer comes back as a message of the shell.

    ( model, Cmd.map ShellMsg (AppShell.toggleSidebar model.shell) )

-}
toggleSidebar : State page -> Cmd Msg
toggleSidebar (State inner) =
    Dom.getElement inner.id
        |> Task.attempt
            (\result ->
                case result of
                    Ok element ->
                        WidthKnown element.element.width

                    Err _ ->
                        NoOp
            )


{-| Moves keyboard focus to the content area: the answer to the skip link, and what
to do when a command of yours replaced the page or pushed a new address from a control
that goes with the old page (a Save button, a command of the palette), because the
element that had focus went with it. Links that the shell follows do this by themselves.

    Cmd.map ShellMsg (AppShell.goToContent model.shell)

This is the one to use with `AppShell.state`; `focusContent` does the same for a shell
wired by hand, which has no `State`.

-}
goToContent : State page -> Cmd Msg
goToContent (State inner) =
    focusContent inner.id NoOp



-- VIEW


{-| A product name with an optional logo, as a link to the start page; pass the
result to `brand`. `href` is where the link goes (`#/` for the start page of a
single page application). With a `logo`, shells narrower than 430px hide the name
and show only the logo; without one the name stays, cut with an ellipsis when it
does not fit.

    AppShell.brandLink
        { name = "Acme Operations"
        , href = "#/"
        , logo = Just (Icon.sized Icon.Large Icon.layers)
        }

-}
brandLink : { name : String, href : String, logo : Maybe (Html msg) } -> Html msg
brandLink options =
    Html.a
        [ Internal.cls
            [ "klar-app-shell__brand-link"
            , if isJust options.logo then
                "klar-app-shell__brand-link--logo"

              else
                ""
            ]
        , Attr.href options.href
        ]
        [ Internal.viewMaybe (\logo -> Html.span [ Internal.cls [ "klar-app-shell__logo" ] ] [ logo ]) options.logo
        , Html.span [ Internal.cls [ "klar-app-shell__brand-name" ], Attr.title options.name ] [ Html.text options.name ]
        ]


{-| The shell around the page. The attributes fill the top bar, the sidebar and the
other parts; the second argument is the content of the current page, which is
placed in the scrolling `main` area. The module documentation walks through a
complete example.
-}
view : List (Attribute msg) -> List (Html msg) -> Html msg
view attributes content =
    let
        config =
            configure attributes

        strings =
            texts config.locale

        layer =
            Overlay.layer config.overlays

        frame =
            List.filterMap identity
                [ config.height |> Maybe.map (\px -> ( "--klar-app-shell-h", String.fromInt px ++ "px" ))
                , config.width |> Maybe.map (\px -> ( "--klar-app-shell-w", String.fromInt px ++ "px" ))
                ]
    in
    Html.div
        ([ Internal.cls
            [ "klar-app-shell"
            , if config.collapsed then
                "klar-app-shell--collapsed"

              else
                ""
            , if config.drawerOpen then
                "klar-app-shell--drawer-open"

              else
                ""
            , if isJust config.height then
                "klar-app-shell--framed"

              else
                ""
            , if layer.blocked then
                "klar-app-shell--modal-open"

              else
                ""
            , if isJust config.sidebar then
                ""

              else
                "klar-app-shell--no-sidebar"
            ]
         , Attr.id config.id
         , Internal.attrIf (Maybe.map .tipsHidden config.fromState == Just True) (Attr.attribute "data-klar-tips-hidden" "")
         , Internal.densityAttr config.density

         -- `<html lang>` cannot change without JavaScript; the language of the
         -- application's own subtree can, so screen readers pronounce it right.
         , Attr.lang (Locale.pick config.locale { nb = "nb", en = "en" })
         , Internal.styleVars frame
         , Internal.attrMaybe identity config.shortcuts
         , Internal.attrIf (isJust config.shortcuts) (Attr.tabindex -1)
         ]
            ++ strayDropGuard config.onStrayDrop
            ++ tipsBack config.fromState
        )
        (layer.watch
            [ Html.div
                ([ Internal.cls [ "klar-app-shell__chrome" ]
                 , Internal.attrIf layer.blocked (Attr.attribute "inert" "")
                 ]
                    -- Not on the root: a node keeps one keydown handler only, and the
                    -- root already has the application's shortcuts. Here it also
                    -- leaves Escape inside dialogs alone.
                    ++ (case ( config.drawerOpen, config.onCloseDrawer, config.fromState ) of
                            ( True, Just close, _ ) ->
                                [ Event.preventDefaultOn "keydown" (unusedEscape close) ]

                            ( _, _, Just parts ) ->
                                tipKeys parts

                            _ ->
                                []
                       )
                )
                [ viewSkipLink config strings
                , Internal.viewMaybe (\html -> Html.div [ Internal.cls [ "klar-app-shell__banner" ] ] [ html ]) config.banner
                , viewBar config strings
                , Html.div [ Internal.cls [ "klar-app-shell__body" ] ]
                    [ viewSidebar config
                    , viewBackdrop config
                    , viewContent config content
                    ]

                -- last, so that it comes and goes without moving the parts before it
                , case config.fromState of
                    Just parts ->
                        case parts.focusWatch of
                            Just watch ->
                                -- keyed by the watch: a page that comes while the
                                -- watch of the last one runs starts the wait anew
                                Keyed.node "div"
                                    [ Internal.cls [ "klar-contents" ] ]
                                    [ ( String.fromInt watch, focusGuard config.id parts.onFocusLost ) ]

                            Nothing ->
                                Html.text ""

                    Nothing ->
                        Html.text ""
                ]

            -- Always in the page, so that a new title is a change a screen reader
            -- announces (a region that appears with its text is not), and outside
            -- the chrome, which is inert while a dialog is open.
            , Html.div
                [ Internal.cls [ "klar-sr-only" ]
                , Attr.attribute "aria-live" "polite"
                , Attr.attribute "aria-atomic" "true"
                ]
                [ Html.text config.pageTitle ]
            , Html.div [ Internal.cls [ "klar-app-shell__overlays" ] ]
                -- once on the page, as `klar-page-start` is
                (Internal.viewIf (not (isJust config.height)) Focus.pageLookout :: layer.overlays)
            ]
        )


{-| Drawn for a moment after a new page arrived with focus left where it was
(`Address.WatchFocus`). The stylesheet animates it while nothing on the page but the
shell root has focus (`:root:not(:has(:focus:not(.klar-app-shell)))`, after 60ms, in
`css/Navigation.css`); its `animationstart` is the only sign plain Elm gets that focus is
on the body, as with the guard of a `Klar.Modal`. `:focus` also stops matching while the
window has no focus (another window, DevTools, the parent of an iframe) with the control
still the active element, so the message is sent only when `document.activeElement` is
really nothing: `null`, the body or the shell root.
-}
focusGuard : String -> msg -> Html msg
focusGuard shellId lost =
    Html.span
        [ Internal.cls [ "klar-app-shell__focus-guard" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart"
            (Decode.field "animationName" Decode.string
                |> Decode.andThen
                    (\name ->
                        if name == "klar-focus-lost" then
                            Decode.at [ "target", "ownerDocument", "activeElement" ]
                                (Decode.nullable
                                    (Decode.map2 Tuple.pair
                                        (Decode.field "tagName" Decode.string)
                                        (Decode.oneOf [ Decode.field "id" Decode.string, Decode.succeed "" ])
                                    )
                                )
                                |> Decode.andThen
                                    (\active ->
                                        case active of
                                            Nothing ->
                                                Decode.succeed lost

                                            Just ( tag, id_ ) ->
                                                if tag == "BODY" || id_ == shellId then
                                                    Decode.succeed lost

                                                else
                                                    Decode.fail "a control still has focus"
                                    )

                        else
                            Decode.fail "another animation"
                    )
            )
        ]
        []


{-| The content area got focus from an element of the page (`relatedTarget`) while the
shell was sending it there. Plain Elm can only focus, not focus on a condition: the
signal that nothing has focus can come in the very frame in which a `Klar.focus` of the
page is waiting, and then the shell's own runs right after it. The element (its id) gets
focus back. From nothing, or from the shell root, the content keeps it.
-}
takenFrom : String -> (String -> msg) -> Decoder msg
takenFrom shellId toMsg =
    Decode.at [ "relatedTarget", "id" ] Decode.string
        |> Decode.andThen
            (\target ->
                if target == "" || target == shellId then
                    Decode.fail "nothing had focus"

                else
                    Decode.succeed (toMsg target)
            )


{-| How long after a new page the shell watches for focus on the body: long enough for
the application to draw the new page (also one that waits a moment for its data before
it replaces the old one), short enough that a later click on empty space is left alone.
-}
focusWatchMs : Float
focusWatchMs =
    1000


{-| An unused Escape hides the tooltips of the page (WCAG 1.4.13: a tip can be
dismissed without moving the pointer or the focus); the next pointer move or focus
move shows them again. The Escape keeps its default, so the application's own
shortcuts still see it.
-}
tipKeys : StateParts msg -> List (Html.Attribute msg)
tipKeys parts =
    if parts.tipsHidden then
        []

    else
        [ Event.preventDefaultOn "keydown" (unusedEscape (parts.onTipsHidden True) |> Decode.map (\( msg, _ ) -> ( msg, False ))) ]


{-| On the root, so that a pointer or focus move in a dialog or the open drawer
(outside the chrome, or with the chrome's keys taken by the drawer) shows the tips
again too.
-}
tipsBack : Maybe (StateParts msg) -> List (Html.Attribute msg)
tipsBack fromState =
    case fromState of
        Just parts ->
            if parts.tipsHidden then
                [ Event.on "mousemove" (Decode.succeed (parts.onTipsHidden False))
                , Event.on "focusin" (Decode.succeed (parts.onTipsHidden False))
                ]

            else
                []

        Nothing ->
            []


{-| An Escape that nothing inside used (`Klar.Internal.Escape.unused`: so one press
does one thing). The drawer prevents the default of the Escape it takes, for the
shortcuts of the application on the root.
-}
unusedEscape : msg -> Decoder ( msg, Bool )
unusedEscape msg =
    Escape.unused msg |> Decode.map (\m -> ( m, True ))


{-| Enter on a link of the sidebar, before its click follows the link: the page that
comes is chosen in the side menu, whose link keeps focus. The message gets the address
of the link, so that only a click on that same link counts (a link the browser opens
itself, such as one with a `target`, never reaches the shell).
-}
enterOnLink : (String -> msg) -> Decoder msg
enterOnLink toMsg =
    Decode.map3 (\key tag href -> ( key, tag, href ))
        Internal.keyOnly
        (Decode.at [ "target", "tagName" ] Decode.string)
        (Decode.oneOf [ Decode.at [ "target", "href" ] Decode.string, Decode.succeed "" ])
        |> Decode.andThen
            (\( key, tag, href ) ->
                if key == "Enter" && String.toUpper tag == "A" && href /= "" then
                    Decode.succeed (toMsg href)

                else
                    Decode.fail "not Enter on a link"
            )


{-| The two events that make the page a place where a file can be dropped, and
cancel the drop, so the browser does not open the file. Only drags that carry
files; the dragover of a `FileDrop` zone bubbles up here too and is harmless.
-}
strayDropGuard : Maybe msg -> List (Html.Attribute msg)
strayDropGuard maybeMsg =
    case maybeMsg of
        Nothing ->
            []

        Just msg ->
            let
                filesOnly =
                    Decode.at [ "dataTransfer", "types" ] (Decode.list Decode.string)
                        |> Decode.andThen
                            (\types ->
                                if List.member "Files" types then
                                    Decode.succeed ( msg, True )

                                else
                                    Decode.fail "not a file"
                            )
            in
            [ Event.preventDefaultOn "dragover" filesOnly
            , Event.preventDefaultOn "drop" filesOnly
            ]


viewSkipLink : Config msg -> Texts -> Html msg
viewSkipLink config strings =
    case config.onSkip of
        Just msg ->
            Html.button
                [ Internal.cls [ "klar-app-shell__skip" ]
                , Attr.type_ "button"
                , Events.onClick msg
                ]
                [ Html.text strings.skip ]

        Nothing ->
            Html.a
                [ Internal.cls [ "klar-app-shell__skip" ]
                , Attr.href ("#" ++ contentId config.id)
                ]
                [ Html.text strings.skip ]


viewBar : Config msg -> Texts -> Html msg
viewBar config strings =
    let
        hasSidebar =
            isJust config.sidebar

        wideToggle =
            Button.iconOnly
                ([ Button.ghost
                 , Button.expanded (not config.collapsed)
                 , Button.htmlAttrs
                    [ Internal.cls [ "klar-app-shell__toggle", "klar-app-shell__toggle--wide" ]
                    , Attr.attribute "aria-controls" (sidebarId config.id)
                    ]
                 ]
                    ++ (case config.onToggleSidebar of
                            Just msg ->
                                [ Button.onClick msg ]

                            Nothing ->
                                []
                       )
                )
                Icon.sidebar
                (if config.collapsed then
                    strings.expand

                 else
                    strings.collapse
                )

        narrowToggle =
            Button.iconOnly
                ([ Button.ghost
                 , Button.id (menuButtonId config.id)
                 , Button.expanded config.drawerOpen
                 , Button.htmlAttrs
                    [ Internal.cls [ "klar-app-shell__toggle", "klar-app-shell__toggle--narrow" ]
                    , Attr.attribute "aria-controls" (sidebarId config.id)
                    ]
                 ]
                    ++ (case firstJust config.onToggleDrawer config.onToggleSidebar of
                            Just msg ->
                                [ Button.onClick msg ]

                            Nothing ->
                                []
                       )
                )
                Icon.menu
                strings.menu
    in
    Html.header [ Internal.cls [ "klar-app-shell__bar" ] ]
        [ Html.div [ Internal.cls [ "klar-app-shell__bar-start" ] ]
            [ Internal.viewIf (hasSidebar && isJust config.onToggleSidebar) wideToggle
            , Internal.viewIf (hasSidebar && isJust (firstJust config.onToggleDrawer config.onToggleSidebar)) narrowToggle
            , Internal.viewMaybe (\html -> Html.div [ Internal.cls [ "klar-app-shell__brand" ] ] [ html ]) config.brand
            ]
        , Html.div [ Internal.cls [ "klar-app-shell__bar-middle" ] ]
            [ case config.onSearch of
                Just msg ->
                    viewSearch config strings msg

                Nothing ->
                    Html.text ""
            ]
        , Html.div [ Internal.cls [ "klar-app-shell__bar-end" ] ]
            [ Internal.viewIf (not (List.isEmpty config.actions))
                (Html.div [ Internal.cls [ "klar-app-shell__actions" ] ] config.actions)
            , viewUser config
            ]
        ]


viewSearch : Config msg -> Texts -> msg -> Html msg
viewSearch config strings msg =
    let
        -- one notation for the caps, the tooltip and aria-keyshortcuts (⌘ K on a Mac)
        kbdSettings =
            [ Kbd.settings (Settings.withLocale config.locale config.shared) ]

        written =
            Kbd.toString kbdSettings config.searchShortcut
    in
    Html.button
        ([ Internal.cls [ "klar-app-shell__search" ]
         , Attr.id (searchId config.id)
         , Attr.type_ "button"

         -- The name contains the visible text (WCAG "label in name").
         , Attr.attribute "aria-label" (Maybe.withDefault strings.searchLabel config.searchPlaceholder)
         , Attr.title
            (if String.isEmpty written then
                strings.searchLabel

             else
                strings.searchLabel ++ " (" ++ written ++ ")"
            )
         , Events.onClick msg
         ]
            ++ searchAria config
        )
        [ Icon.view Icon.search
        , Html.span [ Internal.cls [ "klar-app-shell__search-text" ] ]
            [ Html.text (Maybe.withDefault strings.search config.searchPlaceholder) ]
        , Internal.viewIf (not (String.isEmpty written))
            (Html.span [ Internal.cls [ "klar-app-shell__search-keys" ] ] [ Kbd.view (Kbd.small :: kbdSettings) config.searchShortcut ])
        ]


searchAria : Config msg -> List (Html.Attribute msg)
searchAria config =
    case Aria.keyShortcuts { mac = Settings.platform config.shared == Settings.mac } config.searchShortcut of
        Just value ->
            [ Attr.attribute "aria-keyshortcuts" value ]

        Nothing ->
            []


viewUser : Config msg -> Html msg
viewUser config =
    case config.userName of
        Nothing ->
            Internal.viewMaybe identity config.userMenu

        Just name ->
            Html.div [ Internal.cls [ "klar-app-shell__user" ] ]
                [ case config.userAvatar of
                    Just avatar ->
                        Html.span [ Internal.cls [ "klar-app-shell__avatar-slot" ], Attr.attribute "aria-hidden" "true" ] [ avatar ]

                    Nothing ->
                        Html.span
                            [ Internal.cls [ "klar-app-shell__avatar" ]
                            , Attr.attribute "aria-hidden" "true"
                            ]
                            [ Html.text (initials name) ]
                , Html.span [ Internal.cls [ "klar-app-shell__user-text" ] ]
                    [ Html.span [ Internal.cls [ "klar-app-shell__user-name" ], Attr.title name ] [ Html.text name ]
                    , Internal.viewMaybe
                        (\role -> Html.span [ Internal.cls [ "klar-app-shell__user-role" ], Attr.title role ] [ Html.text role ])
                        config.userRole
                    ]
                , Internal.viewMaybe identity config.userMenu
                ]


viewSidebar : Config msg -> Html msg
viewSidebar config =
    case config.sidebar of
        Just content ->
            Html.aside
                [ Internal.cls [ "klar-app-shell__sidebar" ]
                , Attr.id (sidebarId config.id)
                , Attr.attribute "aria-label" (texts config.locale).sidebar
                , Internal.attrMaybe (\toMsg -> Event.on "keydown" (enterOnLink toMsg)) config.onSidebarLinkKey
                ]
                [ content ]

        Nothing ->
            Html.text ""


viewBackdrop : Config msg -> Html msg
viewBackdrop config =
    case ( config.drawerOpen, config.onCloseDrawer ) of
        ( True, Just close ) ->
            Html.div
                [ Internal.cls [ "klar-app-shell__backdrop" ]
                , Attr.attribute "aria-hidden" "true"
                , Events.onClick close
                ]
                []

        ( True, Nothing ) ->
            Html.div [ Internal.cls [ "klar-app-shell__backdrop" ], Attr.attribute "aria-hidden" "true" ] []

        _ ->
            Html.text ""


viewContent : Config msg -> List (Html msg) -> Html msg
viewContent config content =
    let
        -- A framed shell is a demo inside another page, which has its own `main`
        -- and its own start of the page.
        framed =
            isJust config.height
    in
    (if framed then
        Html.div

     else
        Html.main_
    )
        [ Internal.cls [ "klar-app-shell__content" ]
        , Attr.id (contentId config.id)
        , Attr.tabindex -1
        , Internal.attrIf framed (Attr.attribute "role" "region")
        , Internal.attrIf framed (Attr.attribute "aria-label" (texts config.locale).content)
        , Internal.styleVars
            [ ( "--klar-content-pad-wide"
              , if config.contentPadding <= 0 then
                    "0px"

                else
                    "var(--klar-space-" ++ String.fromInt (spaceStep config.contentPadding) ++ ")"
              )
            ]
        , case config.fromState of
            Just parts ->
                Internal.attrIf parts.takingFocus (Event.on "focus" (takenFrom config.id parts.onFocusTakenFrom))

            Nothing ->
                Internal.noAttr
        ]
        [ Page.view config.pageKey
            ([ Internal.cls [ "klar-app-shell__page" ]
             , Internal.attrIf (not framed) (Internal.idAttr Internal.pageStartId)
             , Attr.tabindex -1
             ]
                ++ (case config.contentMaxWidth of
                        Just px ->
                            [ Internal.styleVars [ ( "max-width", String.fromInt px ++ "px" ) ] ]

                        Nothing ->
                            []
                   )
            )
            content
        ]
