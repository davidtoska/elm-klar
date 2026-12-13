port module Main exposing (main)

{-| Ledger: accounting and invoicing. This slice has the shell, sign-in, settings and two
server lists (the chart of accounts and the journal). Every request goes through `Api`.
-}

import Api
import Browser
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Dict
import Html exposing (Html)
import Html.Events
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route exposing (Route)
import Url exposing (Url)


port saveSettings : { language : String, mode : String } -> Cmd msg



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn Api.Session


type alias SignInForm =
    { email : String
    , password : PasswordInput.State
    , submitting : Bool
    , failure : Maybe Api.Failure
    }


type alias Model =
    { route : Route
    , settings : Settings
    , shell : AppShell.State Route
    , auth : Auth
    , seed : String
    , counter : Int
    , signIn : SignInForm
    , userMenu : Menu.State
    , accounts : ServerList.State Int Api.Account
    , accountsStarted : Bool
    , journal : ServerList.State Int Api.EntryRow
    , journalStarted : Bool
    }


type alias Flags =
    { seed : String, language : String, mode : String }


type Msg
    = ShellMsg AppShell.Msg
    | UserMenuMsg Menu.Msg
    | GotSession (Result Api.Failure Api.Session)
    | EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | SubmitSignIn
    | PickDemoUser String
    | GotSignIn (Result Api.Failure Api.Session)
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
    | AccountsMsg (ServerList.Msg Api.Account)
    | AccountsAnswer ServerList.Request (Result Api.Failure (ServerList.Answer Api.Account))
    | JournalMsg (ServerList.Msg Api.EntryRow)
    | JournalAnswer ServerList.Request (Result Api.Failure (ServerList.Answer Api.EntryRow))
    | LanguageChosen String
    | ModeChosen Theme.Mode
    | NoOp


main : Program Decode.Value Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = \_ -> Sub.none
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


flagsDecoder : Decode.Decoder Flags
flagsDecoder =
    Decode.map3 Flags
        (Decode.oneOf [ Decode.field "seed" Decode.string, Decode.succeed "seed" ])
        (Decode.oneOf [ Decode.field "language" Decode.string, Decode.succeed "en" ])
        (Decode.oneOf [ Decode.field "mode" Decode.string, Decode.succeed "system" ])


init : Decode.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init raw url key =
    let
        flags =
            Decode.decodeValue flagsDecoder raw |> Result.withDefault { seed = "seed", language = "en", mode = "system" }

        settings =
            Settings.default
                |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.en)
                |> Settings.withMode (Theme.modeFromKey flags.mode |> Maybe.withDefault Theme.System)

        route =
            Route.fromUrl url
    in
    ( { route = route
      , settings = settings
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (navigation settings True) route
      , auth = Checking
      , seed = flags.seed
      , counter = 0
      , signIn = freshSignIn
      , userMenu = Menu.init "user-menu"
      , accounts = (ServerList.init "accounts" []).state
      , accountsStarted = False
      , journal = (ServerList.init "journal" []).state
      , journalStarted = False
      }
    , Api.request
        { method = "GET"
        , path = "/api/me"
        , key = ""
        , body = Nothing
        , decoder = Api.sessionDecoder
        , toMsg = GotSession
        }
    )


freshSignIn : SignInForm
freshSignIn =
    { email = "", password = PasswordInput.init "sign-in-password", submitting = False, failure = Nothing }


locale : Model -> Locale
locale model =
    Settings.locale model.settings


t : Model -> Key -> String
t model key =
    Copy.text (locale model) key


{-| One Idempotency-Key per change: the page's seed and a counter.
-}
nextKey : Model -> ( String, Model )
nextKey model =
    ( "ledger-" ++ model.seed ++ "-" ++ String.fromInt model.counter, { model | counter = model.counter + 1 } )



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Just url ->
                    let
                        route =
                            Route.fromUrl url

                        entered =
                            { model | route = route, shell = AppShell.setPage (navigation model.settings (canAudit model)) route shell }

                        ( next, enterCmd ) =
                            enter entered
                    in
                    ( next, Cmd.batch [ Cmd.map ShellMsg cmd, enterCmd ] )

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        GotSession (Ok session) ->
            enter { model | auth = SignedIn session }

        GotSession (Err _) ->
            ( { model | auth = SignedOut }, Cmd.none )

        EmailChanged email ->
            ( { model | signIn = updateSignIn (\form -> { form | email = email }) model.signIn }, Cmd.none )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.signIn.password
            in
            ( { model | signIn = updateSignIn (\form -> { form | password = password }) model.signIn }, Cmd.map PasswordMsg cmd )

        PickDemoUser email ->
            ( { model | signIn = updateSignIn (\form -> { form | email = email }) model.signIn }, Klar.focus "sign-in-password" NoOp )

        SubmitSignIn ->
            if model.signIn.submitting then
                ( model, Cmd.none )

            else
                let
                    ( key, keyed ) =
                        nextKey model
                in
                ( { keyed | signIn = updateSignIn (\form -> { form | submitting = True, failure = Nothing }) keyed.signIn }
                , Api.request
                    { method = "POST"
                    , path = "/api/session"
                    , key = key
                    , body =
                        Just
                            (Encode.object
                                [ ( "email", Encode.string model.signIn.email )
                                , ( "password", Encode.string (PasswordInput.value model.signIn.password) )
                                ]
                            )
                    , decoder = Api.sessionDecoder
                    , toMsg = GotSignIn
                    }
                )

        GotSignIn (Ok session) ->
            enter { model | auth = SignedIn session, signIn = freshSignIn }

        GotSignIn (Err failure) ->
            ( { model
                | signIn =
                    updateSignIn
                        (\form -> { form | submitting = False, failure = Just failure, password = PasswordInput.clear form.password })
                        model.signIn
              }
            , Klar.focus "sign-in-password" NoOp
            )

        SignOutClicked ->
            let
                ( key, keyed ) =
                    nextKey model
            in
            ( keyed
            , Api.request
                { method = "DELETE"
                , path = "/api/session"
                , key = key
                , body = Nothing
                , decoder = Decode.succeed ()
                , toMsg = GotSignOut
                }
            )

        GotSignOut _ ->
            ( signedOut model, Cmd.none )

        AccountsMsg inner ->
            followAccounts model (ServerList.update inner model.accounts)

        AccountsAnswer request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( signedOut model, Cmd.none )

                    else
                        followAccounts model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.accounts)

                Ok answer ->
                    followAccounts model (ServerList.update (ServerList.got request (Ok answer)) model.accounts)

        JournalMsg inner ->
            followJournal model (ServerList.update inner model.journal)

        JournalAnswer request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( signedOut model, Cmd.none )

                    else
                        followJournal model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.journal)

                Ok answer ->
                    followJournal model (ServerList.update (ServerList.got request (Ok answer)) model.journal)

        LanguageChosen code ->
            let
                settings =
                    Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) model.settings
            in
            ( { model | settings = settings, shell = AppShell.setPage (navigation settings (canAudit model)) model.route model.shell }
            , persist settings
            )

        ModeChosen mode ->
            let
                settings =
                    Settings.withMode mode model.settings
            in
            ( { model | settings = settings }, persist settings )


updateSignIn : (SignInForm -> SignInForm) -> SignInForm -> SignInForm
updateSignIn change form =
    change form


persist : Settings -> Cmd msg
persist settings =
    saveSettings
        { language = Locale.toCode (Settings.locale settings)
        , mode = Theme.modeKey (Settings.mode settings)
        }


{-| Back to the sign-in screen with nothing of the old session kept.
-}
signedOut : Model -> Model
signedOut model =
    { model
        | auth = SignedOut
        , signIn = freshSignIn
        , accounts = (ServerList.init "accounts" []).state
        , accountsStarted = False
        , journal = (ServerList.init "journal" []).state
        , journalStarted = False
    }


canAudit : Model -> Bool
canAudit model =
    case model.auth of
        SignedIn session ->
            List.member "audit" session.permissions

        _ ->
            False


{-| Start what the current page needs, once, when the user is signed in.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case ( model.auth, model.route ) of
        ( SignedIn session, route ) ->
            let
                shelled =
                    { model | shell = AppShell.setPage (navigation model.settings (List.member "audit" session.permissions)) route model.shell }
            in
            case route of
                Route.Accounts ->
                    if shelled.accountsStarted then
                        ( shelled, Cmd.none )

                    else
                        followAccounts { shelled | accountsStarted = True } (ServerList.init "accounts" [])

                Route.Journal ->
                    if shelled.journalStarted then
                        ( shelled, Cmd.none )

                    else
                        followJournal { shelled | journalStarted = True } (ServerList.init "journal" [])

                _ ->
                    ( shelled, Cmd.none )

        _ ->
            ( model, Cmd.none )


followAccounts : Model -> ServerList.Step Int Api.Account -> ( Model, Cmd Msg )
followAccounts model step =
    ( { model | accounts = step.state }
    , Cmd.batch (Cmd.map AccountsMsg step.cmd :: List.map fetchAccounts step.requests)
    )


followJournal : Model -> ServerList.Step Int Api.EntryRow -> ( Model, Cmd Msg )
followJournal model step =
    ( { model | journal = step.state }
    , Cmd.batch (Cmd.map JournalMsg step.cmd :: List.map fetchJournal step.requests)
    )


fetchAccounts : ServerList.Request -> Cmd Msg
fetchAccounts request =
    Api.request
        { method = "GET"
        , path = Api.listUrl "accounts" request
        , key = ""
        , body = Nothing
        , decoder = Api.answer Api.accountDecoder
        , toMsg = AccountsAnswer request
        }


fetchJournal : ServerList.Request -> Cmd Msg
fetchJournal request =
    Api.request
        { method = "GET"
        , path = Api.listUrl "journal" request
        , key = ""
        , body = Nothing
        , decoder = Api.answer Api.entryRowDecoder
        , toMsg = JournalAnswer request
        }



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = pageName model model.route ++ " - " ++ t model AppName
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.auth of
            Checking ->
                viewChecking model

            SignedOut ->
                viewSignIn model

            SignedIn session ->
                viewShell model session
        ]
    }


viewChecking : Model -> Html Msg
viewChecking model =
    Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
        [ Text.title (t model AppName)
        , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings model.settings ] (t model CheckingSession)
        ]


demoUsers : List ( String, Key )
demoUsers =
    [ ( "anna.accountant@ledger.example", RoleAccountant )
    , ( "kari.controller@ledger.example", RoleController )
    , ( "vera.viewer@ledger.example", RoleViewer )
    ]


viewSignIn : Model -> Html Msg
viewSignIn model =
    let
        form =
            model.signIn

        passwordError =
            form.failure |> Maybe.andThen (Api.fieldMessage "password")

        emailError =
            form.failure |> Maybe.andThen (Api.fieldMessage "email")
    in
    Layout.container [ Layout.maxWidth 460, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.title (t model AppName)
            , Card.view [ Card.title (t model SignInTitle), Card.id "sign-in" ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.secondary (t model SignInIntro)
                    , case form.failure of
                        Just failure ->
                            if Dict.isEmpty failure.fields then
                                Alert.view [ Alert.tone Theme.Danger, Alert.title (t model SignInFailed), Alert.settings model.settings ] (failureText failure)

                            else
                                Html.text ""

                        Nothing ->
                            Html.text ""
                    , Html.form [ Html.Events.onSubmit SubmitSignIn ]
                        [ Layout.stack [ Layout.gap 3 ]
                            [ TextInput.view
                                [ TextInput.id "sign-in-email"
                                , TextInput.label (t model Email)
                                , TextInput.email
                                , TextInput.autocomplete "username"
                                , TextInput.autofocus
                                , TextInput.required
                                , TextInput.value form.email
                                , TextInput.onInput EmailChanged
                                , TextInput.errorMaybe emailError
                                , TextInput.settings model.settings
                                ]
                            , PasswordInput.view PasswordMsg
                                [ PasswordInput.label (t model Password)
                                , PasswordInput.currentPassword
                                , PasswordInput.required
                                , PasswordInput.errorMaybe passwordError
                                , PasswordInput.onEnter SubmitSignIn
                                , PasswordInput.settings model.settings
                                ]
                                form.password
                            , Button.view
                                [ Button.primary
                                , Button.submit
                                , Button.loading form.submitting
                                , Button.id "sign-in-submit"
                                , Button.settings model.settings
                                ]
                                (if form.submitting then
                                    t model SigningIn

                                 else
                                    t model SignIn
                                )
                            ]
                        ]
                    ]
                ]
            , Card.view [ Card.title (t model DemoUsersTitle), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 2 ]
                    [ Text.caption (t model DemoUsersHint)
                    , Layout.row [ Layout.gap 2, Layout.wrap ]
                        (List.map
                            (\( email, role ) ->
                                Button.view
                                    [ Button.secondary
                                    , Button.small
                                    , Button.onClick (PickDemoUser email)
                                    , Button.settings model.settings
                                    ]
                                    (t model role)
                            )
                            demoUsers
                        )
                    ]
                ]
            ]
        ]


failureText : Api.Failure -> String
failureText failure =
    if String.isEmpty failure.message then
        failure.code

    else
        failure.message


viewShell : Model -> Api.Session -> Html Msg
viewShell model session =
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand
            (AppShell.brandLink
                { name = t model AppName
                , href = Route.href Route.Dashboard
                , logo = Just (Icon.sized Icon.Large Icon.layers)
                }
            )
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model.settings (List.member "audit" session.permissions)), SideNav.settings model.settings ] model.shell)
        , AppShell.userName session.user.name
        , AppShell.userRole (roleName model session.user.role)
        , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (t model PageSettings)
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items
                    [ Menu.item (t model SignOut) SignOutClicked
                        |> Menu.withIcon Icon.logOut
                    ]
                ]
                model.userMenu
            )
        , AppShell.pageTitle (pageName model model.route)
        , AppShell.contentMaxWidth 1400
        ]
        [ viewPage model session ]


roleName : Model -> String -> String
roleName model role =
    case role of
        "accountant" ->
            t model RoleAccountant

        "controller" ->
            t model RoleController

        _ ->
            t model RoleViewer


pageName : Model -> Route -> String
pageName model route =
    t model
        (case route of
            Route.Dashboard ->
                PageDashboard

            Route.Accounts ->
                PageAccounts

            Route.Journal ->
                PageJournal

            Route.Customers ->
                PageCustomers

            Route.Invoices ->
                PageInvoices

            Route.Reconciliation ->
                PageReconciliation

            Route.Periods ->
                PagePeriods

            Route.Reports ->
                PageReports

            Route.Audit ->
                PageAudit

            Route.Settings ->
                PageSettings

            Route.NotFound ->
                PageNotFound
        )


navigation : Settings -> Bool -> List (SideNav.Entry Route msg)
navigation settings audit =
    let
        say key =
            Copy.text (Settings.locale settings) key

        item route key icon =
            SideNav.item Route.ids { key = route, label = say key, href = Route.href route }
                |> SideNav.withIcon icon
    in
    [ SideNav.section (say NavOverview)
        [ item Route.Dashboard PageDashboard Icon.barChart ]
    , SideNav.section (say NavAccounting)
        [ item Route.Accounts PageAccounts Icon.listTree
        , item Route.Journal PageJournal Icon.fileText
        , item Route.Reconciliation PageReconciliation Icon.clipboardCheck
        , item Route.Periods PagePeriods Icon.calendar
        , item Route.Reports PageReports Icon.receipt
        ]
    , SideNav.section (say NavSales)
        [ item Route.Customers PageCustomers Icon.users
        , item Route.Invoices PageInvoices Icon.receipt
        ]
    , SideNav.section (say NavSystem)
        ((if audit then
            [ item Route.Audit PageAudit Icon.shield ]

          else
            []
         )
            ++ [ item Route.Settings PageSettings Icon.settings ]
        )
    ]


viewPage : Model -> Api.Session -> Html Msg
viewPage model session =
    case model.route of
        Route.Accounts ->
            viewAccounts model

        Route.Journal ->
            viewJournal model

        Route.Settings ->
            viewSettings model session

        Route.Dashboard ->
            viewDashboard model

        Route.NotFound ->
            viewPlaceholder model (t model PageNotFound) (t model PageNotFound)

        _ ->
            viewPlaceholder model (pageName model model.route) (t model NextSliceText)


header : Model -> String -> String -> Html Msg
header model title subtitle =
    PageHeader.view [ PageHeader.title title, PageHeader.subtitle subtitle ]


viewDashboard : Model -> Html Msg
viewDashboard model =
    Layout.stack [ Layout.gap 4 ]
        [ header model (t model WelcomeTitle) ""
        , Text.paragraph (t model WelcomeText)
        ]


viewPlaceholder : Model -> String -> String -> Html Msg
viewPlaceholder model title text =
    Layout.stack [ Layout.gap 4 ]
        [ header model title ""
        , EmptyState.view
            [ EmptyState.icon Icon.clock
            , EmptyState.title (t model NextSliceTitle)
            , EmptyState.description text
            , EmptyState.settings model.settings
            ]
        ]


nok : Locale -> Int -> String
nok loc minor =
    Money.fromMinor Money.nok minor
        |> Maybe.map (Money.toAmountString loc)
        |> Maybe.withDefault (String.fromInt minor)


isoDate : Locale -> String -> String
isoDate loc iso =
    Date.fromIso iso
        |> Maybe.map (Format.date loc)
        |> Maybe.withDefault iso


kindName : Model -> String -> String
kindName model kind =
    t model
        (case kind of
            "asset" ->
                KindAsset

            "liability" ->
                KindLiability

            "equity" ->
                KindEquity

            "revenue" ->
                KindRevenue

            _ ->
                KindExpense
        )


accountColumns : Model -> List (Table.Column Api.Account Msg)
accountColumns model =
    let
        loc =
            locale model
    in
    [ Table.text (Table.columnId "code") (t model ColCode) .code [ Table.width 100 ]
    , Table.text (Table.columnId "name") (t model ColName) .name [ Table.minWidth 220 ]
    , Table.badge (Table.columnId "kind")
        (t model ColKind)
        (\a -> ( kindTone a.kind, kindName model a.kind ))
        []
    , Table.text (Table.columnId "parent") (t model ColParent) .parentName [ Table.unsortable ]
    , Table.text (Table.columnId "postable")
        (t model ColPostable)
        (\a ->
            if a.postable then
                t model Yes

            else
                t model Header
        )
        [ Table.unsortable ]
    , Table.text (Table.columnId "balance") (t model ColBalance) (\a -> nok loc a.balance) [ Table.unsortable, Table.alignRight ]
    ]


kindTone : String -> Theme.Tone
kindTone kind =
    case kind of
        "asset" ->
            Theme.Info

        "liability" ->
            Theme.Warning

        "equity" ->
            Theme.Neutral

        "revenue" ->
            Theme.Success

        _ ->
            Theme.Danger


viewAccounts : Model -> Html Msg
viewAccounts model =
    Layout.stack [ Layout.gap 4 ]
        [ header model (t model PageAccounts) (t model AccountsIntro)
        , ServerList.viewTable AccountsMsg
            [ Table.ariaLabel (t model ListLabelAccounts)
            , Table.settings model.settings
            , Table.columns (accountColumns model)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (t model SearchPlaceholder)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.accounts
        ]


journalColumns : Model -> List (Table.Column Api.EntryRow Msg)
journalColumns model =
    let
        loc =
            locale model
    in
    [ Table.text (Table.columnId "number") (t model ColNumber) .number [ Table.width 120 ]
    , Table.text (Table.columnId "date") (t model ColDate) (\e -> isoDate loc e.date) [ Table.width 130 ]
    , Table.text (Table.columnId "memo") (t model ColMemo) .memo [ Table.minWidth 260 ]
    , Table.text (Table.columnId "currency") (t model ColCurrency) .currency [ Table.unsortable, Table.width 90 ]
    , Table.text (Table.columnId "total") (t model ColTotal) (\e -> nok loc e.baseTotal) [ Table.alignRight ]
    , Table.int (Table.columnId "lines") (t model ColLines) .lines [ Table.alignRight, Table.width 90 ]
    , Table.badge (Table.columnId "status")
        (t model ColStatus)
        (\e ->
            if e.status == "posted" then
                ( Theme.Success, t model StatusPosted )

            else
                ( Theme.Warning, t model StatusReversed )
        )
        [ Table.unsortable ]
    , Table.text (Table.columnId "createdBy") (t model ColCreatedBy) .createdBy [ Table.unsortable ]
    ]


viewJournal : Model -> Html Msg
viewJournal model =
    Layout.stack [ Layout.gap 4 ]
        [ header model (t model PageJournal) (t model JournalIntro)
        , ServerList.viewTable JournalMsg
            [ Table.ariaLabel (t model ListLabelJournal)
            , Table.settings model.settings
            , Table.columns (journalColumns model)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (t model SearchPlaceholder)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.journal
        ]


viewSettings : Model -> Api.Session -> Html Msg
viewSettings model session =
    Layout.stack [ Layout.gap 4 ]
        [ header model (t model PageSettings) ""
        , Card.view [ Card.title (t model SettingsLanguage), Card.headingLevel 2 ]
            [ SegmentedControl.view
                [ SegmentedControl.label (t model SettingsLanguage)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "settings-language"
                , SegmentedControl.options
                    [ SegmentedControl.option "en" (t model LanguageEnglish)
                    , SegmentedControl.option "nb" (t model LanguageNorwegian)
                    ]
                , SegmentedControl.selected (Locale.toCode (locale model))
                , SegmentedControl.onChange LanguageChosen
                ]
            ]
        , Card.view [ Card.title (t model SettingsAppearance), Card.headingLevel 2 ]
            [ SegmentedControl.view
                [ SegmentedControl.label (t model SettingsAppearance)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "settings-mode"
                , SegmentedControl.options
                    [ SegmentedControl.option Theme.Light (t model ModeLight)
                    , SegmentedControl.option Theme.Dark (t model ModeDark)
                    , SegmentedControl.option Theme.System (t model ModeSystem)
                    ]
                , SegmentedControl.selected (Settings.mode model.settings)
                , SegmentedControl.onChange ModeChosen
                ]
            ]
        , Card.view [ Card.title (t model SettingsAbout), Card.headingLevel 2 ]
            [ Layout.stack [ Layout.gap 1 ]
                [ Text.paragraph (t model SignedInAs ++ ": " ++ session.user.name ++ " (" ++ session.user.email ++ ")")
                , Text.paragraph (t model YourRole ++ ": " ++ roleName model session.user.role)
                , Text.paragraph (t model YourPermissions ++ ": " ++ String.join ", " session.permissions)
                ]
            ]
        ]
