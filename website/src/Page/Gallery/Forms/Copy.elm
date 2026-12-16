module Page.Gallery.Forms.Copy exposing (Model, Msg, init, sections, update)

{-| The section of the forms page for a read-only text with a Copy button.
-}

import Html exposing (Html)
import Klar.CopyField as CopyField
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Page.Gallery.Forms.Common exposing (grid)
import Showcase.Clipboard exposing (copyToClipboard)
import Showcase.Config as Config
import Showcase.Doc as Doc



-- MODEL


type alias Model =
    { acceptLink : CopyField.State
    , orderReference : CopyField.State
    }


init : Model
init =
    { acceptLink = CopyField.init "copy-accept-link"
    , orderReference = CopyField.init "copy-order-reference"
    }


type Msg
    = AcceptLinkMsg CopyField.Msg
    | OrderReferenceMsg CopyField.Msg


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        AcceptLinkMsg inner ->
            let
                ( acceptLink, cmd ) =
                    CopyField.update copyToClipboard inner model.acceptLink
            in
            ( { model | acceptLink = acceptLink }, Cmd.map AcceptLinkMsg cmd )

        OrderReferenceMsg inner ->
            let
                ( orderReference, cmd ) =
                    CopyField.update copyToClipboard inner model.orderReference
            in
            ( { model | orderReference = orderReference }, Cmd.map OrderReferenceMsg cmd )



-- VIEW


sections : Config.Config -> Locale -> Model -> List (Html Msg)
sections playground lang model =
    [ copyFields playground lang model ]


copyFields : Config.Config -> Locale -> Model -> Html Msg
copyFields playground lang model =
    let
        settings =
            Settings.withLocale lang Settings.default
    in
    Doc.configuredSection playground
        [ "CopyField" ]
        "Copy field"
        "A read-only text with a Copy button, for a link or a reference the person pastes somewhere else. The button copies through the application's port (a package has no JavaScript; this page's port is one line in index.html), then says \"Copied\" for two seconds and screen readers hear it. A press in the text from outside selects all of it (once inside, the mouse selects as usual), the button is described by the field's label, and the browser's own copy (Ctrl+C, Cmd+C) works with or without the port and is announced too. Tab reaches the text, then the button."
        [ Doc.configuredExample playground
            [ "CopyField" ]
            { title = "An invitation's accept link"
            , description = Just "Press Copy and paste the link somewhere. Then click in the text from outside and press Ctrl+C (Cmd+C on a Mac)."
            , code = Just """port copyToClipboard : String -> Cmd msg

-- update
AcceptLinkMsg inner ->
    let
        ( acceptLink, cmd ) =
            CopyField.update copyToClipboard inner model.acceptLink
    in
    ( { model | acceptLink = acceptLink }, Cmd.map AcceptLinkMsg cmd )

-- view
CopyField.view AcceptLinkMsg
    [ CopyField.label "Accept link"
    , CopyField.hint "Send it to the person you invited. It works once."
    , CopyField.settings model.settings
    ]
    invitation.acceptUrl
    model.acceptLink

// JavaScript, after Elm.Main.init
app.ports.copyToClipboard?.subscribe(text => navigator.clipboard?.writeText(text));"""
            }
            (grid playground
                300
                [ CopyField.view AcceptLinkMsg
                    [ CopyField.label "Accept link"
                    , CopyField.hint "Send it to the person you invited. It works once."
                    , CopyField.settings settings
                    ]
                    "https://example.com/invitations/7f3a9c2e-41d0-4b8a-9e15-0c6d2f8b7a31/accept"
                    model.acceptLink
                , CopyField.view OrderReferenceMsg
                    [ CopyField.label "Order reference"
                    , CopyField.settings settings
                    ]
                    "ORD-2026-104233"
                    model.orderReference
                ]
            )
        ]
