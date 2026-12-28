module Frame exposing
    ( Model
    , Msg(..)
    , Out(..)
    , actions
    , enter
    , init
    , overlays
    , shortcuts
    , syncLive
    , update
    , viewNotifications
    , withKeys
    )

{-| The frame around every screen (plan S24, section 7): the command palette, the shortcut help
and the `g` sequences, the bell with the notification inbox, and the Live mark. `Main` keeps the
session and the address; what the frame wants of it comes back as an `Out`.
-}

import Api.Shell as Shell exposing (Hit)
import Copy.Bills
import Copy.Frame as T
import Html exposing (Html)
import Html.Attributes as Attr
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Icon.Business as Business
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.NotificationCenter as Notifications
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Ledger.Live as Live
import Navigation
import Route exposing (Route)
import Transport
import Ui
import Url


{-| `inboxAsked` counts the questions about the inbox that are on their way, and `inboxPassed` says that
an answer was passed over (see `answered`). `markFailed` is the latest mark or dismissal when it failed. `news` is what the last poll said, and `writes` holds the
`Idempotency-Key`s (`keys` is the keyboard's).
-}
type alias Model =
    { palette : CommandPalette.State
    , help : ShortcutHelp.State
    , keys : Shortcut.State
    , popover : Popover.State
    , hits : Remote (List Hit)
    , recents : List Hit
    , inbox : Remote KlarApi.Inbox
    , inboxAsked : Int
    , inboxPassed : Bool
    , markFailed : Maybe Remote.Problem
    , unreadOnly : Bool
    , paused : Bool
    , news : Live.News
    , writes : KlarApi.Keys
    }


type Msg
    = KeysMsg Shortcut.Msg
    | OpenPalette
    | OpenHelp String
    | PaletteMsg CommandPalette.Msg
    | HelpMsg ShortcutHelp.Msg
    | BellMsg Popover.Msg
    | Pick Hit
    | Navigate String
    | ShowAll
    | SwitchLanguage
    | ToggleDark
    | GotHits String (Result Remote.Problem (List Hit))
    | RetryHits
    | GotInbox (Result Remote.Problem KlarApi.Inbox)
    | InboxMarked (KlarApi.Reply KlarApi.Inbox)
    | ReloadInbox
    | OpenNote Int
    | ReadNote Int
    | DismissNote Int
    | ReadAll (List Int)
    | UnreadOnly Bool
    | TogglePause
    | FocusSearch String
    | Ignored


{-| What the frame asks of `Main`.
-}
type Out
    = Stay
    | Go String
    | Language String
    | Mode Theme.Mode
    | PauseLive Bool
    | EndSession


{-| The keys come from outside, so that a new session in the same visit goes on where the last one stopped
and never uses a key again.
-}
init : KlarApi.Keys -> Model
init writes =
    { palette = CommandPalette.init "palette"
    , help = ShortcutHelp.init "shortcut-help"
    , keys = Shortcut.init
    , popover = Popover.init "bell"
    , hits = Remote.NotAsked
    , recents = []
    , inbox = Remote.NotAsked
    , inboxAsked = 0
    , inboxPassed = False
    , markFailed = Nothing
    , unreadOnly = False
    , paused = False
    , news = { unread = 0, newest = 0, answer = 0 }
    , writes = writes
    }


withKeys : Shortcut.State -> Model -> Model
withKeys keys model =
    { model | keys = keys }


{-| The page was entered: the notifications page loads its list.
-}
enter : Route -> Model -> ( Model, Cmd Msg )
enter route model =
    if route == Route.Notifications then
        loadInbox model

    else
        ( model, Cmd.none )


{-| The polling said how many notifications are unread and which is the newest. An inbox that shows
anything else is asked for again, once per answer of the polling, so one that could not be read or came
from an older answer is right again at the next. One that was never opened is left alone.
-}
syncLive : Live.News -> Model -> ( Model, Cmd Msg )
syncLive news model =
    let
        next =
            { model | news = news }
    in
    case Remote.toMaybe model.inbox of
        Just shown ->
            if news.answer /= model.news.answer && model.inboxAsked == 0 && ( news.unread, news.newest ) /= ( shown.unread, newestIn shown ) then
                loadInbox next

            else
                ( next, Cmd.none )

        Nothing ->
            ( next, Cmd.none )


newestIn : KlarApi.Inbox -> Int
newestIn shown =
    List.head shown.items |> Maybe.map .id |> Maybe.withDefault 0


loadInbox : Model -> ( Model, Cmd Msg )
loadInbox model =
    ( { model | inbox = Remote.refresh model.inbox, inboxAsked = model.inboxAsked + 1 }
    , Transport.sendPlain KlarApi.inbox GotInbox
    )



-- UPDATE


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Out )
update settings msg model =
    case msg of
        KeysMsg _ ->
            ( model, Cmd.none, Stay )

        OpenPalette ->
            let
                ( palette, cmd ) =
                    CommandPalette.open "" model.palette
            in
            ( { model | palette = palette, hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd, Stay )

        OpenHelp opener ->
            let
                ( help, cmd ) =
                    ShortcutHelp.open opener model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd, Stay )

        HelpMsg inner ->
            let
                ( help, cmd ) =
                    ShortcutHelp.update inner model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd, Stay )

        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner model.palette

                text =
                    CommandPalette.query palette

                next =
                    { model | palette = palette }
            in
            if text == CommandPalette.query model.palette then
                ( next, Cmd.map PaletteMsg cmd, Stay )

            else if String.length text < 2 then
                ( { next | hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd, Stay )

            else
                ( { next | hits = Remote.Loading }, Cmd.batch [ Cmd.map PaletteMsg cmd, search text ], Stay )

        GotHits asked result ->
            if asked /= CommandPalette.query model.palette then
                ( model, Cmd.none, Stay )

            else
                let
                    ( hits, effect ) =
                        Ui.settle model.hits result
                in
                ( { model | hits = hits }, Cmd.none, ended effect )

        RetryHits ->
            ( { model | hits = Remote.Loading }, search (CommandPalette.query model.palette), Stay )

        Pick hit ->
            ( { model | recents = hit :: List.filter (\other -> other.kind /= hit.kind || other.id /= hit.id) model.recents |> List.take 5 }
            , Cmd.none
            , Go (Route.href (Shell.hitRoute hit))
            )

        Navigate url ->
            ( model, Cmd.none, Go url )

        ShowAll ->
            let
                ( popover, cmd ) =
                    Popover.close model.popover
            in
            ( { model | popover = popover }, Cmd.map BellMsg cmd, Go (Route.href Route.Notifications) )

        SwitchLanguage ->
            ( model
            , Cmd.none
            , Language
                (if Locale.toCode (Settings.locale settings) == "nb" then
                    "en"

                 else
                    "nb"
                )
            )

        ToggleDark ->
            ( model
            , Cmd.none
            , Mode
                (if Settings.mode settings == Theme.Dark then
                    Theme.Light

                 else
                    Theme.Dark
                )
            )

        BellMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner model.popover

                opened =
                    Popover.isOpen popover && not (Popover.isOpen model.popover)

                ( next, load ) =
                    if opened then
                        loadInbox { model | popover = popover }

                    else
                        ( { model | popover = popover }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map BellMsg cmd, load ], Stay )

        GotInbox result ->
            gotInbox result model

        InboxMarked reply ->
            let
                ( writes, result ) =
                    KlarApi.settle reply model.writes
            in
            gotMark result { model | writes = writes }

        ReloadInbox ->
            staying (loadInbox model)

        OpenNote id ->
            case List.filter (\note -> note.id == id) (notes model) |> List.head of
                Just note ->
                    let
                        ( read, cmd ) =
                            if note.unread then
                                markInbox settings (KlarApi.markRead [ id ]) model

                            else
                                ( model, Cmd.none )

                        ( popover, popoverCmd ) =
                            Popover.close read.popover
                    in
                    ( { read | popover = popover }
                    , Cmd.batch [ cmd, Cmd.map BellMsg popoverCmd ]
                    , Go (Route.href (noteRoute note))
                    )

                Nothing ->
                    ( model, Cmd.none, Stay )

        ReadNote id ->
            staying (markInbox settings (KlarApi.markRead [ id ]) model)

        DismissNote id ->
            staying (markInbox settings (KlarApi.dismiss [ id ]) model)

        ReadAll [] ->
            ( model, Cmd.none, Stay )

        ReadAll ids ->
            staying (markInbox settings (KlarApi.markRead ids) model)

        UnreadOnly only ->
            ( { model | unreadOnly = only }, Cmd.none, Stay )

        TogglePause ->
            ( { model | paused = not model.paused }, Cmd.none, PauseLive (not model.paused) )

        FocusSearch id ->
            ( model, Klar.focus id Ignored, Stay )

        Ignored ->
            ( model, Cmd.none, Stay )


staying : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Out )
staying ( model, cmd ) =
    ( model, cmd, Stay )


ended : Ui.Effect -> Out
ended effect =
    case effect of
        Ui.Unauthorized ->
            EndSession

        _ ->
            Stay


search : String -> Cmd Msg
search text =
    Ui.get ("/api/search?q=" ++ Url.percentEncode text) Shell.hitsDecoder (GotHits text)


{-| Marks some of the person's notifications as read, or dismisses them. The answer is the whole inbox.
-}
markInbox : Settings -> (KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply KlarApi.Inbox) )) -> Model -> ( Model, Cmd Msg )
markInbox settings mark model =
    let
        ( writes, request ) =
            mark model.writes
    in
    ( { model | writes = writes, inboxAsked = model.inboxAsked + 1, markFailed = Nothing }
    , Transport.send (Settings.locale settings) request InboxMarked
    )


gotInbox : Result Remote.Problem KlarApi.Inbox -> Model -> ( Model, Cmd Msg, Out )
gotInbox result =
    answered (outOf result)
        (\model ->
            { model
                | inbox = Remote.settle model.inbox result
                , markFailed =
                    case ( result, Maybe.map isLost model.markFailed ) of
                        ( Ok _, Just True ) ->
                            -- the inbox shows now what became of the mark
                            Nothing

                        _ ->
                            model.markFailed
            }
        )


{-| The answer to a mark never came, so it may have gone through.
-}
isLost : Remote.Problem -> Bool
isLost problem =
    List.member (Remote.kind problem) [ Remote.network, Remote.timeout ]


{-| A mark that failed is no failed read: the inbox stays as it was, and the bell says that nothing was
changed, or that it is not certain. A session that has ended is told by the sign-in page.
-}
gotMark : Result Remote.Problem KlarApi.Inbox -> Model -> ( Model, Cmd Msg, Out )
gotMark result model =
    case ( result, outOf result ) of
        ( Err problem, Stay ) ->
            answered Stay identity { model | markFailed = Just problem }

        ( Err _, out ) ->
            answered out identity model

        ( Ok _, _ ) ->
            gotInbox result model


outOf : Result Remote.Problem a -> Out
outOf result =
    case result of
        Ok _ ->
            Stay

        Err problem ->
            ended (Ui.unauthorized problem)


{-| Nothing says which of two answers the server gave last, and an older one would bring a dismissed
notification back. So an answer that comes while another is awaited is passed over, and the inbox is
asked for once more at the end.
-}
answered : Out -> (Model -> Model) -> Model -> ( Model, Cmd Msg, Out )
answered out change model =
    let
        with ( next, cmd ) =
            ( next, cmd, out )
    in
    if model.inboxAsked > 1 then
        with ( { model | inboxAsked = model.inboxAsked - 1, inboxPassed = True }, Cmd.none )

    else if model.inboxPassed && out == Stay then
        with (loadInbox { model | inboxAsked = 0, inboxPassed = False })

    else
        with ( change { model | inboxAsked = 0, inboxPassed = False }, Cmd.none )


{-| The number on the bell: the inbox's own, or the last poll's before the inbox has come.
-}
unread : Model -> Int
unread model =
    Remote.toMaybe model.inbox |> Maybe.map .unread |> Maybe.withDefault model.news.unread


notes : Model -> List KlarApi.Notification
notes model =
    Remote.toMaybe model.inbox |> Maybe.map .items |> Maybe.withDefault []


{-| The screen a notification is about.
-}
noteRoute : KlarApi.Notification -> Route
noteRoute note =
    case note.entity of
        "period" ->
            Route.PeriodDetail note.entityId

        "invoice" ->
            Route.InvoiceDetail note.entityId

        "bill" ->
            Route.BillDetail note.entityId

        "vat_return" ->
            Route.VatTerms

        "bank_import" ->
            Route.Bank

        "bank_transaction" ->
            Route.Bank

        _ ->
            Route.Notifications



-- SHORTCUTS


{-| The keys of the open page, `wrap`ped into the application's message. On a page with a grid
only the keys with `Mod` are listened to, because a focused cell is not a field and a printable
key would both fire a shortcut and start an edit; there the help opens from the top bar's button.
-}
shortcuts : (Msg -> msg) -> Settings -> Route -> List String -> List (Shortcut.Shortcut msg)
shortcuts wrap settings route permissions =
    let
        locale =
            Settings.locale settings

        navigation =
            T.navigationGroup locale

        modKeys =
            [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) navigation (T.openPalette locale) (wrap OpenPalette) |> Shortcut.inInputs
            , Shortcut.shortcut (Shortcut.mod (Shortcut.char '/')) navigation (T.shortcutHelp locale) (wrap (OpenHelp "")) |> Shortcut.inInputs
            ]

        go ( key, target ) =
            Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char key ]) navigation (T.goTo locale (Route.title locale target)) (wrap (Navigate (Route.href target)))

        listKeys =
            case listOf route of
                Just ( searchId, permission, new ) ->
                    (if Navigation.mayOpen permissions route && searchId /= "" then
                        [ Shortcut.shortcut (Shortcut.char '/') (T.actionsGroup locale) (T.shortcutFocusSearch locale) (wrap (FocusSearch searchId)) ]

                     else
                        []
                    )
                        ++ (if List.member permission permissions then
                                [ Shortcut.shortcut (Shortcut.char 'n') (T.actionsGroup locale) (T.shortcutNew locale) (wrap (Navigate (Route.href new))) ]

                            else
                                []
                           )

                Nothing ->
                    []
    in
    if route == Route.JournalNew then
        modKeys

    else
        modKeys
            ++ [ Shortcut.shortcut (Shortcut.char '?') navigation (T.shortcutHelp locale) (wrap (OpenHelp "")) ]
            ++ List.map go (List.filter (\( _, target ) -> Navigation.mayOpen permissions target) goKeys)
            ++ listKeys


goKeys : List ( Char, Route )
goKeys =
    [ ( 'd', Route.Dashboard )
    , ( 'a', Route.Accounts )
    , ( 'j', Route.Journal )
    , ( 'i', Route.Invoices )
    , ( 'c', Route.Customers )
    , ( 'b', Route.Bank )
    , ( 'r', Route.ProfitLoss )
    , ( 'p', Route.Periods )
    ]


{-| For a list screen: the id of its search field, the permission to add and the screen that adds.
-}
listOf : Route -> Maybe ( String, String, Route )
listOf route =
    case route of
        Route.Journal ->
            Just ( "journal-search", "journal.post", Route.JournalNew )

        Route.Customers ->
            Just ( "customers-search", "customer.manage", Route.CustomerNew )

        Route.Invoices ->
            Just ( "invoices-search", "invoice.draft", Route.InvoiceNew )

        Route.Accounts ->
            Just ( "", "account.manage", Route.AccountNew )

        _ ->
            Nothing



-- VIEW


overlays : Settings -> List String -> List (Shortcut.Shortcut a) -> Model -> List (Overlay Msg)
overlays settings permissions keys model =
    let
        locale =
            Settings.locale settings
    in
    [ CommandPalette.view PaletteMsg
        [ CommandPalette.sections (sections settings permissions model)
        , CommandPalette.recent (List.map (hitItem locale) model.recents)
        , CommandPalette.placeholder (T.palettePlaceholder locale)
        , CommandPalette.ariaLabel (T.paletteLabel locale)
        , CommandPalette.settings settings
        ]
        model.palette
    , ShortcutHelp.view HelpMsg [ ShortcutHelp.title (T.helpTitle locale), ShortcutHelp.settings settings ] keys model.help
    ]


sections : Settings -> List String -> Model -> List (CommandPalette.Section Msg)
sections settings permissions model =
    let
        locale =
            Settings.locale settings

        text =
            CommandPalette.query model.palette

        place target =
            CommandPalette.item (T.goTo locale (Route.title locale target)) (Navigate (Route.href target))
                |> CommandPalette.withIcon Icon.arrowRight

        withKey target item =
            case List.filter (\( _, other ) -> other == target) goKeys |> List.head of
                Just ( key, _ ) ->
                    CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char key ]) item

                Nothing ->
                    item

        allowed permission =
            List.member permission permissions

        action permission label target icon =
            if allowed permission then
                [ CommandPalette.item label (Navigate (Route.href target)) |> CommandPalette.withIcon icon ]

            else
                []
    in
    [ CommandPalette.section (T.navigationGroup locale)
        (Route.all
            |> List.filter (Navigation.mayOpen permissions)
            |> List.map (\target -> place target |> withKey target)
        )
    , CommandPalette.section (T.actionsGroup locale)
        (List.concat
            [ action "journal.post" (T.newEntry locale) Route.JournalNew Icon.plus
            , action "invoice.draft" (T.newInvoice locale) Route.InvoiceNew Icon.plus
            , action "customer.manage" (T.newCustomer locale) Route.CustomerNew Icon.plus
            , action "bank.import" (T.importStatement locale) (Route.BankImport Nothing) Icon.upload
            , action "bank.read" (T.reconcileBank locale) Route.Bank Business.landmark
            , if allowed "bill.approve" then
                [ CommandPalette.item (Copy.Bills.awaitingMe locale) (Navigate (Route.href Route.Bills ++ "?view=" ++ Url.percentEncode (Copy.Bills.awaitingMe locale)))
                    |> CommandPalette.withIcon Icon.check
                    |> CommandPalette.withKeywords [ "bill", "approve", "regning", "godkjenn" ]
                ]

              else
                []
            , action "bill.enter" (Copy.Bills.newBill locale) Route.BillNew Icon.plus
            , action "period.requestClose" (T.closeRequest locale) Route.Periods Icon.calendar
            , [ CommandPalette.item (T.switchLanguage locale) SwitchLanguage |> CommandPalette.withKeywords [ "language", "norsk", "english", "språk" ]
              , CommandPalette.item (T.darkToggle locale) ToggleDark |> CommandPalette.withKeywords [ "theme", "mørk", "dark", "light" ]
              ]
            ]
        )
    , CommandPalette.remote (T.paletteRecords locale) (Remote.map (List.map (hitItem locale)) model.hits)
        |> CommandPalette.onRetry RetryHits
        |> CommandPalette.withEmptyText (T.paletteRecordsEmpty locale)
    ]
        ++ (if String.length text >= 2 then
                [ CommandPalette.section (T.searchPage locale)
                    [ CommandPalette.item (T.searchPage locale ++ ": " ++ text) (Navigate (Route.href Route.Search ++ "?q=" ++ Url.percentEncode text))
                        |> CommandPalette.withIcon Icon.search
                    ]
                ]

            else
                []
           )


hitItem : Locale -> Hit -> CommandPalette.Item Msg
hitItem locale hit =
    CommandPalette.item hit.title (Pick hit)
        |> CommandPalette.withDescription (T.kindLabel locale hit.kind ++ " " ++ Locale.pick locale { nb = hit.subtitleNb, en = hit.subtitle })
        |> CommandPalette.withId (hit.kind ++ "-" ++ String.fromInt hit.id)
        |> CommandPalette.withIcon Icon.search


{-| The Live mark, the bell and the help button of the top bar.
-}
actions : Settings -> Model -> List (Html Msg)
actions settings model =
    let
        locale =
            Settings.locale settings
    in
    [ liveMark settings locale model.paused
    , bell settings locale model
    , Button.iconOnly [ Button.ghost, Button.id "help-button", Button.onClick (OpenHelp "help-button"), Button.settings settings ] Icon.help (T.helpButton locale)
    ]


liveMark : Settings -> Locale -> Bool -> Html Msg
liveMark settings locale paused =
    Button.view
        [ Button.ghost
        , Button.small
        , Button.id "live-mark"
        , Button.icon
            (if paused then
                Icon.pause

             else
                Icon.activity
            )
        , Button.onClick TogglePause
        , Button.htmlAttrs
            [ Attr.attribute "aria-pressed"
                (if paused then
                    "false"

                 else
                    "true"
                )
            , Attr.title (T.liveTitle locale paused)
            ]
        , Button.settings settings
        ]
        (if paused then
            T.livePaused locale

         else
            T.liveLabel locale
        )


{-| The count is drawn also at zero, so the button stays the same element and keeps its focus;
the indicator's hidden text is the button's description ("3 new", empty at zero).
-}
bell : Settings -> Locale -> Model -> Html Msg
bell settings locale model =
    Indicator.count [ Indicator.id "bell-unread", Indicator.settings settings ]
        (unread model)
        (Popover.view BellMsg
            [ Popover.icon Icon.bell
            , Popover.iconOnly
            , Popover.title (T.bellLabel locale)
            , Popover.closeButton
            , Popover.width 420
            , Popover.alignEnd
            , Popover.trigger [ Button.ghost, Button.id "bell-button", Button.htmlAttrs [ Attr.attribute "aria-describedby" "bell-unread" ] ]
            , Popover.settings settings
            ]
            model.popover
            (T.bellLabel locale)
            [ viewMarkFailed settings locale model
            , center settings locale "bell-inbox" model
            , Button.view [ Button.secondary, Button.small, Button.id "bell-show-all", Button.onClick ShowAll, Button.settings settings ] (T.openAll locale)
            ]
        )


{-| Above the notifications, until the next one is marked. When the answer was lost, only until the inbox has
been read again.
-}
viewMarkFailed : Settings -> Locale -> Model -> Html Msg
viewMarkFailed settings locale model =
    case model.markFailed of
        Just problem ->
            Alert.view
                [ Alert.tone Theme.Danger
                , Alert.title
                    (if isLost problem then
                        T.markUncertain locale

                     else
                        T.markFailed locale
                    )
                , Alert.settings settings
                ]
                (Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem))

        Nothing ->
            Html.text ""


center : Settings -> Locale -> String -> Model -> Html Msg
center settings locale id model =
    Notifications.view
        [ Notifications.id id
        , Notifications.unreadOnly model.unreadOnly UnreadOnly
        , Notifications.unreadCount (unread model)
        , Notifications.onOpen OpenNote
        , Notifications.onRead ReadNote
        , Notifications.onDismiss DismissNote
        , Notifications.onReadAll ReadAll
        , Notifications.onRetry ReloadInbox
        , Notifications.settings settings
        ]
        { label = T.bellLabel locale
        , ids = Ids.int
        , items = Remote.map (.items >> List.map (toNotification locale)) model.inbox
        }


toNotification : Locale -> KlarApi.Notification -> Notifications.Notification Int
toNotification locale note =
    Notifications.notification
        { id = note.id
        , title = T.noteTitle locale note.kind
        , body = T.noteBody locale note.kind note.params
        , at = note.at
        , unread = note.unread
        }


{-| The notifications page (screen 30): the same inbox as the bell, with room.
-}
viewNotifications : Settings -> Model -> Html Msg
viewNotifications settings model =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = T.bellLabel locale, subtitle = T.notificationsIntro locale, back = Nothing, actions = [], badges = [] }
        , viewMarkFailed settings locale model
        , center settings locale "inbox-page" model
        ]
