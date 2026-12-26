module Frame exposing (context, parts, signedOutPage)

{-| What Main draws around a page: which header, body and overlays are shown for the route, and the signed-out page. Moved out of Main to keep it small; behaviour unchanged.
-}

import Api exposing (Session)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Toast as Toast
import Page.Settings as SettingsPage
import Page.SignIn as SignIn
import Pages
import Pages.View as PagesView
import Route exposing (Route)
import Shell


context : Session -> Settings -> String -> Context
context session settings seed =
    { settings = settings
    , user = session.user
    , can = \permission -> List.member permission session.permissions
    , keySeed = seed
    , teams = session.teams
    , services = session.services
    , tags = session.tags
    }


{-| The page, a fixed screen or the settings page for the route, mapped into the app's message type.
-}
parts :
    { page : Pages.Msg -> msg, settings : SettingsPage.Msg -> msg }
    -> Context
    -> Route
    -> Pages.Page
    -> { header : Html msg, body : Html msg, overlays : List (Overlay msg) }
parts tags ctx route page =
    case ( PagesView.fixed ctx route, PagesView.view ctx page, route ) of
        ( Just fixed, _, _ ) ->
            Shell.plain fixed

        ( _, Just shown, _ ) ->
            Shell.mapParts tags.page shown

        ( _, _, Route.Settings ) ->
            Shell.plain { header = Html.map tags.settings (SettingsPage.view ctx.settings).header, body = Html.map tags.settings (SettingsPage.view ctx.settings).body }

        _ ->
            { header = Html.text "", body = Html.text "", overlays = [] }


signedOutPage : (SignIn.Msg -> msg) -> (Toast.Msg -> msg) -> Settings -> Toast.State msg -> SignIn.Model -> Html msg
signedOutPage signInMsg toastMsg settings toasts state =
    Overlay.host
        { attributes = []
        , page = [ Settings.scope settings [ Html.map signInMsg (SignIn.view settings state) ] ]
        , overlays = [ Toast.view toastMsg [ Toast.settings settings ] toasts ]
        }
