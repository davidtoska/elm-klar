module Page.SsoLogin exposing (Model, Msg, init, load, signedInView, update, view)

{-| The simulated identity provider (`/sso/{slug}`, E7): drawn without the shell and labelled as a
simulation. It lists three members; choosing one signs that member in.
-}

import Api
import Api.Session
import Api.Sso as Sso exposing (Provider)
import Copy
import Copy.Sso as Texts
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Url


type alias Model =
    { slug : String
    , provider : Remote Provider
    , submitting : Bool
    , failure : Maybe Api.Failure
    }


type Msg
    = Got String (Result Api.Failure Provider)
    | Retry
    | Choose Int
    | SignedIn (Result Api.Failure Api.Session.Session)


init : String -> Model
init slug =
    { slug = slug, provider = Remote.Loading, submitting = False, failure = Nothing }


path : String -> String
path slug =
    "/api/sso/" ++ Url.percentEncode slug


load : Settings -> String -> Cmd Msg
load settings slug =
    Api.request
        { locale = Settings.locale settings
        , method = "GET"
        , path = path slug
        , key = ""
        , body = Nothing
        , decoder = Sso.providerDecoder
        , toMsg = Got slug
        }


{-| The session the provider vouched for is the third part.
-}
update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Maybe Api.Session.Session )
update settings msg model =
    case msg of
        Got slug result ->
            if slug /= model.slug then
                ( model, Cmd.none, Nothing )

            else
                ( { model | provider = Remote.settle model.provider (Result.mapError Api.toProblem result) }, Cmd.none, Nothing )

        Retry ->
            ( { model | provider = Remote.refresh model.provider }, load settings model.slug, Nothing )

        Choose id ->
            if model.submitting then
                ( model, Cmd.none, Nothing )

            else
                ( { model | submitting = True, failure = Nothing }
                , Api.request
                    { locale = Settings.locale settings
                    , method = "POST"
                    , path = path model.slug
                    , key = "sso"
                    , body = Just (Encode.object [ ( "memberId", Encode.int id ) ])
                    , decoder = Api.Session.sessionDecoder
                    , toMsg = SignedIn
                    }
                , Nothing
                )

        SignedIn (Ok session) ->
            ( { model | submitting = False }, Cmd.none, Just session )

        SignedIn (Err failure) ->
            ( { model | submitting = False, failure = Just failure }, Cmd.none, Nothing )


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        missing =
            case model.provider of
                Remote.Failed problem ->
                    Remote.kind problem == Remote.notFound

                _ ->
                    False
    in
    if missing then
        StatusPage.view
            [ StatusPage.title (Texts.providerGoneTitle locale)
            , StatusPage.description (Texts.providerGone locale)
            , StatusPage.actions [ Button.view [ Button.primary, Button.href (Link.internal (Route.href Route.SignIn)), Button.settings settings ] (Copy.signIn locale) ]
            , StatusPage.id "sso-gone"
            , StatusPage.standalone
            , StatusPage.settings settings
            ]
            StatusPage.pageNotFound

    else
        Layout.container [ Layout.maxWidth 460, Layout.padding 6 ]
            [ Layout.stack [ Layout.gap 4 ]
                (Text.title (Texts.providerTitle locale)
                    :: RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings settings ] model.provider (members settings model)
                )
            ]


members : Settings -> Model -> Provider -> List (Html Msg)
members settings model provider =
    let
        locale =
            Settings.locale settings
    in
    [ Text.paragraph (Texts.providerIntro locale provider.tenantName)
    , case model.failure of
        Just failure ->
            Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.signInFailed locale), Alert.settings settings ] failure.message

        Nothing ->
            Html.text ""
    , Card.view [ Card.title (Texts.chooseMember locale), Card.headingLevel 2, Card.id "sso-members" ]
        [ ListItem.list [ ListItem.ariaLabel (Texts.chooseMember locale), ListItem.settings settings ]
            (List.map
                (\person ->
                    ListItem.view [ ListItem.avatar person.name, ListItem.secondary person.email, ListItem.onClick (Choose person.id) ] person.name
                )
                provider.members
            )
        ]
    , Layout.row [] [ Link.view [ Link.settings settings ] (Link.internal (Route.href Route.SignIn)) (Texts.usePassword locale) ]
    ]


{-| A person who is signed in meets the page: sign out first.
-}
signedInView : Settings -> msg -> Html msg
signedInView settings signOut =
    let
        locale =
            Settings.locale settings
    in
    StatusPage.view
        [ StatusPage.title (Copy.signOut locale)
        , StatusPage.description (Texts.signedIn locale)
        , StatusPage.actions
            [ Button.view [ Button.primary, Button.id "sso-sign-out", Button.onClick signOut, Button.settings settings ] (Copy.signOut locale)
            , Button.view [ Button.secondary, Button.href (Link.internal (Route.href Route.Home)), Button.settings settings ] (Copy.appName locale)
            ]
        , StatusPage.standalone
        , StatusPage.settings settings
        ]
        StatusPage.forbidden
