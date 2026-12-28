port module Main exposing (main)

import Api exposing (User)
import Api.Records
import App exposing (Model, Msg(..), authenticationFailure, commandEnv, currentActor, currentUser, customersDid, get, ordersDid, quotationsDid, scoped, settleReply, viewsEnv)
import Browser
import Browser.Navigation as Nav
import Command
import Copy.Failure
import Dict
import File.Select
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Theme as Theme
import Live
import Page.Customer
import Page.CustomerForm
import Page.Customers as Customers
import Page.Order
import Page.Orders as Orders
import Page.Quotation
import Page.Quotations as Quotations
import Page.Record
import Page.SignIn as SignIn
import Pages
import PagesUpdate
import Palette
import Preferences
import Route
import Screen exposing (Screen(..), isNoAccess, screenOf)
import Task
import Time
import Unsaved
import Url exposing (Url)
import View


{-| The one port besides printing (COMMON 1.14): the text `Settings.encodePreferences` wrote,
for `localStorage` under `harbor.preferences`, so the sign-in page is already in the person's
language and mode.
-}
port savePreferences : String -> Cmd msg


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = View.view
        , subscriptions = \model -> Sub.batch [ Time.every 5000 Tick, Sub.map LiveMsg (Live.subscriptions model.live), Shortcut.subscription ShortcutMsg (App.shortcuts model) model.shortcuts ]
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : D.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        ( signIn, signInCmd ) =
            SignIn.init
    in
    ( { key = key
      , nonce = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "seed"
      , route = Route.parse url
      , shell = AppShell.init { id = "harbor", key = key, url = url }
      , guard = LeaveGuard.initAt "leave-harbor" key Route.parse url
      , settings = Preferences.fromFlags flags
      , browserLocale = Preferences.browserLocale flags
      , session = Remote.Loading
      , previousActor = Nothing
      , signIn = signIn
      , userMenu = Menu.init "user-menu"
      , workspace = Remote.NotAsked
      , page = Remote.NotAsked
      , detail = Remote.NotAsked
      , table = Table.init "records"
      , command = Command.init
      , generation = 0
      , notice = Nothing
      , noticeFor = Nothing
      , uploading = False
      , customers = Customers.init
      , query = Route.query url
      , customer = Page.Customer.init
      , customerForm = Nothing
      , orders = Orders.init
      , order = Page.Order.init
      , quotation = Page.Quotation.init
      , quotations = Quotations.init
      , shortcuts = Shortcut.init
      , live = Live.init
      , pages = Pages.initPages
      , palette = Palette.init
      , wanted = Nothing
      , leaving = False
      , mark = { person = 0, signIns = 0, page = 0 }
      }
    , Cmd.batch [ Api.get "session" Api.userDecoder (SessionReply 0), Cmd.map SignInMsg signInCmd, Task.perform Tick Time.now ]
    )


liveEnv : Model -> { scope : String -> String, keySeed : String }
liveEnv model =
    { scope = scoped model, keySeed = model.nonce }


{-| What the poll and the bell ask of Main. The page is read again behind what is on screen: no
focus moves and an open dialog or form stays.
-}
liveDid : ( Live.Model, Cmd Live.Msg, Live.Out ) -> Model -> ( Model, Cmd Msg )
liveDid ( live, cmd, out ) model =
    let
        next =
            { model | live = live }

        mapped =
            Cmd.map LiveMsg cmd
    in
    if currentUser model == Nothing then
        ( model, Cmd.none )

    else
        case out of
            Live.Stay ->
                ( next, mapped )

            Live.Refresh ->
                if Remote.isRefreshing model.workspace || Remote.isLoading model.workspace || model.uploading then
                    ( next, mapped )

                else
                    refresh next |> Tuple.mapSecond (\more -> Cmd.batch [ mapped, more ])

            Live.Go kind id ->
                ( next, Cmd.batch [ mapped, Nav.pushUrl model.key (Route.href (App.recordRoute model kind id)) ] )

            Live.SignedOut failure ->
                ( authenticationFailure failure next, mapped )


refresh : Model -> ( Model, Cmd Msg )
refresh model =
    loadPage model |> PagesUpdate.discuss


loadPage : Model -> ( Model, Cmd Msg )
loadPage model =
    case currentUser model of
        Nothing ->
            ( model, Cmd.none )

        Just user ->
            if model.route.org /= user.actor.org then
                ( model, Nav.replaceUrl model.key (Route.href (Route.home user.actor.org)) )

            else
                let
                    generation =
                        model.generation + 1

                    base =
                        { model | generation = generation, workspace = Remote.refresh model.workspace }

                    workspaceCmd =
                        get model "workspace" Api.Records.workspaceDecoder (WorkspaceReply generation)
                in
                case ( screenOf user model.route, model.route.page ) of
                    ( ShowRecords, Route.Kind kind ) ->
                        ( { base | page = Remote.refresh model.page }, Cmd.batch [ workspaceCmd, get model (Api.tableUrl kind (Table.query model.table) ++ narrowed model.query) Api.Records.pageDecoder (PageReply generation) ] )

                    ( ShowCustomers, _ ) ->
                        Customers.enter (scoped model) model.query (PagesUpdate.again model.customers) |> customersDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

                    ( ShowRecords, Route.Item kind id ) ->
                        ( { base | detail = Remote.refresh model.detail }, Cmd.batch [ workspaceCmd, get model (kind ++ "/" ++ id) Api.Records.detailDecoder (DetailReply generation) ] )

                    ( ShowOrders, _ ) ->
                        Orders.enter (viewsEnv model) model.query (PagesUpdate.again model.orders) |> ordersDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

                    ( ShowOrder, Route.Item _ id ) ->
                        Page.Order.load (scoped model) id model.order |> Tuple.mapBoth (\order -> { base | order = order }) (\cmd -> Cmd.batch [ workspaceCmd, Cmd.map OrderMsg cmd ])

                    ( ShowQuotations, _ ) ->
                        Quotations.enter (viewsEnv model) model.query (PagesUpdate.again model.quotations) |> quotationsDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

                    ( ShowQuotation, Route.Item _ id ) ->
                        Page.Quotation.load (scoped model) id model.quotation |> Tuple.mapBoth (\quotation -> { base | quotation = quotation }) (\cmd -> Cmd.batch [ workspaceCmd, Cmd.map QuotationMsg cmd ])

                    ( ShowCustomer, Route.Item kind id ) ->
                        ( { base | detail = Remote.refresh model.detail }, Cmd.batch [ workspaceCmd, get model (kind ++ "/" ++ id) Api.Records.detailDecoder (DetailReply generation) ] )

                    ( ShowCustomerForm, page ) ->
                        -- The form is made once per visit of its address; the timer refreshes only the workspace.
                        case model.customerForm of
                            Nothing ->
                                Page.CustomerForm.init (scoped model)
                                    generation
                                    (if page == Route.Item "customers" "new" then
                                        ""

                                     else
                                        Route.record model.route
                                    )
                                    |> Tuple.mapBoth (\form -> { base | customerForm = Just form }) (\cmd -> Cmd.batch [ workspaceCmd, Cmd.map CustomerFormMsg cmd ])

                            Just _ ->
                                ( base, workspaceCmd )

                    ( screen, _ ) ->
                        PagesUpdate.refreshPages (Just screen) base workspaceCmd


{-| Every command is marked with the sign-in and the page it was sent in (`late`, `App.isOfPage`).
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            openWanted (step msg model)
    in
    ( next, Cmd.map (From next.mark) cmd )


{-| An answer to what was sent before the last sign-in. What the person before asked for is neither shown nor saved.
The same person keeps the page after a session that ended, so its answers still count; only a late "you are not signed
in" says nothing of the session that began since, and what waited for that answer is asked for again.
-}
late : App.Mark -> Msg -> Model -> ( Model, Cmd Msg )
late mark msg model =
    if (mark.person /= model.mark.person && App.isOfSession msg) || isSignOut msg then
        ( model, Cmd.none )

    else
        let
            ( next, cmd ) =
                step msg model
        in
        if currentUser model /= Nothing && currentUser next == Nothing then
            refresh { next | session = model.session, workspace = model.workspace, page = model.page, detail = model.detail }
                |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        else
            ( next, cmd )


isSignOut : Msg -> Bool
isSignOut msg =
    case msg of
        LoggedOut _ ->
            True

        _ ->
            False


step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    case msg of
        From mark inner ->
            if mark.page /= model.mark.page && App.isOfPage inner then
                ( model, Cmd.none )

            else if mark.person == model.mark.person && mark.signIns == model.mark.signIns then
                step inner model

            else
                late mark inner model

        ShellMsg inner ->
            let
                ( shell, cmd, changed ) =
                    AppShell.update inner model.shell
            in
            case changed of
                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

                Just url ->
                    if Route.parse url == model.route then
                        { model | shell = shell, query = Route.query url }
                            |> (\next ->
                                    case currentUser next |> Maybe.map (\user -> screenOf user next.route) of
                                        Just ShowCustomers ->
                                            Customers.enter (scoped next) next.query next.customers |> customersDid next

                                        Just ShowOrders ->
                                            Orders.enter (viewsEnv next) next.query next.orders |> ordersDid next

                                        Just ShowQuotations ->
                                            Quotations.enter (viewsEnv next) next.query next.quotations |> quotationsDid next

                                        Just ShowRecords ->
                                            refresh next

                                        Just (ShowReport _) ->
                                            refresh next

                                        Just ShowSearch ->
                                            refresh next

                                        screen ->
                                            PagesUpdate.sameRoutePages screen next
                               )
                            |> Tuple.mapSecond (\c -> Cmd.batch [ Cmd.map ShellMsg cmd, c ])

                    else
                        let
                            ( guard, guardCmd, change ) =
                                LeaveGuard.onUrlChange Route.parse url model.guard

                            next =
                                { model | shell = shell, guard = guard }
                        in
                        case change of
                            LeaveGuard.Enter route ->
                                let
                                    left =
                                        Unsaved.giveUp next

                                    ( loaded, loadCmd ) =
                                        refresh
                                            { left
                                                | route = route
                                                , query = Route.query url
                                                , page = Remote.NotAsked
                                                , detail = Remote.NotAsked
                                                , notice =
                                                    -- A message is about the page it came on, or the one its command opened.
                                                    if next.noticeFor == Just route then
                                                        next.notice

                                                    else
                                                        Nothing
                                                , noticeFor = Nothing
                                                , table =
                                                    if Route.kind route == Route.kind model.route then
                                                        model.table

                                                    else
                                                        Table.init "records"
                                                , shell = AppShell.setPage (View.navigation next) (Route.kind route) shell
                                            }

                                    ( visited, visitCmd ) =
                                        App.visit loaded
                                in
                                ( { visited | wanted = Maybe.andThen (whenKind (Route.kind route)) visited.wanted }, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, loadCmd, visitCmd ] )

                            _ ->
                                ( next, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ] )

        LinkClicked request ->
            case request of
                Browser.Internal url ->
                    case LeaveGuard.request (Route.parse url) model.guard of
                        LeaveGuard.Proceed _ ->
                            AppShell.follow request model.shell |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)

                        LeaveGuard.Hold guard cmd ->
                            ( { model | guard = guard }, Cmd.map GuardMsg cmd )

                Browser.External href ->
                    ( model, Nav.load href )

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    ( Unsaved.giveUp { model | guard = guard }, Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ] )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        SessionReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                case result of
                    Err failure ->
                        ( { model | session = Remote.Failed failure, signIn = SignIn.clearPassword model.signIn }, Cmd.none )

                    Ok user ->
                        signedIn user model

        SignInMsg inner ->
            case SignIn.update inner model.signIn of
                ( signIn, _, Just credentials ) ->
                    if Remote.isLoading model.session then
                        ( model, Cmd.none )

                    else
                        ( { model | session = Remote.Loading, generation = model.generation + 1, signIn = SignIn.hidePassword signIn }, SignIn.request (Settings.locale model.settings) credentials (SessionReply (model.generation + 1)) )

                ( signIn, cmd, Nothing ) ->
                    ( { model | signIn = signIn }, Cmd.map SignInMsg cmd )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        SwitchDemoUser user ->
            ( model, Api.post (Settings.locale model.settings) "demo-session" (E.object [ ( "email", E.string user.email ) ]) Api.userDecoder DemoSwitched )

        DemoSwitched result ->
            case result of
                Err failure ->
                    ( authenticationFailure failure { model | notice = Just ( Theme.Warning, Api.message (Settings.locale model.settings) failure ) }, Cmd.none )

                Ok user ->
                    let
                        route =
                            -- The address stays when the new role may open it; else home.
                            if model.route.org == user.actor.org && not (isNoAccess (screenOf user model.route)) then
                                model.route

                            else
                                Route.home user.actor.org
                    in
                    signedIn user
                        { model
                            | route = route
                            , generation = model.generation + 1
                            , workspace = Remote.NotAsked
                            , page = Remote.NotAsked
                            , detail = Remote.NotAsked
                            , notice = Nothing
                        }

        Logout ->
            let
                ( sequence, command ) =
                    Command.takeSequence model.command
            in
            ( { model | command = command, leaving = True }, Api.change (model.nonce ++ "-signout-" ++ String.fromInt sequence) "DELETE" "session" Nothing (D.field "signedOut" D.bool) LoggedOut )

        LoggedOut result ->
            case result of
                Err failure ->
                    if Api.endsSession failure then
                        ( App.signedOut model, Cmd.none )

                    else
                        ( { model | leaving = False, notice = Just ( Theme.Danger, Api.message (Settings.locale model.settings) failure ) }, Cmd.none )

                Ok _ ->
                    ( App.signedOut model, Cmd.none )

        WorkspaceReply generation result ->
            let
                checked =
                    case result of
                        Ok workspace ->
                            if currentActor model == Just workspace.actor then
                                result

                            else
                                Err (Api.problem Remote.forbidden { code = "sessionChanged", message = Copy.Failure.accessChanged (Settings.locale model.settings), fields = Dict.empty })

                        Err _ ->
                            result
            in
            settleReply generation checked model (\remote m -> { m | workspace = remote }) (\_ -> Remote.settle model.workspace result)

        PageReply generation result ->
            settleReply generation result model (\remote m -> { m | page = remote }) (Remote.settle model.page)

        DetailReply generation result ->
            settleReply generation result model (\remote m -> { m | detail = remote }) (Page.Record.settle model.detail)

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                ( next, request ) =
                    if Table.query table /= Table.query model.table then
                        refresh { model | table = table }

                    else
                        ( { model | table = table }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ] )

        CommandMsg inner ->
            let
                ( command, cmd, outs ) =
                    Command.update (commandEnv model) inner model.command

                ( next, cmds ) =
                    List.foldl applyOut ( { model | command = command }, [] ) outs
            in
            ( next, Cmd.batch (Cmd.map CommandMsg cmd :: List.reverse cmds) )

        Refresh ->
            let
                ( next, cmd ) =
                    refresh model
            in
            ( next
            , Cmd.batch
                [ cmd
                , Klar.focus
                    (if Route.record model.route == "" then
                        "records"

                     else
                        "record-detail"
                    )
                    NoOp
                ]
            )

        LanguageSaved ->
            -- The labels of the actions come from the server, in the language it now knows.
            refresh model

        Tick instant ->
            ( { model | settings = Settings.withNow instant model.settings }, Cmd.none )

        LiveMsg inner ->
            liveDid (Live.update (liveEnv model) inner model.live) model

        ToggleLocale ->
            persistPreferences
                { model
                    | settings =
                        Settings.withLocale
                            (if Settings.locale model.settings == Locale.en then
                                Locale.nb

                             else
                                Locale.en
                            )
                            model.settings
                }

        SetLocale locale ->
            persistPreferences { model | settings = Settings.withLocale locale model.settings }

        SetMode mode ->
            persistPreferences { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            persistPreferences { model | settings = Settings.withDensity density model.settings }

        DismissNotice ->
            -- The button that was pressed goes away with the message.
            ( { model | notice = Nothing }, Klar.focus "harbor-content" NoOp )

        ChooseFile ->
            ( model, File.Select.file [] FileChosen )

        FileChosen file ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( sequence, command ) =
                            Command.takeSequence model.command
                    in
                    ( { model | uploading = True, command = command }, Api.upload (scoped model ("files/" ++ detail.record.id ++ "/stage")) (model.nonce ++ "-upload-" ++ String.fromInt sequence) detail.record.revision file Api.Records.outcomeDecoder (FileUploaded model.generation) )

                Nothing ->
                    ( model, Cmd.none )

        FileUploaded generation result ->
            if generation /= model.generation then
                ( { model | uploading = False }, Cmd.none )

            else
                case result of
                    Ok outcome ->
                        ( { model | uploading = False, notice = Just ( Theme.Info, outcome.message ), noticeFor = Just (Route.forRecord model.route.org outcome.kind outcome.record) }, Nav.pushUrl model.key (Route.href (Route.forRecord model.route.org outcome.kind outcome.record)) )

                    Err failure ->
                        ( authenticationFailure failure { model | uploading = False, notice = Just ( Theme.Warning, Api.message (Settings.locale model.settings) failure ) }, Cmd.none )

        CustomersMsg inner ->
            Customers.update (scoped model) inner model.customers |> customersDid model

        OrdersMsg inner ->
            App.ordersMsg inner model

        OrderMsg inner ->
            App.orderMsg inner model

        QuotationsMsg inner ->
            Quotations.update (viewsEnv model) inner model.quotations |> quotationsDid model

        QuotationMsg inner ->
            App.quotationMsg inner model

        ShortcutMsg inner ->
            case Shortcut.update (App.shortcuts model) inner model.shortcuts of
                ( shortcuts, Just fired ) ->
                    step fired { model | shortcuts = shortcuts }

                ( shortcuts, Nothing ) ->
                    ( { model | shortcuts = shortcuts }, Cmd.none )

        PaletteMsg inner ->
            let
                ( palette, cmd, out ) =
                    Palette.update (scoped model) inner model.palette

                ( next, more ) =
                    paletteDid out { model | palette = palette }
            in
            ( next, Cmd.batch [ Cmd.map PaletteMsg cmd, more ] )

        PagesMsg inner ->
            PagesUpdate.pagesMsg inner model

        CustomerMsg inner ->
            Page.Customer.update inner model.customer |> Tuple.mapBoth (\customer -> { model | customer = customer }) (Cmd.map CustomerMsg)

        CustomerFormMsg inner ->
            case ( model.customerForm, currentUser model ) of
                ( Just form, Just user ) ->
                    let
                        ( next, cmd, exit ) =
                            Page.CustomerForm.update (App.context model user) (scoped model) inner form

                        stepped =
                            { model | customerForm = Just next, guard = LeaveGuard.setDirty "customer-form" (Page.CustomerForm.isDirty next) model.guard }
                    in
                    case exit of
                        Just (Page.CustomerForm.SavedCustomer id) ->
                            ( { stepped | guard = LeaveGuard.setDirty "customer-form" False model.guard }, Cmd.batch [ Cmd.map CustomerFormMsg cmd, Nav.pushUrl model.key (Route.href (Route.forRecord model.route.org "customers" id)) ] )

                        Just (Page.CustomerForm.Unauthenticated failure) ->
                            ( authenticationFailure failure stepped, Cmd.map CustomerFormMsg cmd )

                        Nothing ->
                            ( stepped, Cmd.map CustomerFormMsg cmd )

                _ ->
                    ( model, Cmd.none )

        FocusOn ids ->
            ( model, Cmd.batch (List.map (\id -> Klar.focus id NoOp) ids) )

        NoOp ->
            ( model, Cmd.none )


{-| What the palette or a shortcut asks of Main.
-}
paletteDid : Palette.Out -> Model -> ( Model, Cmd Msg )
paletteDid out model =
    case out of
        Palette.Stay ->
            ( model, Cmd.none )

        Palette.Follow href ->
            ( model, Nav.pushUrl model.key href )

        Palette.SignedOut failure ->
            ( authenticationFailure failure model, Cmd.none )

        Palette.Perform Palette.SwitchLanguage ->
            step ToggleLocale model

        Palette.Perform (Palette.Mode mode) ->
            step (SetMode mode) model

        Palette.Perform (Palette.Density density) ->
            step (SetDensity density) model

        Palette.Perform Palette.SignOut ->
            step Logout model

        Palette.Perform Palette.FocusSearch ->
            ( model, App.searchBox model |> Maybe.map (\id -> Klar.focus id NoOp) |> Maybe.withDefault Cmd.none )

        Palette.Perform (Palette.Create name) ->
            let
                kind =
                    if name == "" then
                        Route.kind model.route

                    else
                        name
            in
            if kind == "imports" then
                ( model, Nav.pushUrl model.key (Route.href (Route.forRecord model.route.org kind "prices")) )

            else if List.member kind [ "customers", "products", "suppliers", "rfqs", "returns" ] then
                ( model, Nav.pushUrl model.key (Route.href (Route.forRecord model.route.org kind "new")) )

            else
                -- The form is the one the list page has: go there, and `openWanted` opens it.
                ( { model | wanted = Just kind }
                , if model.route == Route.forKind model.route.org kind then
                    Cmd.none

                  else
                    Nav.pushUrl model.key (Route.href (Route.forKind model.route.org kind))
                )


{-| "New quotation" from another page: the form opens when the list has told how it looks.
-}
openWanted : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
openWanted ( model, cmd ) =
    if model.wanted /= Nothing && model.wanted == Just (Route.kind model.route) && not (Command.isOpen model.command) then
        case App.createAction model of
            Just action ->
                step (CommandMsg (Command.OpenAction action)) { model | wanted = Nothing } |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

            Nothing ->
                ( model, cmd )

    else
        ( model, cmd )


whenKind : String -> String -> Maybe String
whenKind kind wanted =
    if kind == wanted then
        Just wanted

    else
        Nothing


{-| What a link asked the generic list to show only (`#/harbor/returns?quick=open`), for the server.
-}
narrowed : String -> String
narrowed query =
    if query == "" then
        ""

    else
        "&" ++ query


{-| A session answer: the same person keeps the open editor and the pending command. The
saved preferences and the organisation's zone from the answer become the settings, and are
written to `localStorage` so the sign-in page speaks the person's language next time.
-}
signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        same =
            model.previousActor |> Maybe.map (\previous -> previous == user.actor) |> Maybe.withDefault False

        route =
            if model.route.org == user.actor.org then
                model.route

            else
                Route.home user.actor.org

        settings =
            Preferences.withUser model.browserLocale user model.settings

        mark =
            model.mark

        next =
            { model
                | session = Remote.Loaded user
                , leaving = False
                , mark =
                    { mark
                        | signIns = mark.signIns + 1
                        , person =
                            if same then
                                mark.person

                            else
                                mark.person + 1
                    }
                , previousActor = Just user.actor
                , route = route
                , settings = settings
                , shell = AppShell.setPage (View.navigation { model | session = Remote.Loaded user }) (Route.kind route) model.shell
                , command = Command.keepFor same model.command
                , guard = LeaveGuard.setDirty "editor" (same && Command.isDirty model.command) model.guard
            }

        ( loaded, cmd ) =
            refresh
                (if same then
                    next

                 else
                    -- Another person: nothing the last one read, chose or searched for stays.
                    Unsaved.giveUp { next | nonce = next.nonce ++ "x", customers = Customers.init, orders = Orders.init, quotations = Quotations.init, pages = Pages.initPages, palette = Palette.init, wanted = Nothing, uploading = False }
                )
                |> (\( entered, enterCmd ) -> App.visit entered |> Tuple.mapSecond (\visitCmd -> Cmd.batch [ enterCmd, visitCmd ]))

        ( live, liveCmd ) =
            Live.signedIn (liveEnv loaded) loaded.live
    in
    ( { loaded | live = live }
    , Cmd.batch
        [ cmd
        , Cmd.map LiveMsg liveCmd
        , savePreferences (E.encode 0 (Settings.encodePreferences settings))
        , Nav.replaceUrl model.key
            (Route.href route
                ++ (if route == model.route then
                        Route.withQuery model.query

                    else
                        ""
                   )
            )
        ]
    )


{-| What the command lifecycle asks of Main, in order.
-}
applyOut : Command.Out -> ( Model, List (Cmd Msg) ) -> ( Model, List (Cmd Msg) )
applyOut out ( model, cmds ) =
    case out of
        Command.Dirty dirty ->
            ( { model | guard = LeaveGuard.setDirty "editor" dirty model.guard }, cmds )

        Command.Notify notice ->
            ( { model | notice = notice, noticeFor = Nothing }, cmds )

        Command.AuthFailure failure ->
            ( authenticationFailure failure model, cmds )

        Command.Reload ->
            refresh model |> Tuple.mapSecond (\cmd -> cmd :: cmds)

        Command.Go kind record ->
            let
                opened =
                    App.recordRoute model kind record
            in
            PagesUpdate.afterCommand
                (currentUser model |> Maybe.map (\user -> screenOf user model.route) |> Maybe.withDefault ShowHome)
                (Nav.pushUrl model.key (Route.href opened))
                { model | noticeFor = Just opened }
                |> Tuple.mapSecond (\cmd -> Klar.focus "harbor-content" NoOp :: cmd :: cmds)

        Command.Close ->
            -- The page first, then the button that opened the form, where the page has it.
            -- "Cancel editing" is the answer itself: nothing is unsaved after it, and the refusal it was about is gone.
            ( { model | command = Command.closeEditor model.command, guard = LeaveGuard.setDirty "editor" False model.guard, notice = Nothing }, Klar.focus "harbor-content" (FocusOn (Command.openedBy model.command)) :: cmds )


{-| The person's choices go to the browser (the port) and, signed in, to the server.
-}
persistPreferences : Model -> ( Model, Cmd Msg )
persistPreferences =
    App.persistPreferences savePreferences
