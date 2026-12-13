module Main exposing (main)

import Api
import Browser
import Browser.Navigation as Nav
import Forms
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as Confirm
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Markdown as Markdown
import Klar.MarkdownEditor as MarkdownEditor
import Klar.PageHeader as PageHeader
import Klar.Pagination as Pagination
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route exposing (FeedMode(..), Route(..))
import Task
import Time
import Url exposing (Url)
import Url.Builder as Builder


type alias Model =
    { key : Nav.Key
    , route : Route
    , shell : AppShell.State Route
    , guard : LeaveGuard.Guard String Route
    , settings : Settings.Settings
    , session : Remote (Maybe Api.User)
    , authPending : Bool
    , feed : Remote Api.Feed
    , article : Remote Api.Article
    , profile : Remote Api.Profile
    , comments : Remote (List Api.Comment)
    , tags : Remote (List String)
    , identities : Remote (List Api.Profile)
    , editor : Form.State ()
    , account : Form.State ()
    , composer : Form.State ()
    , registration : Form.State ()
    , epoch : Int
    , started : Int
    , writes : Int
    , unconfirmed : Maybe { request : String, key : String }
    , busy : String
    , notice : Maybe ( Theme.Tone, String )
    , confirm : Confirm.State
    , deletion : Maybe Deletion
    }


type Deletion
    = DeleteArticle String
    | DeleteComment String Int


type Msg
    = ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | Go Route
    | GuardMsg LeaveGuard.Msg
    | Clock Time.Zone Time.Posix
    | ToggleTheme
    | NoOp
    | Boot (Result Api.Error Api.User)
    | RetrySession
    | Retry
    | RetryRegion String
    | RetryTags
    | GotFeed Int (Result Api.Error Api.Feed)
    | GotArticle Int (Result Api.Error Api.Article)
    | GotProfile Int (Result Api.Error Api.Profile)
    | GotComments Int (Result Api.Error (List Api.Comment))
    | GotTags Int (Result Api.Error (List String))
    | GotIdentities Int (Result Api.Error (List Api.Profile))
    | SignIn String
    | SignedIn Int (Result Api.Error Api.User)
    | SignOut
    | SignedOut Int (Result Api.Error ())
    | Like Api.Article
    | Liked Int (Result Api.Error Api.Article)
    | Follow Api.Profile
    | Followed Int (Result Api.Error Api.Profile)
    | EditorMsg Form.Msg
    | SaveArticle
    | ArticleSaved Int Submission.Ticket (Result Api.Error Api.Article)
    | AccountMsg Form.Msg
    | SaveAccount
    | AccountSaved Int Submission.Ticket (Result Api.Error Api.User)
    | ComposerMsg Form.Msg
    | PostComment
    | CommentPosted Int Submission.Ticket (Result Api.Error Api.Comment)
    | RegistrationMsg Form.Msg
    | RegisterIdentity
    | Registered Int Submission.Ticket (Result Api.Error Api.User)
    | AskDelete Deletion String
    | ConfirmMsg Confirm.Msg
    | CancelDelete
    | ConfirmDelete
    | Deleted Int Deletion (Result Api.Error ())
    | DismissNotice


main : Program () Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : () -> Url -> Nav.Key -> ( Model, Cmd Msg )
init _ url key =
    ( { key = key
      , route = Route.fromUrl url
      , shell = AppShell.init { id = "conduit", key = key, url = url }
      , guard = LeaveGuard.initAt "leave-draft" key Route.fromUrl url
      , settings = Settings.default |> Settings.withTheme Theme.teal |> Settings.withDensity Theme.Comfortable
      , session = Remote.Loading
      , authPending = False
      , feed = Remote.NotAsked
      , article = Remote.NotAsked
      , profile = Remote.NotAsked
      , comments = Remote.NotAsked
      , tags = Remote.NotAsked
      , identities = Remote.NotAsked
      , editor = Form.init Forms.article
      , account = Form.init Forms.profile
      , composer = Form.init Forms.comment
      , registration = Form.init Forms.registration
      , epoch = 0
      , started = 0
      , writes = 0
      , unconfirmed = Nothing
      , busy = ""
      , notice = Nothing
      , confirm = Confirm.init "delete-confirmation"
      , deletion = Nothing
      }
    , Cmd.batch [ Api.get "/user" Api.user Boot, Task.map2 Clock Time.here Time.now |> Task.perform identity ]
    )


{-| The `Idempotency-Key` of a create (POST). The same request sent again (Try again
after a lost reply) gets the key it had, so the server replays its first answer instead
of creating twice; a changed request gets a new key. The key is the page's start time
and a counter, so another tab does not collide with it.
-}
writeKey : String -> E.Value -> Model -> ( Model, String )
writeKey path body model =
    let
        request =
            path ++ "\n" ++ E.encode 0 body

        fresh =
            String.fromInt model.started ++ "-" ++ String.fromInt (model.writes + 1)
    in
    case model.unconfirmed of
        Just open ->
            if open.request == request then
                ( model, open.key )

            else
                ( { model | writes = model.writes + 1, unconfirmed = Just { request = request, key = fresh } }, fresh )

        Nothing ->
            ( { model | writes = model.writes + 1, unconfirmed = Just { request = request, key = fresh } }, fresh )


{-| A create that succeeded has been written: its key is not sent again.
-}
confirmWrite : Result error a -> Model -> Model
confirmWrite result model =
    case result of
        Ok _ ->
            { model | unconfirmed = Nothing }

        Err _ ->
            model


currentUser : Model -> Maybe Api.User
currentUser model =
    Remote.toMaybe model.session |> Maybe.andThen identity


owns : Model -> String -> Bool
owns model username =
    Maybe.map .username (currentUser model) == Just username


addCmd : Cmd Msg -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
addCmd command ( model, commands ) =
    ( model, Cmd.batch [ command, commands ] )


settle : Remote a -> Result Api.Error a -> Remote a
settle old result =
    Remote.settle old (Result.mapError Api.problem result)


enter : Route -> Model -> ( Model, Cmd Msg )
enter route model =
    load
        { model
            | route = route
            , shell = AppShell.setPage [] route model.shell
            , feed = Remote.NotAsked
            , article = Remote.NotAsked
            , profile = Remote.NotAsked
            , comments = Remote.NotAsked
            , identities = Remote.NotAsked
            , editor = Form.init Forms.article
            , account = currentUser model |> Maybe.map Forms.profileState |> Maybe.withDefault (Form.init Forms.profile)
            , composer = Form.init Forms.comment
            , registration = Form.init Forms.registration
            , guard = LeaveGuard.setDirty "draft" False model.guard
            , busy = ""
            , notice = Nothing
        }
        |> addCmd (Cmd.map ShellMsg (AppShell.goToContent model.shell))


load : Model -> ( Model, Cmd Msg )
load model =
    let
        version =
            model.epoch + 1

        next =
            { model | epoch = version }

        list endpoint params =
            Api.get
                (Builder.absolute [ "articles" ] params
                    |> (\path ->
                            if endpoint == "feed" then
                                String.replace "/articles?" "/articles/feed?" path

                            else
                                path
                       )
                )
                Api.feed
                (GotFeed version)

        paging number =
            [ Builder.int "limit" 6, Builder.int "offset" ((number - 1) * 6) ]

        tags =
            Api.get "/tags" (D.field "tags" (D.list D.string)) (GotTags version)
    in
    case model.route of
        Home mode number ->
            let
                params =
                    paging number
                        ++ (case mode of
                                Tag tag ->
                                    [ Builder.string "tag" tag ]

                                _ ->
                                    []
                           )
            in
            ( { next | feed = Remote.refresh model.feed, tags = Remote.refresh model.tags }
            , Cmd.batch
                [ list
                    (if mode == Personal then
                        "feed"

                     else
                        "global"
                    )
                    params
                , tags
                ]
            )

        Profile name favorites number ->
            ( { next | feed = Remote.refresh model.feed, profile = Remote.refresh model.profile }
            , Cmd.batch
                [ Api.get (Builder.absolute [ "profiles", name ] []) (D.field "profile" Api.profile) (GotProfile version)
                , list "global"
                    (paging number
                        ++ [ Builder.string
                                (if favorites then
                                    "favorited"

                                 else
                                    "author"
                                )
                                name
                           ]
                    )
                ]
            )

        Article slug ->
            ( { next | article = Remote.refresh model.article, comments = Remote.refresh model.comments }
            , Cmd.batch [ Api.get (articlePath slug) (D.field "article" Api.article) (GotArticle version), Api.get (articlePath slug ++ "/comments") (D.field "comments" (D.list Api.comment)) (GotComments version) ]
            )

        Editor (Just slug) ->
            ( { next | article = Remote.refresh model.article }, Api.get (articlePath slug) (D.field "article" Api.article) (GotArticle version) )

        Login ->
            ( { next | identities = Remote.refresh model.identities }, Api.get "/demo/users" (D.field "profiles" (D.list Api.profile)) (GotIdentities version) )

        _ ->
            ( next, Cmd.none )


articlePath : String -> String
articlePath slug =
    Builder.absolute [ "articles", slug ] []


followLink : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
followLink request model =
    let
        ( shell, command ) =
            AppShell.follow request model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg command )


navigate : Route -> Model -> ( Model, Cmd Msg )
navigate route model =
    if model.authPending then
        ( model, Cmd.none )

    else
        case LeaveGuard.request route model.guard of
            LeaveGuard.Proceed _ ->
                ( model, Nav.pushUrl model.key (Route.href route) )

            LeaveGuard.Hold guard command ->
                ( { model | guard = guard }, Cmd.map GuardMsg command )


saving : Form.State () -> Bool
saving state =
    Submission.status (Form.submission state) == FormLayout.Submitting


working : Model -> Bool
working model =
    model.authPending || model.busy /= "" || saving model.editor || saving model.account || saving model.composer || saving model.registration || Confirm.isBusy model.confirm


readPending : Model -> Bool
readPending model =
    List.any identity [ Remote.isLoading model.feed, Remote.isRefreshing model.feed, Remote.isLoading model.article, Remote.isRefreshing model.article, Remote.isLoading model.profile, Remote.isRefreshing model.profile ]


showError : Api.Error -> Model -> Model
showError error model =
    { model | busy = "", notice = Just ( Theme.Danger, Remote.detail Locale.default error.problem |> Maybe.withDefault (Remote.title Locale.default error.problem) ) }


finishForm : Form.Form () fields values -> Submission.Ticket -> Result Api.Error a -> Form.State () -> ( Form.State (), Cmd Form.Msg )
finishForm form ticket result state =
    Form.finish ticket (result |> Result.map (\_ -> "Saved.") |> Result.mapError Api.submissionError) form state


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        Clock zone now ->
            ( { model
                | settings = model.settings |> Settings.withZone zone |> Settings.withNow now
                , started =
                    if model.started == 0 then
                        Time.posixToMillis now

                    else
                        model.started
              }
            , Cmd.none
            )

        ToggleTheme ->
            ( { model
                | settings =
                    Settings.withMode
                        (if Settings.mode model.settings == Theme.Dark then
                            Theme.Light

                         else
                            Theme.Dark
                        )
                        model.settings
              }
            , Cmd.none
            )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        LinkClicked (Browser.Internal url) ->
            if model.authPending then
                ( model, Cmd.none )

            else if Maybe.map (String.startsWith "/") url.fragment |> Maybe.withDefault False then
                case LeaveGuard.request (Route.fromUrl url) model.guard of
                    LeaveGuard.Proceed _ ->
                        followLink (Browser.Internal url) model

                    LeaveGuard.Hold guard command ->
                        ( { model | guard = guard }, Cmd.map GuardMsg command )

            else
                followLink (Browser.Internal url) model

        LinkClicked request ->
            followLink request model

        Go route ->
            navigate route model

        ShellMsg inner ->
            let
                ( shell, command, address ) =
                    AppShell.update inner model.shell

                next =
                    { model | shell = shell }
            in
            case address of
                Nothing ->
                    ( next, Cmd.map ShellMsg command )

                Just url ->
                    let
                        ( guard, guardCmd, change ) =
                            LeaveGuard.onUrlChange Route.fromUrl url model.guard

                        guarded =
                            { next | guard = guard }

                        commands =
                            Cmd.batch [ Cmd.map ShellMsg command, Cmd.map GuardMsg guardCmd ]
                    in
                    case change of
                        LeaveGuard.Enter route ->
                            enter route guarded |> addCmd commands

                        LeaveGuard.SamePage same ->
                            enter (Route.fromUrl same) guarded |> addCmd commands

                        LeaveGuard.Unchanged ->
                            ( guarded, commands )

        GuardMsg inner ->
            let
                ( guard, command, decision ) =
                    LeaveGuard.update inner model.guard
            in
            ( { model | guard = guard }, Cmd.batch [ Cmd.map GuardMsg command, Maybe.map (\answer -> LeaveGuard.follow Route.href answer guard) decision |> Maybe.withDefault Cmd.none ] )

        RetrySession ->
            ( { model | session = Remote.refresh model.session }, Cmd.batch [ Api.get "/user" Api.user Boot, Klar.focus "session" NoOp ] )

        Boot result ->
            case result of
                Ok user ->
                    enter model.route { model | session = Remote.Loaded (Just user) }

                Err error ->
                    if error.status == 401 then
                        enter model.route { model | session = Remote.Loaded Nothing }

                    else
                        ( { model | session = Remote.Failed error.problem }, Cmd.none )

        Retry ->
            update (RetryRegion "page-data") model

        RetryRegion region ->
            if working model then
                ( model, Cmd.none )

            else
                load model |> addCmd (Klar.focus region NoOp)

        RetryTags ->
            ( { model | tags = Remote.refresh model.tags }, Cmd.batch [ Api.get "/tags" (D.field "tags" (D.list D.string)) (GotTags model.epoch), Klar.focus "topics" NoOp ] )

        GotFeed epoch result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                ( { model | feed = settle model.feed result }, Cmd.none )

        GotProfile epoch result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                ( { model | profile = settle model.profile result }, Cmd.none )

        GotComments epoch result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                ( { model | comments = settle model.comments result }, Cmd.none )

        GotTags epoch result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                ( { model | tags = settle model.tags result }, Cmd.none )

        GotIdentities epoch result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                ( { model | identities = settle model.identities result }, Cmd.none )

        GotArticle epoch result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                let
                    next =
                        { model | article = settle model.article result }
                in
                case ( model.route, result ) of
                    ( Editor _, Ok article ) ->
                        ( { next | editor = Forms.articleState article }, Cmd.none )

                    _ ->
                        ( next, Cmd.none )

        SignIn username ->
            if working model then
                ( model, Cmd.none )

            else
                ( { model | busy = "login:" ++ username, notice = Nothing, authPending = True }, Api.request "POST" "/users/login" (Just (E.object [ ( "user", E.object [ ( "username", E.string username ) ] ) ])) Api.user (SignedIn model.epoch) )

        SignedIn epoch result ->
            case result of
                Err error ->
                    ( showError error { model | authPending = False }, Cmd.none )

                Ok user ->
                    let
                        next =
                            { model | session = Remote.Loaded (Just user), busy = "", authPending = False, guard = LeaveGuard.setDirty "draft" False model.guard }
                    in
                    if epoch /= model.epoch then
                        enter model.route next

                    else
                        ( next, Nav.pushUrl model.key (Route.href (Home Personal 1)) )

        SignOut ->
            if working model || LeaveGuard.isDirty model.guard then
                ( { model | notice = Just ( Theme.Warning, "Save your draft or leave this page before signing out." ) }, Cmd.none )

            else
                ( { model | busy = "logout", authPending = True }, Api.request "DELETE" "/session" Nothing Api.empty (SignedOut model.epoch) )

        SignedOut epoch result ->
            case result of
                Err error ->
                    ( showError error { model | authPending = False }, Cmd.none )

                Ok _ ->
                    let
                        next =
                            { model | session = Remote.Loaded Nothing, busy = "", authPending = False }
                    in
                    if epoch /= model.epoch then
                        enter model.route next

                    else
                        ( next, Nav.pushUrl model.key (Route.href (Home Global 1)) )

        Like article ->
            if currentUser model == Nothing then
                navigate Login model

            else if working model || readPending model then
                ( model, Cmd.none )

            else
                ( { model | busy = "favorite:" ++ article.slug, notice = Nothing }
                , Api.request
                    (if article.favorited then
                        "DELETE"

                     else
                        "POST"
                    )
                    (articlePath article.slug ++ "/favorite")
                    Nothing
                    (D.field "article" Api.article)
                    (Liked model.epoch)
                )

        Liked epoch result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                case result of
                    Err error ->
                        ( showError error model, Cmd.none )

                    Ok article ->
                        let
                            replace old =
                                if old.slug == article.slug then
                                    article

                                else
                                    old

                            next =
                                { model | busy = "", article = Remote.map replace model.article, feed = Remote.map (\feed -> { feed | articles = List.map replace feed.articles }) model.feed }
                        in
                        case model.route of
                            Profile _ True _ ->
                                load next

                            _ ->
                                ( next, Cmd.none )

        Follow profile ->
            if currentUser model == Nothing then
                navigate Login model

            else if working model || readPending model then
                ( model, Cmd.none )

            else
                ( { model | busy = "follow", notice = Nothing }
                , Api.request
                    (if profile.following then
                        "DELETE"

                     else
                        "POST"
                    )
                    (Builder.absolute [ "profiles", profile.username, "follow" ] [])
                    Nothing
                    (D.field "profile" Api.profile)
                    (Followed model.epoch)
                )

        Followed epoch result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                case result of
                    Err error ->
                        ( showError error model, Cmd.none )

                    Ok profile ->
                        let
                            replace old =
                                if old.author.username == profile.username then
                                    { old | author = profile }

                                else
                                    old
                        in
                        ( { model | busy = "", profile = Remote.map (\_ -> profile) model.profile, article = Remote.map replace model.article, feed = Remote.map (\feed -> { feed | articles = List.map replace feed.articles }) model.feed }, Cmd.none )

        EditorMsg inner ->
            let
                ( state, command ) =
                    Form.update Forms.article inner model.editor
            in
            ( { model | editor = state, guard = LeaveGuard.setDirty "draft" (Form.isDirty state) model.guard }, Cmd.map EditorMsg command )

        SaveArticle ->
            let
                attempt =
                    Form.submit Locale.default Forms.article model.editor

                ( method, path ) =
                    case model.route of
                        Editor (Just slug) ->
                            ( "PUT", articlePath slug )

                        _ ->
                            ( "POST", "/articles" )

                next =
                    { model | editor = attempt.state }
            in
            case attempt.request of
                Nothing ->
                    ( next, Cmd.map EditorMsg attempt.cmd )

                Just request ->
                    let
                        body =
                            Forms.encodeArticle request.values

                        receive =
                            ArticleSaved model.epoch request.ticket
                    in
                    if method == "POST" then
                        let
                            ( keyed, key ) =
                                writeKey path body next
                        in
                        ( keyed, Cmd.batch [ Cmd.map EditorMsg attempt.cmd, Api.create key path body (D.field "article" Api.article) receive ] )

                    else
                        ( next, Cmd.batch [ Cmd.map EditorMsg attempt.cmd, Api.request method path (Just body) (D.field "article" Api.article) receive ] )

        ArticleSaved epoch ticket result ->
            if epoch /= model.epoch then
                ( confirmWrite result model, Cmd.none )

            else
                let
                    ( state, command ) =
                        finishForm Forms.article ticket result model.editor

                    confirmed =
                        confirmWrite result model
                in
                ( { confirmed | editor = state, guard = LeaveGuard.setDirty "draft" (Form.isDirty state) model.guard }
                , Cmd.batch [ Cmd.map EditorMsg command, Result.map (\article -> Nav.pushUrl model.key (Route.href (Article article.slug))) result |> Result.withDefault Cmd.none ]
                )

        AccountMsg inner ->
            let
                ( state, command ) =
                    Form.update Forms.profile inner model.account
            in
            ( { model | account = state, guard = LeaveGuard.setDirty "draft" (Form.isDirty state) model.guard }, Cmd.map AccountMsg command )

        SaveAccount ->
            let
                attempt =
                    Form.submit Locale.default Forms.profile model.account
            in
            ( { model | account = attempt.state }, Cmd.batch [ Cmd.map AccountMsg attempt.cmd, attempt.request |> Maybe.map (\request -> Api.request "PUT" "/user" (Just (Forms.encodeProfile request.values)) Api.user (AccountSaved model.epoch request.ticket)) |> Maybe.withDefault Cmd.none ] )

        AccountSaved epoch ticket result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                let
                    ( state, command ) =
                        finishForm Forms.profile ticket result model.account

                    session =
                        case result of
                            Ok user ->
                                Remote.Loaded (Just user)

                            Err _ ->
                                model.session
                in
                ( { model | account = state, session = session, guard = LeaveGuard.setDirty "draft" (Form.isDirty state) model.guard }, Cmd.map AccountMsg command )

        ComposerMsg inner ->
            let
                ( state, command ) =
                    Form.update Forms.comment inner model.composer
            in
            ( { model | composer = state, guard = LeaveGuard.setDirty "draft" (Form.isDirty state) model.guard }, Cmd.map ComposerMsg command )

        PostComment ->
            case model.route of
                Article slug ->
                    let
                        attempt =
                            Form.submit Locale.default Forms.comment model.composer

                        next =
                            { model | composer = attempt.state }
                    in
                    case attempt.request of
                        Nothing ->
                            ( next, Cmd.map ComposerMsg attempt.cmd )

                        Just request ->
                            let
                                path =
                                    articlePath slug ++ "/comments"

                                body =
                                    E.object [ ( "comment", E.object [ ( "body", E.string request.values.body ) ] ) ]

                                ( keyed, key ) =
                                    writeKey path body next
                            in
                            ( keyed, Cmd.batch [ Cmd.map ComposerMsg attempt.cmd, Api.create key path body (D.field "comment" Api.comment) (CommentPosted model.epoch request.ticket) ] )

                _ ->
                    ( model, Cmd.none )

        CommentPosted epoch ticket result ->
            if epoch /= model.epoch then
                ( confirmWrite result model, Cmd.none )

            else
                let
                    ( state, command ) =
                        finishForm Forms.comment ticket result model.composer
                in
                case result of
                    Err _ ->
                        ( { model | composer = state }, Cmd.map ComposerMsg command )

                    Ok comment ->
                        ( { model | unconfirmed = Nothing, composer = Form.init Forms.comment, comments = Remote.map (\items -> items ++ [ comment ]) model.comments, guard = LeaveGuard.setDirty "draft" False model.guard, notice = Just ( Theme.Success, "Comment posted." ) }, Cmd.batch [ Cmd.map ComposerMsg command, Klar.focus "comments" NoOp ] )

        RegistrationMsg inner ->
            let
                ( state, command ) =
                    Form.update Forms.registration inner model.registration
            in
            ( { model | registration = state, guard = LeaveGuard.setDirty "draft" (Form.isDirty state) model.guard }, Cmd.map RegistrationMsg command )

        RegisterIdentity ->
            let
                attempt =
                    Form.submit Locale.default Forms.registration model.registration
            in
            case attempt.request of
                Nothing ->
                    ( { model | registration = attempt.state, authPending = False }, Cmd.map RegistrationMsg attempt.cmd )

                Just request ->
                    let
                        body =
                            E.object [ ( "user", E.object [ ( "username", E.string request.values.username ) ] ) ]

                        ( keyed, key ) =
                            writeKey "/users" body { model | registration = attempt.state, authPending = True }
                    in
                    ( keyed, Cmd.batch [ Cmd.map RegistrationMsg attempt.cmd, Api.create key "/users" body Api.user (Registered model.epoch request.ticket) ] )

        Registered epoch ticket result ->
            if epoch /= model.epoch then
                case result of
                    Ok user ->
                        enter model.route { model | session = Remote.Loaded (Just user), authPending = False, unconfirmed = Nothing }

                    Err error ->
                        ( showError error { model | authPending = False }, Cmd.none )

            else
                let
                    ( state, command ) =
                        finishForm Forms.registration ticket result model.registration

                    next =
                        { model | registration = state, authPending = False, guard = LeaveGuard.setDirty "draft" (Form.isDirty state) model.guard }
                in
                case result of
                    Ok user ->
                        ( { next | session = Remote.Loaded (Just user), unconfirmed = Nothing }, Cmd.batch [ Cmd.map RegistrationMsg command, Nav.pushUrl model.key (Route.href (Home Personal 1)) ] )

                    Err _ ->
                        ( next, Cmd.map RegistrationMsg command )

        AskDelete deletion opener ->
            if working model then
                ( model, Cmd.none )

            else
                let
                    ( confirm, command ) =
                        Confirm.open opener model.confirm
                in
                ( { model | deletion = Just deletion, confirm = confirm }, Cmd.map ConfirmMsg command )

        ConfirmMsg inner ->
            let
                ( confirm, command ) =
                    Confirm.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg command )

        CancelDelete ->
            if Confirm.isBusy model.confirm then
                ( model, Cmd.none )

            else
                let
                    ( confirm, command ) =
                        Confirm.close model.confirm
                in
                ( { model | confirm = confirm, deletion = Nothing }, Cmd.map ConfirmMsg command )

        ConfirmDelete ->
            case model.deletion of
                Nothing ->
                    ( model, Cmd.none )

                Just deletion ->
                    if Confirm.isBusy model.confirm then
                        ( model, Cmd.none )

                    else
                        let
                            path =
                                case deletion of
                                    DeleteArticle slug ->
                                        articlePath slug

                                    DeleteComment slug id ->
                                        articlePath slug ++ "/comments/" ++ String.fromInt id
                        in
                        ( { model | confirm = Confirm.setBusy model.confirm }, Api.request "DELETE" path Nothing Api.empty (Deleted model.epoch deletion) )

        Deleted epoch deletion result ->
            if epoch /= model.epoch then
                ( model, Cmd.none )

            else
                case result of
                    Err error ->
                        ( { model | confirm = Confirm.setFailed error.problem model.confirm }, Cmd.none )

                    Ok _ ->
                        let
                            ( confirm, command ) =
                                Confirm.close model.confirm

                            next =
                                { model | confirm = confirm, deletion = Nothing }
                        in
                        case deletion of
                            DeleteArticle _ ->
                                ( { next | guard = LeaveGuard.setDirty "draft" False model.guard }, Cmd.batch [ Cmd.map ConfirmMsg command, Nav.pushUrl model.key (Route.href (Home Global 1)) ] )

                            DeleteComment _ id ->
                                ( { next | comments = Remote.map (List.filter (\comment -> comment.id /= id)) model.comments, notice = Just ( Theme.Success, "Comment deleted." ) }, Cmd.map ConfirmMsg command )


view : Model -> Browser.Document Msg
view model =
    { title = pageTitle model ++ " · Conduit"
    , body =
        [ Klar.stylesheetFor model.settings
        , AppShell.view
            [ AppShell.state ShellMsg model.shell
            , AppShell.settings model.settings
            , AppShell.brand (AppShell.brandLink { name = "conduit", href = "#/", logo = Nothing })
            , AppShell.contentMaxWidth 1080
            , AppShell.pageTitle (pageTitle model)
            , AppShell.onStrayDrop NoOp
            , AppShell.actions
                [ navButton (Editor Nothing) "Write" model
                , navButton Login (currentUser model |> Maybe.map .username |> Maybe.withDefault "Try the demo") model
                , Button.view [ Button.small, Button.ghost, Button.onClick ToggleTheme, Button.ariaLabel "Toggle dark mode" ]
                    (if Settings.mode model.settings == Theme.Dark then
                        "Light"

                     else
                        "Dark"
                    )
                ]
            , AppShell.overlays
                [ LeaveGuard.view GuardMsg [] model.guard
                , Confirm.view ConfirmMsg
                    [ Confirm.tone Theme.Danger, Confirm.confirmLabel "Delete", Confirm.message "This removes the selected content from this local demo. This action cannot be undone.", Confirm.onConfirm ConfirmDelete, Confirm.onCancel CancelDelete ]
                    model.confirm
                    (case model.deletion of
                        Just (DeleteComment _ _) ->
                            "Delete comment?"

                        _ ->
                            "Delete article?"
                    )
                ]
            ]
            [ Layout.stack [ Layout.gap 6 ]
                [ Layout.row [ Layout.wrap, Layout.alignCenter, Layout.gap 3 ]
                    ([ Badge.view [ Badge.tone Theme.Primary ] "KLAR / REALWORLD"
                     , Text.caption "Elm · Go · SQLite"
                     , Layout.spacer
                     , routeLink (Home Global 1) "Explore"
                     ]
                        ++ (case currentUser model of
                                Just user ->
                                    [ routeLink (Profile user.username False 1) "Your profile", routeLink Settings "Settings" ]

                                Nothing ->
                                    []
                           )
                    )
                , PageHeader.view
                    [ PageHeader.title (pageTitle model)
                    , PageHeader.subtitle (subtitle model.route)
                    , PageHeader.actions
                        (if canRefresh model.route then
                            [ Button.view [ Button.small, Button.onClick Retry, Button.ariaDisabled (working model || readPending model) ] "Refresh" ]

                         else
                            []
                        )
                    ]
                , model.notice |> Maybe.map (\( tone, message ) -> Alert.view [ Alert.tone tone, Alert.onDismiss DismissNotice, Alert.polite ] message) |> Maybe.withDefault (Html.text "")
                , Layout.stack [] (RemoteView.view [ RemoteView.id "session", RemoteView.onRetry RetrySession, RemoteView.loadingLabel "Restoring demo session" ] model.session (\_ -> [ viewPage model ]))
                , Layout.divider
                , Layout.row [ Layout.wrap, Layout.gap 3 ] [ Text.strong "conduit", Text.caption "A local community of ideas. Built entirely with Klar components.", Layout.spacer, Badge.view [ Badge.outline ] "Demo identities · No passwords" ]
                ]
            ]
        ]
    }


canRefresh : Route -> Bool
canRefresh route =
    case route of
        Home _ _ ->
            True

        Profile _ _ _ ->
            True

        Article _ ->
            True

        _ ->
            False


pageTitle : Model -> String
pageTitle model =
    case model.route of
        Article _ ->
            Remote.toMaybe model.article |> Maybe.map .title |> Maybe.withDefault "Article"

        _ ->
            Route.title model.route


subtitle : Route -> String
subtitle route =
    case route of
        Home _ _ ->
            "Field notes on design, engineering, and the everyday craft of building things."

        Login ->
            "One click to start. These are shared local demo identities, with no password or real account."

        Register ->
            "Give your new local persona a name. No personal details or password are needed."

        Editor _ ->
            "A clear idea, a few good words, and something worth sharing."

        Settings ->
            "Make this demo profile your own. Changes are saved locally."

        _ ->
            ""


routeLink : Route -> String -> Html Msg
routeLink route label =
    Link.view [] (Link.internal (Route.href route)) label


navButton : Route -> String -> Model -> Html Msg
navButton route label model =
    Button.view [ Button.small, Button.ghost, Button.href (Link.internal (Route.href route)), Button.ariaDisabled (model.busy == "logout" || String.startsWith "login:" model.busy) ] label


viewPage : Model -> Html Msg
viewPage model =
    if model.authPending then
        Alert.view [ Alert.polite ] "Updating your demo session…"

    else
        case model.route of
            Home mode number ->
                viewHome model mode number

            Profile name favorites number ->
                viewProfile model name favorites number

            Article _ ->
                viewArticle model

            Editor slug ->
                if currentUser model == Nothing then
                    signInPrompt

                else
                    case slug of
                        Nothing ->
                            viewEditor model

                        Just _ ->
                            Layout.stack []
                                (RemoteView.view [ RemoteView.id "page-data", RemoteView.onRetry Retry ]
                                    model.article
                                    (\article ->
                                        if owns model article.author.username then
                                            [ viewEditor model ]

                                        else
                                            [ Alert.view [ Alert.tone Theme.Warning ] "Only the author can edit this article." ]
                                    )
                                )

            Settings ->
                if currentUser model == Nothing then
                    signInPrompt

                else
                    viewAccount model

            Login ->
                viewLogin model

            Register ->
                viewRegistration model

            NotFound ->
                EmptyState.view [ EmptyState.title "This page does not exist", EmptyState.actions [ routeLink (Home Global 1) "Back to the articles" ] ]


signInPrompt : Html Msg
signInPrompt =
    Card.view [ Card.title "Join the conversation" ] [ Text.paragraph "Choose a demo identity to write, follow authors, and keep a collection of favorites.", Button.view [ Button.primary, Button.href (Link.internal (Route.href Login)) ] "Choose a demo identity" ]


viewHome : Model -> FeedMode -> Int -> Html Msg
viewHome model mode number =
    Layout.stack [ Layout.gap 5 ]
        [ Layout.row [ Layout.wrap, Layout.gap 2 ]
            ([ feedTab (Home Global 1) (mode == Global) "Global feed", feedTab (Home Personal 1) (mode == Personal) "Your feed" ]
                ++ (case mode of
                        Tag tag ->
                            [ Badge.status Theme.Primary ("#" ++ tag), routeLink (Home Global 1) "Clear topic" ]

                        _ ->
                            []
                   )
            )
        , Card.view [ Card.sunken, Card.title "Explore topics", Card.headingLevel 2 ]
            (RemoteView.view [ RemoteView.id "topics", RemoteView.onRetry RetryTags ] model.tags (\tags -> [ Layout.row [ Layout.wrap, Layout.gap 2 ] (List.map (\tag -> Button.view [ Button.small, Button.ghost, Button.pressed (mode == Tag tag), Button.href (Link.internal (Route.href (Home (Tag tag) 1))) ] tag) tags) ]))
        , if mode == Personal && currentUser model == Nothing then
            signInPrompt

          else
            viewFeed model number
        ]


feedTab : Route -> Bool -> String -> Html Msg
feedTab route active label =
    Link.view [ Link.current active, Link.standalone ] (Link.internal (Route.href route)) label


viewFeed : Model -> Int -> Html Msg
viewFeed model number =
    let
        count =
            Remote.toMaybe model.feed |> Maybe.map .total |> Maybe.withDefault 0

        pending =
            Remote.isLoading model.feed || Remote.isRefreshing model.feed
    in
    Layout.stack [ Layout.gap 5 ]
        [ Layout.stack []
            (RemoteView.view [ RemoteView.id "page-data", RemoteView.onRetry Retry, RemoteView.settings model.settings, RemoteView.emptyState [ EmptyState.title "No articles here yet", EmptyState.description "Explore another topic, follow an author, or publish the first article.", EmptyState.actions [ routeLink (Home Global 1) "Explore articles", routeLink (Editor Nothing) "Write an article" ] ] ] model.feed (\feed -> List.map (articleCard model) feed.articles))
        , Pagination.view [ Pagination.id "article-pages", Pagination.onPage (Go << (\n -> Route.page n model.route)), Pagination.disabled (pending || working model), Pagination.rangeText (\first last total -> String.fromInt first ++ "–" ++ String.fromInt last ++ " of " ++ String.fromInt total ++ " articles") ] { page = number, pageSize = 6, total = count }
        ]


avatar : String -> String -> Html Msg
avatar name image =
    Avatar.view
        (Avatar.decorative
            :: (if image == "" then
                    []

                else
                    [ Avatar.image image ]
               )
        )
        name


authorLine : Api.Profile -> String -> Html Msg
authorLine author date =
    Layout.row [ Layout.gap 3, Layout.alignCenter ] [ avatar author.username author.image, Layout.stack [ Layout.gap 0 ] [ routeLink (Profile author.username False 1) author.username, Text.caption (String.left 10 date ++ " · UTC") ] ]


favoriteButton : Model -> Api.Article -> Html Msg
favoriteButton model article =
    Button.view
        [ Button.small
        , Button.pressed article.favorited
        , Button.onClick (Like article)
        , Button.ariaDisabled (working model || readPending model)
        , Button.loading (model.busy == "favorite:" ++ article.slug)
        , Button.ariaLabel
            ((if article.favorited then
                "Unfavorite "

              else
                "Favorite "
             )
                ++ article.title
            )
        ]
        ((if article.favorited then
            "Favorited · "

          else
            "Favorite · "
         )
            ++ String.fromInt article.favorites
        )


articleCard : Model -> Api.Article -> Html Msg
articleCard model article =
    Card.view []
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.justifyBetween, Layout.wrap, Layout.gap 3 ] [ authorLine article.author article.created, favoriteButton model article ]
            , Text.heading article.title
            , Text.paragraph article.description
            , Layout.row [ Layout.wrap, Layout.gap 2 ] (List.map (\tag -> Badge.view [ Badge.outline ] tag) article.tags ++ [ Layout.spacer, routeLink (Article article.slug) "Read article →" ])
            ]
        ]


followButton : Model -> Api.Profile -> Html Msg
followButton model profile =
    if owns model profile.username then
        routeLink Settings "Edit profile"

    else
        Button.view [ Button.small, Button.onClick (Follow profile), Button.pressed profile.following, Button.ariaDisabled (working model || readPending model), Button.loading (model.busy == "follow") ]
            ((if profile.following then
                "Unfollow "

              else
                "Follow "
             )
                ++ profile.username
            )


viewProfile : Model -> String -> Bool -> Int -> Html Msg
viewProfile model name favorites number =
    Layout.stack [ Layout.gap 6 ]
        [ Card.view [ Card.sunken ]
            (RemoteView.view [ RemoteView.id "profile", RemoteView.onRetry (RetryRegion "profile") ]
                model.profile
                (\profile ->
                    [ Layout.row [ Layout.wrap, Layout.gap 4, Layout.alignCenter ]
                        [ avatar profile.username profile.image
                        , Layout.stack [ Layout.gap 2, Layout.grow ]
                            [ Text.heading profile.username
                            , Text.paragraph
                                (if profile.bio == "" then
                                    "No bio yet."

                                 else
                                    profile.bio
                                )
                            ]
                        , followButton model profile
                        ]
                    ]
                )
            )
        , Layout.row [ Layout.gap 4 ] [ feedTab (Profile name False 1) (not favorites) "Articles", feedTab (Profile name True 1) favorites "Favorites" ]
        , viewFeed model number
        ]


viewArticle : Model -> Html Msg
viewArticle model =
    Layout.stack [ Layout.gap 6 ]
        [ Layout.stack []
            (RemoteView.view [ RemoteView.id "page-data", RemoteView.onRetry Retry, RemoteView.settings model.settings ]
                model.article
                (\article ->
                    [ Layout.row [ Layout.wrap, Layout.gap 3, Layout.alignCenter ] [ authorLine article.author article.created, Layout.spacer, followButton model article.author, favoriteButton model article ]
                    , Text.lead article.description
                    , Card.view [] [ Markdown.view [ Markdown.idPrefix "article-text", Markdown.headingOffset 1 ] article.body ]
                    , Layout.row [ Layout.wrap, Layout.gap 2 ] (List.map (\tag -> routeLink (Home (Tag tag) 1) ("#" ++ tag)) article.tags)
                    , if owns model article.author.username then
                        Layout.row [ Layout.gap 3 ] [ Button.view [ Button.href (Link.internal (Route.href (Editor (Just article.slug)))) ] "Edit article", Button.view [ Button.id "delete-article", Button.danger, Button.onClick (AskDelete (DeleteArticle article.slug) "delete-article"), Button.ariaDisabled (working model) ] "Delete article" ]

                      else
                        Html.text ""
                    ]
                )
            )
        , Text.heading "Discussion"
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "comments", RemoteView.onRetry (RetryRegion "comments"), RemoteView.settings model.settings, RemoteView.emptyState [ EmptyState.title "Start the conversation", EmptyState.description "No comments yet. Share a thought below." ] ] model.comments (List.map (viewComment model)))
        , if currentUser model == Nothing then
            signInPrompt

          else if Remote.toMaybe model.article == Nothing then
            Html.text ""

          else
            viewComposer model
        ]


viewComment : Model -> Api.Comment -> Html Msg
viewComment model comment =
    let
        opener =
            "delete-comment-" ++ String.fromInt comment.id

        slug =
            case model.route of
                Article value ->
                    value

                _ ->
                    ""
    in
    Card.view
        [ Card.footer
            [ authorLine comment.author comment.created
            , Layout.spacer
            , if owns model comment.author.username then
                Button.view [ Button.small, Button.ghost, Button.id opener, Button.onClick (AskDelete (DeleteComment slug comment.id) opener), Button.ariaDisabled (working model) ] "Delete comment"

              else
                Html.text ""
            ]
        ]
        [ Markdown.view [ Markdown.idPrefix ("comment-" ++ String.fromInt comment.id), Markdown.headingOffset 2 ] comment.body ]


viewEditor : Model -> Html Msg
viewEditor model =
    let
        bound =
            Form.bind Locale.default EditorMsg Forms.article model.editor

        fields =
            Forms.articleFields
    in
    Card.view []
        [ FormLayout.view [ FormLayout.id "article-form", FormLayout.onSubmit SaveArticle, FormLayout.saving (saving model.editor) ]
            [ Form.summary bound
            , Form.textInput bound fields.title [ TextInput.placeholder "Give your idea a clear title" ]
            , Form.textInput bound fields.description []
            , Form.markdownEditor bound fields.body [ MarkdownEditor.rows 14, MarkdownEditor.maxLength 100000, MarkdownEditor.syntaxHelp ]
            , Form.tagInput bound fields.tags []
            , FormLayout.unsavedFlag [] (Form.isDirty model.editor)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry SaveArticle ] (Form.submission model.editor)
                , Layout.spacer
                , Button.view [ Button.primary, Button.submit, Button.loading (saving model.editor) ]
                    (case model.route of
                        Editor (Just _) ->
                            "Save article"

                        _ ->
                            "Publish article"
                    )
                ]
            ]
        ]


viewAccount : Model -> Html Msg
viewAccount model =
    let
        bound =
            Form.bind Locale.default AccountMsg Forms.profile model.account

        fields =
            Forms.profileFields
    in
    Layout.container [ Layout.maxWidth 680 ]
        [ Card.view []
            [ FormLayout.view [ FormLayout.id "settings-form", FormLayout.onSubmit SaveAccount, FormLayout.saving (saving model.account) ]
                [ Form.summary bound
                , Form.textInput bound fields.username []
                , Form.textInput bound fields.email [ TextInput.email ]
                , Form.textArea bound fields.bio [ TextArea.rows 5 ]
                , Form.textInput bound fields.image [ TextInput.url ]
                , FormLayout.unsavedFlag [] (Form.isDirty model.account)
                , FormLayout.actions [ Submission.view [ FormLayout.onRetry SaveAccount ] (Form.submission model.account), Layout.spacer, Button.view [ Button.primary, Button.submit, Button.loading (saving model.account) ] "Save settings" ]
                ]
            ]
        , Button.view [ Button.danger, Button.onClick SignOut, Button.loading (model.busy == "logout"), Button.ariaDisabled (working model) ] "Sign out"
        ]


viewComposer : Model -> Html Msg
viewComposer model =
    let
        bound =
            Form.bind Locale.default ComposerMsg Forms.comment model.composer
    in
    -- KLAR GAP: CommentThread offers replies and plain author names. RealWorld
    -- needs flat comments and profile links; compose the public form/card APIs.
    Card.view []
        [ FormLayout.view [ FormLayout.id "comment-form", FormLayout.onSubmit PostComment, FormLayout.saving (saving model.composer) ]
            [ Form.summary bound
            , Form.textArea bound Forms.commentFields.body [ TextArea.rows 4, TextArea.hint "Markdown is supported. Keep it thoughtful." ]
            , FormLayout.actions [ Submission.view [ FormLayout.onRetry PostComment ] (Form.submission model.composer), Layout.spacer, Button.view [ Button.primary, Button.submit, Button.loading (saving model.composer), Button.ariaDisabled (Remote.isRefreshing model.comments || Remote.isLoading model.comments) ] "Post comment" ]
            ]
        ]


viewLogin : Model -> Html Msg
viewLogin model =
    Layout.stack [ Layout.gap 5 ]
        [ Alert.view [ Alert.tone Theme.Info ] "Everything stays in this local SQLite database. Anyone using this demo can choose any identity. Please use fictional details."
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "page-data", RemoteView.onRetry Retry ] model.identities (\profiles -> [ Layout.grid [ Layout.minColumn 250, Layout.gap 4 ] (List.map (\profile -> Card.view [] [ Layout.stack [ Layout.gap 4 ] [ avatar profile.username profile.image, Text.heading profile.username, Text.paragraph profile.bio, Button.view [ Button.primary, Button.block, Button.onClick (SignIn profile.username), Button.loading (model.busy == "login:" ++ profile.username), Button.ariaDisabled (working model) ] ("Continue as " ++ profile.username) ] ]) profiles) ]))
        , Layout.row [ Layout.wrap, Layout.gap 3 ] [ Text.secondary "Want a fresh start?", routeLink Register "Create another demo identity", Layout.spacer, routeLink (Home Global 1) "Keep browsing" ]
        ]


viewRegistration : Model -> Html Msg
viewRegistration model =
    let
        bound =
            Form.bind Locale.default RegistrationMsg Forms.registration model.registration
    in
    Layout.container [ Layout.maxWidth 580 ]
        [ Card.view []
            [ FormLayout.view [ FormLayout.id "registration-form", FormLayout.onSubmit RegisterIdentity, FormLayout.saving (saving model.registration) ]
                [ Form.summary bound
                , Form.textInput bound Forms.registrationFields.username []
                , FormLayout.actions [ Submission.view [ FormLayout.onRetry RegisterIdentity ] (Form.submission model.registration), Layout.spacer, Button.view [ Button.primary, Button.submit, Button.loading (saving model.registration) ] "Create demo identity" ]
                ]
            ]
        , routeLink Login "Choose an existing identity"
        ]
