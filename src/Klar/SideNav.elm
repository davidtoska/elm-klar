module Klar.SideNav exposing
    ( view
    , Entry, item, group, section, rule, withIcon, withCount, withBadge, disabledItem
    , Attribute, entries, current, collapsed, ariaLabel, onSelect, settings
    , State, init, isExpanded, expandGroup, collapseGroup, reveal, focusLink, focusCurrent, Msg, update
    )

{-| Vertical navigation for the sidebar of an application: sections, links with
icons and counts, and groups that open and close.

Use when: the sidebar needs vertical navigation with sections, links, counts and groups that open and close.
Do not use when: you need tabs inside a page (use `Klar.Tabs`) or the path to the current page (use `Klar.Breadcrumbs`).
Quick path: `item`, `section`, `withIcon`, `entries`; the state, `init`, `update`, `view` and `reveal`, belong to the shell

**In an application, `Klar.AppShell` holds the state and the messages of the side menu**: you write the
entries (`item`, `withIcon`, with the [Klar.Ids](Klar-Ids) of your page type) and give `AppShell.sideNav ShellMsg [ SideNav.entries menu ] model.shell` to the shell's
`sidebar`. Do not add a `SideNav.State` of your own beside it. The entries you give to
`SideNav.entries` in the view decide the labels (build them from the current language
on every view); `AppShell.setPage` only uses its copy to open the page's group. The wiring below is for a side menu
without the shell (a gallery, a drawer of your own).

    import Klar.Icon as Icon
    import Klar.Ids as Ids
    import Klar.SideNav as SideNav

    -- model: sideNav : SideNav.State String
    -- init:  SideNav.init "main-nav" |> SideNav.reveal "reports-monthly" menu

    -- update
    SideNavMsg m ->
        let
            ( sideNav, cmd ) =
                SideNav.update m model.sideNav
        in
        ( { model | sideNav = sideNav }, Cmd.map SideNavMsg cmd )

    -- view
    SideNav.view SideNavMsg
        [ SideNav.entries menu
        , SideNav.current (routeKey model.route)
        , SideNav.collapsed model.sidebarCollapsed
        ]
        model.sideNav

    menu : List (SideNav.Entry String msg)
    menu =
        [ SideNav.section "Workspace"
            [ SideNav.item Ids.string { key = "orders", label = "Orders", href = "#/orders" }
                |> SideNav.withIcon Icon.clipboardCheck
                |> SideNav.withCount 12
            , SideNav.item Ids.string { key = "customers", label = "Customers", href = "#/customers" }
                |> SideNav.withIcon Icon.users
            , SideNav.group Ids.string { key = "reports", label = "Reports" }
                [ SideNav.item Ids.string { key = "reports-monthly", label = "Monthly report", href = "#/reports/monthly" }
                , SideNav.item Ids.string { key = "reports-exports", label = "Exports", href = "#/reports/exports" }
                ]
                |> SideNav.withIcon Icon.barChart
            ]
        ]

Links are real links (`href`), so routing, middle click and "open in new tab"
work as usual. The application says which entry is current by its `key`; that
link gets `aria-current="page"`, a blue tint and an accent bar on the left. A
closed group that contains the current entry is marked too.

**Groups are stateful**: whether a group is open lives in the `State` (a click
toggles it, and the application can call `expandGroup`, `collapseGroup` and
`reveal`). With the shell, `AppShell.setPage` does this. A side menu of your own calls
`reveal` with the current key when the application starts and whenever the route changes
from somewhere else (the browser's back button, a link
in the page), so the current link is never hidden inside a closed group.

`collapsed` shows icons only. The labels stay in the page as the accessible names, and
every top-level link and every closed top-level group shows its label as a tooltip on
keyboard focus and on hover (see [Klar.Tooltip](Klar-Tooltip); Escape hides it; on a
group the hover shows the flyout, whose title names it, instead). A group then opens as
a flyout to the right of its icon. The mouse shows it while it hovers the group (a
preview, which Escape hides inside an `AppShell` or an `Overlay.tipArea`). The keyboard
opens it the way it opens any group, with Enter, Space or Arrow Right, so the button
says `aria-expanded="true"` whenever the flyout shows for the keyboard; focus on a
closed group shows only its tooltip. An open flyout shows while focus is in its group,
and Escape on the button or in the flyout closes it and puts focus back on the button.
When focus leaves the group, or the mouse leaves it while focus is elsewhere, and its
flyout goes away, the group closes too, so `aria-expanded` does not stay "true" over a
hidden flyout (a pen that hovers without touching is the exception: it previews like a
mouse, but only a mouse closes the group when it leaves). With
[Klar.AppShell](Klar-AppShell)'s state the shell keeps this flag itself (its toggle flips it);
on narrow screens the sidebar is a drawer and always shows labels. There the groups
open in place as in the full menu: Escape is left to the drawer (it closes it) and a
group stays open when focus leaves it. SideNav tells the two apart by the layout
(a flyout is out of the flow of the page), not by the flag.

Touch and pen: a device without hover has no mouse to open the flyout, so a
tap on the icon of a group opens it and it stays open until the group is tapped
again (the same open state as the arrow keys use).

Keyboard: this is a list of links with disclosure groups (the WAI-ARIA disclosure
navigation pattern), not a menu or a tree, so every link and every group is a tab stop
of its own and Tab moves between them as usual. A group is a button with
`aria-expanded` (and `aria-controls` while its entries are in the page): Enter or Space
opens and closes it. Arrow Up and Down also move to the
previous and next visible entry, Home and End to the first and last. Arrow Right opens
a closed group and then moves to its first entry; Arrow Left closes an open group, and
on an entry inside a group moves to the group. Disabled links are skipped. The menu is a `nav` landmark, named by `ariaLabel`
("Main menu" by default).


# View

@docs view


# Keys

Every link and group has a key. It is a value of your own type (a `Page`, a
`ReportId`), so a misspelled key is a compile error. Say once how it is written
as text, once, as a [Klar.Ids](Klar-Ids); the menu is then typed by it
(`SideNav.State Page`). The text is used for the DOM ids of the links, so give every key
its own text.

    import Klar.Ids as Ids exposing (Ids)

    type Page
        = Orders
        | Customers

    pageIds : Ids Page
    pageIds =
        Ids.make { toKey = pageToString, fromKey = pageFromString }

    pageToString : Page -> String
    pageToString page =
        case page of
            Orders ->
                "orders"

            Customers ->
                "customers"

    pageFromString : String -> Maybe Page
    pageFromString key =
        case key of
            "orders" ->
                Just Orders

            "customers" ->
                Just Customers

            _ ->
                Nothing


# Entries

@docs Entry, item, group, section, rule, withIcon, withCount, withBadge, disabledItem


# Attributes

@docs Attribute, entries, current, collapsed, ariaLabel, onSelect, settings


# State

@docs State, init, isExpanded, expandGroup, collapseGroup, reveal, focusLink, focusCurrent, Msg, update

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.Format as Format
import Klar.Icon as Icon exposing (Icon)
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Escape as Escape
import Klar.Internal.Event as Event
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Settings as Settings exposing (Settings)
import Klar.Tooltip as Tooltip


textOf : Ids key -> key -> String
textOf =
    Ids.toKey



-- ENTRIES


{-| One line of the menu: a link, a group of links, a captioned section or a thin
rule. Make entries with `item`, `group`, `section` and `rule`, and refine links
and groups with `withIcon`, `withCount`, `withBadge` and `disabledItem`. The
`msg` is the message type of the badges added with `withBadge`.
-}
type Entry key msg
    = LinkEntry (LinkData key msg)
    | GroupEntry (GroupData key msg)
    | SectionEntry String (List (Entry key msg))
    | RuleEntry


type alias LinkData key msg =
    { key : String
    , value : key
    , label : String
    , href : String
    , icon : Maybe Icon
    , count : Maybe Int
    , badge : Maybe (Html msg)
    , disabled : Bool
    }


type alias GroupData key msg =
    { key : String
    , value : key
    , label : String
    , icon : Maybe Icon
    , count : Maybe Int
    , badge : Maybe (Html msg)
    , children : List (Entry key msg)
    }


{-| A link. The `key` identifies the entry (see `current` and `reveal`) and must
be unique in the menu, the `label` is its text, and the `href` is where it goes
(`#/path` for navigation inside a single page application).

    SideNav.item Ids.string { key = "orders", label = "Orders", href = "#/orders" }

-}
item : Ids key -> { key : key, label : String, href : String } -> Entry key msg
item k options =
    LinkEntry
        { key = textOf k options.key
        , value = options.key
        , label = options.label
        , href = options.href
        , icon = Nothing
        , count = Nothing
        , badge = Nothing
        , disabled = False
        }


{-| A group of entries that opens and closes; groups can contain groups. The `key`
identifies the group in the state (`isExpanded`, `expandGroup` and the others) and
must be unique in the menu. A group is a button, not a link, so it has no `href`.

    SideNav.group Ids.string
        { key = "reports", label = "Reports" }
        [ SideNav.item Ids.string { key = "reports-monthly", label = "Monthly report", href = "#/reports/monthly" } ]

-}
group : Ids key -> { key : key, label : String } -> List (Entry key msg) -> Entry key msg
group k options children =
    GroupEntry
        { key = textOf k options.key
        , value = options.key
        , label = options.label
        , icon = Nothing
        , count = Nothing
        , badge = Nothing
        , children = children
        }


{-| A captioned block of entries, such as "Workspace" (shown in capitals, as a
small `h2` heading). An empty caption gives a block without a heading. When the
menu is collapsed the caption is replaced by a thin line.

    SideNav.section "Workspace" [ ordersLink, customersLink ]

-}
section : String -> List (Entry key msg) -> Entry key msg
section heading children =
    SectionEntry heading children


{-| A thin line between entries (`role="separator"`).
-}
rule : Entry key msg
rule =
    RuleEntry


{-| An icon before the label of a link or a group; any other entry is left
unchanged. Give every top-level entry one: the collapsed menu shows nothing else.
-}
withIcon : Icon -> Entry key msg -> Entry key msg
withIcon icon entry =
    case entry of
        LinkEntry data ->
            LinkEntry { data | icon = Just icon }

        GroupEntry data ->
            GroupEntry { data | icon = Just icon }

        other ->
            other


{-| A number pill after the label of a link or a group, such as the number of open
orders; any other entry is left unchanged. It reads "99+" above 99, and the exact
number is in the tooltip and is what a screen reader reads, grouped the way the language of
`settings` writes numbers. In the collapsed menu it becomes a small dot.
-}
withCount : Int -> Entry key msg -> Entry key msg
withCount n entry =
    case entry of
        LinkEntry data ->
            LinkEntry { data | count = Just n }

        GroupEntry data ->
            GroupEntry { data | count = Just n }

        other ->
            other


{-| Any badge after the label of a link or a group, for example
`Badge.view [ Badge.tone Warning ] "New"`; any other entry is left unchanged. The
badge is hidden in the collapsed menu.
-}
withBadge : Html msg -> Entry key msg -> Entry key msg
withBadge badge entry =
    case entry of
        LinkEntry data ->
            LinkEntry { data | badge = Just badge }

        GroupEntry data ->
            GroupEntry { data | badge = Just badge }

        other ->
            other


{-| Makes a link visible but not usable, for a page the user lacks access to or a
feature that is not ready. It is drawn muted, marked `aria-disabled`, and skipped
by Tab and the arrow keys. Only links can be disabled: a group, a section or a
rule is left unchanged.
-}
disabledItem : Entry key msg -> Entry key msg
disabledItem entry =
    case entry of
        LinkEntry data ->
            LinkEntry { data | disabled = True }

        other ->
            other



-- ATTRIBUTES


{-| A setting of the menu. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones. The `msg` is your message type,
used by `onSelect` and by the badges in the entries.
-}
type Attribute key msg
    = Attribute (Config key msg -> Config key msg)


type alias Config key msg =
    { entries : List (Entry key msg)
    , current : Maybe key
    , collapsed : Bool
    , ariaLabel : Maybe String
    , onSelect : Maybe (key -> msg)
    , locale : Locale
    }


configure : List (Attribute key msg) -> Config key msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { entries = []
        , current = Nothing
        , collapsed = False
        , ariaLabel = Nothing
        , onSelect = Nothing
        , locale = Locale.default
        }
        attributes


{-| The menu: sections, links and groups, from top to bottom. Without entries the
menu is empty.
-}
entries : List (Entry key msg) -> Attribute key msg
entries value =
    Attribute (\config -> { config | entries = value })


{-| The key of the link that is the current page. That link gets
`aria-current="page"` and the current look, and a closed group that contains it
is marked too. By default no entry is current.
-}
current : key -> Attribute key msg
current value =
    Attribute (\config -> { config | current = Just value })


{-| Shows icons only: the labels stay in the page for screen readers and are the
tooltips of the links, counts become small dots, badges are hidden and a group
opens as a flyout. Default
`False`. With [Klar.AppShell](Klar-AppShell)'s state the shell sets it; a hand-wired
shell passes the same flag to `AppShell.sidebarCollapsed`.
-}
collapsed : Bool -> Attribute key msg
collapsed value =
    Attribute (\config -> { config | collapsed = value })


{-| The accessible name of the `nav` landmark. Default "Main menu" (in the language
of `settings`).
-}
ariaLabel : String -> Attribute key msg
ariaLabel value =
    Attribute (\config -> { config | ariaLabel = Just value })


{-| Also tells the application which link was used, by calling the function with
the `key` of the entry. It reacts to an ordinary click or a keyboard activation,
not to a click with Ctrl, Cmd, Shift or Alt or with another mouse button (the
browser handles those itself, for example by opening a new tab). The link still
navigates, so this is only useful when the application does not read the route to
decide what is current.

    SideNav.onSelect PageSelected

-}
onSelect : (key -> msg) -> Attribute key msg
onSelect toMsg =
    Attribute (\config -> { config | onSelect = Just toMsg })


{-| The settings of the application (`Klar.Settings`), which give the language of the built-in text, which is the default name of the `nav`
landmark, and of the numbers of `withCount`. English by default.
-}
settings : Settings -> Attribute key msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- STATE


{-| The state of a menu: which groups are open. Make one with `init`, keep it in
your model, and give it to `view`.
-}
type State key
    = State
        { id : String
        , expanded : List String
        , revealed : Maybe String
        }


{-| A menu with every group closed. The id must be unique on the page: it becomes
the DOM id of the `nav` element and the prefix of the ids of the links.

    SideNav.init "main-nav"

-}
init : String -> State key
init id =
    State { id = id, expanded = [], revealed = Nothing }


{-| Whether the group with this key is open in the state.
-}
isExpanded : Ids key -> key -> State key -> Bool
isExpanded k key (State state) =
    List.member (textOf k key) state.expanded


{-| Opens the group with this key. Does nothing when it is already open.
-}
expandGroup : Ids key -> key -> State key -> State key
expandGroup k value state =
    expandText (textOf k value) state


expandText : String -> State key -> State key
expandText key (State state) =
    if List.member key state.expanded then
        State state

    else
        State { state | expanded = key :: state.expanded }


{-| Closes the group with this key. Does nothing when it is already closed.
-}
collapseGroup : Ids key -> key -> State key -> State key
collapseGroup k value state =
    collapseText (textOf k value) state


collapseText : String -> State key -> State key
collapseText key (State state) =
    State { state | expanded = List.filter (\other -> other /= key) state.expanded }


{-| Opens every group that contains the entry with this key, groups inside groups
included, so that the entry is visible; other open groups stay open. Pass the
same entries you give to `entries`, and call it when the application starts and
when the route changes from somewhere else. The state also remembers this entry as
the current one, for `focusCurrent`.

    SideNav.reveal "reports-monthly" menu model.sideNav

-}
reveal : key -> List (Entry key msg) -> State key -> State key
reveal key menu state =
    List.foldl expandText (remember key menu state) (ancestors key menu)


remember : key -> List (Entry key msg) -> State key -> State key
remember key menu (State state) =
    State { state | revealed = linkText key menu }


linkText : key -> List (Entry key msg) -> Maybe String
linkText target menu =
    menu
        |> List.filterMap
            (\entry ->
                case entry of
                    LinkEntry data ->
                        if data.value == target then
                            Just data.key

                        else
                            Nothing

                    GroupEntry data ->
                        linkText target data.children

                    SectionEntry _ children ->
                        linkText target children

                    RuleEntry ->
                        Nothing
            )
        |> List.head


ancestors : key -> List (Entry key msg) -> List String
ancestors target menu =
    List.concatMap
        (\entry ->
            case entry of
                GroupEntry data ->
                    if containsKey target data.children then
                        data.key :: ancestors target data.children

                    else
                        []

                SectionEntry _ children ->
                    ancestors target children

                _ ->
                    []
        )
        menu


containsKey : key -> List (Entry key msg) -> Bool
containsKey target menu =
    List.any
        (\entry ->
            case entry of
                LinkEntry data ->
                    data.value == target

                GroupEntry data ->
                    containsKey target data.children

                SectionEntry _ children ->
                    containsKey target children

                RuleEntry ->
                    False
        )
        menu


{-| Moves keyboard focus to the link with this key: the current page, when the
sidebar opens as a drawer. Does nothing if that link is not in the page (inside a
closed group, say). The message is sent when it is done, whether the link was
found or not, so use one that changes nothing.

    SideNav.focusLink Ids.string "orders" model.sideNav NoOp

-}
focusLink : Ids key -> key -> State key -> msg -> Cmd msg
focusLink k key (State state) done =
    Internal.focus (linkId state.id (textOf k key)) done


{-| Moves keyboard focus to the link that `reveal` was last called with, the current
page, without needing its key: `AppShell` uses it when the sidebar drawer opens.
Does nothing before `reveal`, or when the link is not on the page. The message is sent
when it is done.
-}
focusCurrent : State key -> msg -> Cmd msg
focusCurrent (State state) done =
    case state.revealed of
        Just text ->
            Internal.focus (linkId state.id text) done

        Nothing ->
            Cmd.none


{-| The messages of a menu: a group was clicked, an arrow key or Escape was pressed. Wrap it
in a constructor of your own message type, pass that constructor to `view`, and
hand the messages you get back to `update`.
-}
type Msg
    = ToggleGroup String
    | CloseFlyout String
    | LeaveFlyout String
    | Focus String
    | Noop


{-| Opens and closes groups and moves keyboard focus between the entries. The
`Cmd` does the focus move, so map it with your message constructor.
-}
update : Msg -> State key -> ( State key, Cmd Msg )
update msg ((State state) as currentState) =
    case msg of
        ToggleGroup key ->
            if List.member key state.expanded then
                ( collapseText key currentState, Cmd.none )

            else
                ( expandText key currentState, Cmd.none )

        -- Escape in the open flyout of the icon rail: it closes, and focus goes back
        -- to the group's button (it was in the flyout, which goes away).
        CloseFlyout key ->
            ( collapseText key currentState, Internal.focus (groupId state.id key) Noop )

        -- Focus left the group of the icon rail and its flyout went away with it: the
        -- group closes, so that its button no longer says aria-expanded="true".
        LeaveFlyout key ->
            ( collapseText key currentState, Cmd.none )

        Focus domId ->
            ( State state, Internal.focus domId Noop )

        Noop ->
            ( State state, Cmd.none )


linkId : String -> String -> String
linkId id key =
    id ++ "-link-" ++ Internal.sanitizeId key


groupId : String -> String -> String
groupId id key =
    id ++ "-group-" ++ Internal.sanitizeId key


childrenId : String -> String -> String
childrenId id key =
    id ++ "-children-" ++ Internal.sanitizeId key



-- VIEW


type alias Context key msg =
    { toMsg : Msg -> msg
    , config : Config key msg
    , id : String
    , expanded : List String
    , order : Order

    -- the DOM id of the button of the group around these entries
    , parent : Maybe String
    }


{-| The entries the arrow keys reach, in visual order, with each one's neighbours worked
out once for the whole menu.
-}
type alias Order =
    { neighbours : Dict String { previous : Maybe String, next : Maybe String }
    , first : Maybe String
    , last : Maybe String
    }


orderOf : List String -> Order
orderOf ids =
    let
        previousIds =
            Nothing :: List.map Just ids

        nextIds =
            List.map Just (List.drop 1 ids) ++ [ Nothing ]
    in
    { neighbours =
        List.map3 (\domId previous next -> ( domId, { previous = previous, next = next } )) ids previousIds nextIds
            |> Dict.fromList
    , first = List.head ids
    , last = List.head (List.reverse ids)
    }


{-| The menu, as a `nav` landmark. The first argument wraps the menu's `Msg` in
your own message type. Put the result in `AppShell.sidebar` or in any column of
your own.
-}
view : (Msg -> msg) -> List (Attribute key msg) -> State key -> Html msg
view toMsg attributes (State state) =
    let
        config =
            configure attributes

        context =
            { toMsg = toMsg
            , config = config
            , id = state.id
            , expanded = state.expanded
            , order = orderOf (focusableIds state.id state.expanded config.entries)
            , parent = Nothing
            }
    in
    Html.nav
        [ Internal.cls
            [ "klar-side-nav"
            , if config.collapsed then
                "klar-side-nav--collapsed"

              else
                ""
            ]
        , Attr.id state.id
        , Attr.attribute "aria-label"
            (Maybe.withDefault (Locale.pick config.locale { nb = "Hovedmeny", en = "Main menu" }) config.ariaLabel)
        ]
        [ viewList context 0 "" config.entries ]


{-| The DOM ids of everything the arrow keys can reach, in visual order: the children of
an open group come right after it. The order does not depend on `collapsed`: the sidebar
of an `AppShell` is collapsed only while the shell is wide, and its drawer shows the
full menu with the same flag.
-}
focusableIds : String -> List String -> List (Entry key msg) -> List String
focusableIds id expanded menu =
    List.concatMap
        (\entry ->
            case entry of
                LinkEntry data ->
                    if data.disabled then
                        []

                    else
                        [ linkId id data.key ]

                GroupEntry data ->
                    groupId id data.key
                        :: (if List.member data.key expanded then
                                focusableIds id expanded data.children

                            else
                                []
                           )

                SectionEntry _ children ->
                    focusableIds id expanded children

                RuleEntry ->
                    []
        )
        menu


{-| `path` is the place of the entries in the menu: "" for the top level, "2" for
the children of the third entry, "2-0" for those of its first child, and so on.
-}
viewList : Context key msg -> Int -> String -> List (Entry key msg) -> Html msg
viewList context depth path menu =
    Html.ul [ Internal.cls [ "klar-side-nav__list" ] ]
        (viewEntries context depth path menu)


viewEntries : Context key msg -> Int -> String -> List (Entry key msg) -> List (Html msg)
viewEntries context depth path menu =
    List.indexedMap (\index entry -> viewEntry context depth (childPath path index) entry) menu


childPath : String -> Int -> String
childPath path index =
    if path == "" then
        String.fromInt index

    else
        path ++ "-" ++ String.fromInt index


{-| `path` is the place of this entry in the menu (see `viewList`). It makes the
ids that are not made from a key unique, also for two sections with the same
caption.
-}
viewEntry : Context key msg -> Int -> String -> Entry key msg -> Html msg
viewEntry context depth path entry =
    case entry of
        LinkEntry data ->
            viewLink context depth data

        GroupEntry data ->
            viewGroup context depth path data

        SectionEntry heading children ->
            let
                headingId =
                    context.id ++ "-section-" ++ path
            in
            Html.li [ Internal.cls [ "klar-side-nav__section" ] ]
                [ Internal.viewIf (heading /= "")
                    (Html.h2 [ Internal.cls [ "klar-side-nav__heading" ], Attr.id headingId ] [ Html.text heading ])
                , Html.ul
                    [ Internal.cls [ "klar-side-nav__list" ]
                    , Internal.attrIf (heading /= "") (Attr.attribute "aria-labelledby" headingId)
                    ]
                    (viewEntries context depth path children)
                ]

        RuleEntry ->
            Html.li [ Internal.cls [ "klar-side-nav__rule" ], Attr.attribute "role" "separator" ] []


depthStyle : Int -> Html.Attribute msg
depthStyle depth =
    Internal.styleVars [ ( "--klar-depth", String.fromInt depth ) ]


viewLink : Context key msg -> Int -> LinkData key msg -> Html msg
viewLink context depth data =
    let
        isCurrent =
            Just data.value == context.config.current

        domId =
            linkId context.id data.key

        classes =
            [ "klar-side-nav__link"
            , if depth == 0 then
                "klar-side-nav__link--root"

              else
                "klar-side-nav__link--nested"
            , if isCurrent then
                "klar-side-nav__link--current"

              else
                ""
            , if data.disabled then
                "klar-side-nav__link--disabled"

              else
                ""
            ]

        content =
            [ Internal.viewMaybe (\icon -> Html.span [ Internal.cls [ "klar-side-nav__icon" ] ] [ Icon.view icon ]) data.icon
            , Html.span [ Internal.cls [ "klar-side-nav__label" ] ] [ Html.text data.label ]
            , viewAside context.config.locale data.count data.badge
            ]
    in
    Html.li [ Internal.cls [ "klar-side-nav__item" ] ]
        [ if data.disabled then
            Html.span
                ([ Internal.cls classes
                 , Attr.attribute "role" "link"
                 , Attr.attribute "aria-disabled" "true"
                 , depthStyle depth
                 ]
                    ++ railTip context depth data.label
                )
                content

          else
            Html.a
                ([ Internal.cls classes
                 , Attr.href data.href
                 , Attr.id domId
                 , Internal.attrIf isCurrent (Attr.attribute "aria-current" "page")
                 , Internal.attrMaybe (\toMsg -> onPlainClick (toMsg data.value)) context.config.onSelect
                 , arrowKeys context domId []
                 , depthStyle depth
                 ]
                    ++ railTip context depth data.label
                )
                content
        ]


{-| The tooltip of a link or a closed group in the icon rail: its label is hidden there
(it stays in the page as the accessible name), so the tip shows it on hover and on
keyboard focus, which a `title` does not. A link in a flyout shows its label and gets no
tip, and the stylesheet hides the tip in the drawer of a narrow `AppShell`, where the
labels show, and on a hovered group, whose flyout preview has the label as its title.
-}
railTip : Context key msg -> Int -> String -> List (Html.Attribute msg)
railTip context depth label =
    if context.config.collapsed && depth == 0 then
        Tooltip.attrs [] label

    else
        []


viewAside : Locale -> Maybe Int -> Maybe (Html msg) -> Html msg
viewAside locale_ count badge =
    case ( count, badge ) of
        ( Nothing, Nothing ) ->
            Html.text ""

        _ ->
            Html.span [ Internal.cls [ "klar-side-nav__aside" ] ]
                [ Internal.viewMaybe
                    (\n ->
                        Html.span
                            [ Internal.cls [ "klar-side-nav__count", "klar-tabular" ]
                            , Attr.title (Format.int locale_ n)
                            ]
                            (if n > 99 then
                                -- "99+" is for the eye; a screen reader reads the whole number
                                [ Html.span [ Attr.attribute "aria-hidden" "true" ] [ Html.text "99+" ]
                                , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (Format.int locale_ n) ]
                                ]

                             else
                                [ Html.text (Format.int locale_ n) ]
                            )
                    )
                    count
                , Internal.viewMaybe (\html -> Html.span [ Internal.cls [ "klar-side-nav__badge" ] ] [ html ]) badge
                ]


viewGroup : Context key msg -> Int -> String -> GroupData key msg -> Html msg
viewGroup context depth path data =
    let
        isOpen =
            List.member data.key context.expanded

        domId =
            groupId context.id data.key

        listId =
            childrenId context.id data.key

        holdsCurrent =
            context.config.current |> Maybe.map (\target -> containsKey target data.children) |> Maybe.withDefault False

        -- A collapsed menu keeps the children in the page: they become the flyout.
        showChildren =
            isOpen || context.config.collapsed

        -- The children of an open group are in the order of the whole menu. In the
        -- flyout of a closed group the arrow keys move between its children.
        childContext =
            if context.config.collapsed && not isOpen then
                { context | order = orderOf (focusableIds context.id context.expanded data.children), parent = Just domId }

            else
                { context | parent = Just domId }

        firstChild =
            focusableIds context.id context.expanded data.children |> List.head

        -- Right opens a closed group, or goes to its first child; Left closes an
        -- open group, or goes to the group around it. (In the icon rail Escape also
        -- closes an open group: see the keydown of the `li`.)
        sideways =
            if isOpen then
                List.filterMap identity
                    [ firstChild |> Maybe.map (\target -> ( "ArrowRight", context.toMsg (Focus target) ))
                    , Just ( "ArrowLeft", context.toMsg (ToggleGroup data.key) )
                    ]

            else
                ( "ArrowRight", context.toMsg (ToggleGroup data.key) )
                    :: (context.parent |> Maybe.map (\target -> [ ( "ArrowLeft", context.toMsg (Focus target) ) ]) |> Maybe.withDefault [])
    in
    Html.li
        [ Internal.cls
            [ "klar-side-nav__item"
            , "klar-side-nav__group"
            , "klar-focus-end"
            , "klar-anchor"
            , "klar-anchor--block"
            , if isOpen then
                "klar-side-nav__group--open"

              else
                ""
            , if holdsCurrent then
                "klar-side-nav__group--active"

              else
                ""
            ]

        -- In the icon rail an open group's flyout shows while focus is in the group
        -- (the stylesheet), so Escape on its button or in its flyout closes it. The
        -- collapsed flag stays set in the drawer of a narrow AppShell, where the group
        -- opens in place: there the Escape is left to the drawer (see flyoutOnly).
        , Internal.attrIf (context.config.collapsed && isOpen)
            (Event.preventDefaultOn "keydown"
                (Escape.unused (context.toMsg (CloseFlyout data.key))
                    |> flyoutOnly
                    |> Decode.map (\msg -> ( msg, True ))
                )
            )

        -- Focus that leaves the group hides its flyout (the stylesheet), so the group
        -- closes with it and aria-expanded says what is shown.
        , Internal.attrIf (context.config.collapsed && isOpen)
            (Event.onFocusOut (leftFlyout domId listId (context.toMsg (LeaveFlyout data.key))))

        -- The same when the focus went to the toolbar of the browser or into an iframe.
        , Internal.attrIf (context.config.collapsed && isOpen)
            (Event.onFocusEnd (leftFlyout domId listId (context.toMsg (LeaveFlyout data.key))))

        -- The mouse that leaves the group hides its flyout too, unless focus is in it.
        -- Without this a group opened by a click that does not focus (Safari), or one
        -- that focus left while the mouse still hovered it, would keep aria-expanded
        -- "true" over a hidden flyout.
        , Internal.attrIf (context.config.collapsed && isOpen)
            (Event.on "pointerleave" (mouseLeft domId listId (context.toMsg (LeaveFlyout data.key)) |> flyoutOnly))
        ]
        [ Html.button
            ([ Internal.cls
                [ "klar-side-nav__link"
                , "klar-side-nav__link--group"
                , if depth == 0 then
                    "klar-side-nav__link--root"

                  else
                    "klar-side-nav__link--nested"
                ]
             , Attr.id domId
             , Attr.type_ "button"
             , Attr.attribute "aria-expanded"
                (if isOpen then
                    "true"

                 else
                    "false"
                )
             , Internal.attrIf showChildren (Attr.attribute "aria-controls" listId)
             , Events.onClick (context.toMsg (ToggleGroup data.key))
             , arrowKeys context domId sideways
             , depthStyle depth
             ]
                -- A closed group of the rail shows its label as a tip on hover and on
                -- keyboard focus, as a link does; an open one has its flyout's title.
                ++ (if isOpen then
                        []

                    else
                        railTip context depth data.label
                   )
            )
            [ Internal.viewMaybe (\icon -> Html.span [ Internal.cls [ "klar-side-nav__icon" ] ] [ Icon.view icon ]) data.icon
            , Html.span [ Internal.cls [ "klar-side-nav__label" ] ] [ Html.text data.label ]
            , viewAside context.config.locale data.count data.badge
            , Html.span [ Internal.cls [ "klar-side-nav__chevron" ] ] [ Icon.sized Icon.Small Icon.chevronRight ]
            ]
        , if showChildren then
            Html.ul
                [ Internal.cls [ "klar-side-nav__children", "klar-side-nav__list" ]
                , Attr.id listId
                , depthStyle (depth + 1)
                ]
                (Html.li [ Internal.cls [ "klar-side-nav__flyout-title" ], Attr.attribute "aria-hidden" "true" ] [ Html.text data.label ]
                    :: viewEntries childContext (depth + 1) path data.children
                )

          else
            Html.text ""
        ]


{-| Keeps a message of the group's `li` only while its children are a flyout, out of
the flow of the page. Elm cannot tell the icon rail from the drawer of a narrow
`AppShell`: both have the collapsed flag, and only a container query makes the
difference. The layout can: a flyout (absolute, or fixed with anchor positioning)
adds nothing to the height of the `li`, which is then the height of its button,
while children in place make the `li` taller. An event without the layout (a test)
counts as the rail.
-}
flyoutOnly : Decode.Decoder msg -> Decode.Decoder msg
flyoutOnly decoder =
    Decode.oneOf
        [ Decode.map2 (\itemHeight buttonHeight -> itemHeight <= buttonHeight)
            (Decode.at [ "currentTarget", "offsetHeight" ] Decode.float)
            (Decode.at [ "currentTarget", "firstElementChild", "offsetHeight" ] Decode.float)
        , Decode.succeed True
        ]
        |> Decode.andThen
            (\isFlyout ->
                if isFlyout then
                    decoder

                else
                    Decode.fail "the children are in place (the drawer of a narrow AppShell)"
            )


{-| Focus left an open group of the icon rail, and its flyout went away with it.
Succeeds only when

  - the element that gets the focus (`relatedTarget`) is neither the group's button
    nor inside its flyout (`listId`): a move from the button into the flyout stays;
  - the flyout is hidden now (`offsetHeight` 0). In the drawer of a narrow
    `AppShell` the children are in place and stay shown, on a touch screen an open
    flyout stays shown without the focus, and under the mouse the hover shows it:
    in all of these the group stays open, because what is shown is open;
  - the window has not just lost the focus: then the element keeps it
    (`document.activeElement` is the element that loses it, with an id), and it
    comes back to the same place, so the flyout must still be there.

An event without the layout (a test without `currentTarget`) does nothing.

-}
leftFlyout : String -> String -> msg -> Decode.Decoder msg
leftFlyout buttonId listId msg =
    let
        stays =
            Decode.oneOf
                [ Decode.field "relatedTarget"
                    (Decode.oneOf
                        [ Decode.null False
                        , Decode.field "id" Decode.string
                            |> Decode.andThen
                                (\id ->
                                    if id == buttonId then
                                        Decode.succeed True

                                    else
                                        Decode.fail "not the button"
                                )
                        , Focus.isInside listId
                        ]
                    )
                , Decode.succeed False
                ]

        hidden =
            Decode.oneOf
                [ Decode.at [ "currentTarget", "lastElementChild", "offsetHeight" ] Decode.float |> Decode.map (\height -> height <= 0)
                , Decode.succeed False
                ]

        windowBlurred =
            Decode.oneOf
                [ Decode.map2 (\target active -> target /= "" && target == active)
                    (Decode.at [ "target", "id" ] Decode.string)
                    (Decode.at [ "currentTarget", "ownerDocument", "activeElement", "id" ] Decode.string)
                , Decode.succeed False
                ]
    in
    Decode.map3 (\staysInside isHidden blurred -> not staysInside && isHidden && not blurred) stays hidden windowBlurred
        |> Decode.andThen
            (\leaves ->
                if leaves then
                    Decode.succeed msg

                else
                    Decode.fail "the group keeps its flyout"
            )


{-| The mouse left an open group of the icon rail while focus is not in it (on its
button or in its flyout): nothing shows the flyout any more, so the group closes.
Only a mouse (`pointerType`): a finger or a pen "leaves" when it is lifted, and on a
touch screen an open flyout stays until the group is tapped again. An event without
`pointerType` or without the document (a test that does not say) does nothing.
-}
mouseLeft : String -> String -> msg -> Decode.Decoder msg
mouseLeft buttonId listId msg =
    let
        focusInside =
            Decode.at [ "currentTarget", "ownerDocument", "activeElement" ]
                (Decode.oneOf
                    [ Decode.null False
                    , Decode.field "id" Decode.string
                        |> Decode.andThen
                            (\id ->
                                if id == buttonId then
                                    Decode.succeed True

                                else
                                    Decode.fail "not the button"
                            )
                    , Focus.isInside listId
                    ]
                )
    in
    Decode.map2 (\pointer inside -> pointer == "mouse" && not inside)
        (Decode.field "pointerType" Decode.string)
        focusInside
        |> Decode.andThen
            (\leaves ->
                if leaves then
                    Decode.succeed msg

                else
                    Decode.fail "the group keeps its flyout"
            )


{-| Up and Down to the previous and next entry, Home and End to the first and last, and
the `sideways` keys of a group. Left on a link goes to the group around it.
-}
arrowKeys : Context key msg -> String -> List ( String, msg ) -> Html.Attribute msg
arrowKeys context domId sideways =
    let
        place =
            Dict.get domId context.order.neighbours

        focus target =
            context.toMsg (Focus target)

        toParent =
            if List.isEmpty sideways then
                context.parent |> Maybe.map (\target -> ( "ArrowLeft", focus target ))

            else
                Nothing
    in
    Internal.onKeys
        (List.filterMap identity
            [ place |> Maybe.andThen .next |> Maybe.map (\target -> ( "ArrowDown", focus target ))
            , place |> Maybe.andThen .previous |> Maybe.map (\target -> ( "ArrowUp", focus target ))
            , context.order.first |> Maybe.map (\target -> ( "Home", focus target ))
            , context.order.last |> Maybe.map (\target -> ( "End", focus target ))
            , toParent
            ]
            ++ sideways
        )


{-| A click that is an ordinary left click: no Ctrl, Cmd, Shift or Alt (those open a
new tab or window) and no other mouse button.
-}
onPlainClick : msg -> Html.Attribute msg
onPlainClick msg =
    Event.on "click"
        (Decode.map5 (\ctrl meta shift alt button -> not ctrl && not meta && not shift && not alt && button == 0)
            (Decode.field "ctrlKey" Decode.bool)
            (Decode.field "metaKey" Decode.bool)
            (Decode.field "shiftKey" Decode.bool)
            (Decode.field "altKey" Decode.bool)
            (Decode.field "button" Decode.int)
            |> Decode.andThen
                (\plain ->
                    if plain then
                        Decode.succeed msg

                    else
                        Decode.fail "modified click"
                )
        )
