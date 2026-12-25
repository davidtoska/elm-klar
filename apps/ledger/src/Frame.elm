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

import Api
import Api.Shell as Shell exposing (Hit, Inbox, Note)
import Copy.Bills
import Copy.Frame as T
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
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
import Navigation
import Route exposing (Route)
import Ui
import Url


type alias Model =
    { palette : CommandPalette.State
    , help : ShortcutHelp.State
    , keys : Shortcut.State
    , popover : Popover.State
    , hits : Remote (List Hit)
    , recents : List Hit
    , inbox : Remote (List Note)
    , unread : Int
    , unreadOnly : Bool
    , paused : Bool
    , liveSeen : Int
    , counter : Int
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
    | GotHits String (Result Api.Failure (List Hit))
    | RetryHits
    | GotInbox (Result Api.Failure Inbox)
    | ReloadInbox
    | OpenNote Int
    | ReadNote Int
    | DismissNote Int
    | ReadAll (List Int)
    | UnreadOnly Bool
    | Marked (Result Api.Failure Int)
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


init : Model
init =
    { palette = CommandPalette.init "palette"
    , help = ShortcutHelp.init "shortcut-help"
    , keys = Shortcut.init
    , popover = Popover.init "bell"
    , hits = Remote.NotAsked
    , recents = []
    , inbox = Remote.NotAsked
    , unread = 0
    , unreadOnly = False
    , paused = False
    , liveSeen = 0
    , counter = 0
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


{-| The polling named a number of unread notifications. A change reloads the inbox when it was
ever opened, so the bell's list and its count agree.
-}
syncLive : Int -> Model -> ( Model, Cmd Msg )
syncLive unread model =
    if unread == model.liveSeen then
        ( model, Cmd.none )

    else if Remote.isLoaded model.inbox then
        loadInbox { model | unread = unread, liveSeen = unread }

    else
        ( { model | unread = unread, liveSeen = unread }, Cmd.none )


loadInbox : Model -> ( Model, Cmd Msg )
loadInbox model =
    ( { model | inbox = Remote.refresh model.inbox }
    , Ui.get "/api/notifications" Shell.inboxDecoder GotInbox
    )



-- UPDATE


update : Settings -> String -> Msg -> Model -> ( Model, Cmd Msg, Out )
update settings seed msg model =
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
            let
                ( inbox, effect ) =
                    Ui.settle model.inbox (Result.map .items result)
            in
            ( { model
                | inbox = inbox
                , unread = Result.map .unread result |> Result.withDefault model.unread
                , liveSeen = Result.map .unread result |> Result.withDefault model.liveSeen
              }
            , Cmd.none
            , ended effect
            )

        ReloadInbox ->
            let
                ( next, cmd ) =
                    loadInbox model
            in
            ( next, cmd, Stay )

        OpenNote id ->
            case List.filter (\note -> note.id == id) (Remote.withDefault [] model.inbox) |> List.head of
                Just note ->
                    let
                        ( read, cmd ) =
                            mark seed "read" note.id (markLocal note.id model)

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
            let
                ( next, cmd ) =
                    mark seed "read" id (markLocal id model)
            in
            ( next, cmd, Stay )

        DismissNote id ->
            let
                gone =
                    markLocal id model

                ( next, cmd ) =
                    mark seed "dismiss" id { gone | inbox = Remote.map (List.filter (\note -> note.id /= id)) gone.inbox }
            in
            ( next, cmd, Stay )

        ReadAll ids ->
            let
                counter =
                    model.counter + 1
            in
            ( { model
                | counter = counter
                , unread = 0
                , liveSeen = 0
                , inbox = Remote.map (List.map (\note -> { note | unread = False })) model.inbox
              }
            , if List.isEmpty ids then
                Cmd.none

              else
                post seed counter "/api/notifications/read-all"
            , Stay
            )

        UnreadOnly only ->
            ( { model | unreadOnly = only }, Cmd.none, Stay )

        Marked (Ok unread) ->
            ( { model | unread = unread, liveSeen = unread }, Cmd.none, Stay )

        Marked (Err failure) ->
            ( model, Cmd.none, ended (Ui.unauthorized failure) )

        TogglePause ->
            ( { model | paused = not model.paused }, Cmd.none, PauseLive (not model.paused) )

        FocusSearch id ->
            ( model, Klar.focus id Ignored, Stay )

        Ignored ->
            ( model, Cmd.none, Stay )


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


{-| One of the person's own notifications changes state on the server. The row changes on the
screen first, and the count the server answers replaces the guess.
-}
mark : String -> String -> Int -> Model -> ( Model, Cmd Msg )
mark seed action id model =
    let
        counter =
            model.counter + 1
    in
    ( { model | counter = counter }, post seed counter ("/api/notifications/" ++ String.fromInt id ++ "/" ++ action) )


post : String -> Int -> String -> Cmd Msg
post seed counter path =
    Api.request
        { method = "POST"
        , path = path
        , key = "ledger-" ++ seed ++ "-note-" ++ String.fromInt counter
        , body = Just (Encode.object [])
        , decoder = Decode.field "unread" Decode.int
        , toMsg = Marked
        }


markLocal : Int -> Model -> Model
markLocal id model =
    let
        wasUnread =
            Remote.withDefault [] model.inbox |> List.any (\note -> note.id == id && note.unread)
    in
    { model
        | inbox =
            Remote.map
                (List.map
                    (\note ->
                        if note.id == id then
                            { note | unread = False }

                        else
                            note
                    )
                )
                model.inbox
        , unread =
            if wasUnread then
                max 0 (model.unread - 1)

            else
                model.unread
    }


{-| The screen a notification is about.
-}
noteRoute : Note -> Route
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
        model.unread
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
            [ center settings locale "bell-inbox" model
            , Button.view [ Button.secondary, Button.small, Button.id "bell-show-all", Button.onClick ShowAll, Button.settings settings ] (T.openAll locale)
            ]
        )


center : Settings -> Locale -> String -> Model -> Html Msg
center settings locale id model =
    Notifications.view
        [ Notifications.id id
        , Notifications.unreadOnly model.unreadOnly UnreadOnly
        , Notifications.unreadCount model.unread
        , Notifications.onOpen OpenNote
        , Notifications.onRead ReadNote
        , Notifications.onDismiss DismissNote
        , Notifications.onReadAll ReadAll
        , Notifications.onRetry ReloadInbox
        , Notifications.settings settings
        ]
        { label = T.bellLabel locale
        , ids = Ids.int
        , items = Remote.map (List.map (toNotification locale)) model.inbox
        }


toNotification : Locale -> Note -> Notifications.Notification Int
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
        , center settings locale "inbox-page" model
        ]
