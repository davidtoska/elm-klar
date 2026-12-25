module Page.AcceptInvitation exposing (Model, Msg, init, load, signedInView, update, view)

{-| The accept page of an invitation, drawn without the shell: the person has no account yet. A
valid token shows the organisation, the role and the inviter with a form (name, a password of
10 or more characters, repeated); a used, expired, withdrawn or unknown token shows a status
page with its own reason, and an unknown one says only that the link is not valid. A person who
is signed in is asked to sign out first.
-}

import Api
import Api.Invitations as Invitations exposing (Preview)
import Api.Session
import Copy
import Copy.Invitations as Texts
import Html exposing (Html)
import Html.Events
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Url


type alias Model =
    { token : String
    , preview : Remote Preview
    , name : String
    , password : PasswordInput.State
    , repeat : PasswordInput.State
    , submitting : Bool
    , failure : Maybe Api.Failure
    , mismatch : Bool
    }


type Msg
    = GotPreview String (Result Api.Failure Preview)
    | Retry
    | NameChanged String
    | PasswordMsg PasswordInput.Msg
    | RepeatMsg PasswordInput.Msg
    | Submit
    | Got (Result Api.Failure Api.Session.Session)
    | Ignored


init : String -> Model
init token =
    { token = token
    , preview = Remote.Loading
    , name = ""
    , password = PasswordInput.init "accept-password"
    , repeat = PasswordInput.init "accept-repeat"
    , submitting = False
    , failure = Nothing
    , mismatch = False
    }


path : String -> String
path token =
    "/api/invitations/accept/" ++ Url.percentEncode token


{-| Ask what the token is. Nothing here needs a session.
-}
load : Settings -> String -> Cmd Msg
load settings token =
    Api.request
        { locale = Settings.locale settings
        , method = "GET"
        , path = path token
        , key = ""
        , body = Nothing
        , decoder = Invitations.previewDecoder
        , toMsg = GotPreview token
        }


{-| The session the accept answered with is the third part.
-}
update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Maybe Api.Session.Session )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        GotPreview token result ->
            if token /= model.token then
                ( model, Cmd.none, Nothing )

            else
                ( { model | preview = Remote.settle model.preview (Result.mapError Api.toProblem result) }, Cmd.none, Nothing )

        Retry ->
            ( { model | preview = Remote.refresh model.preview }, load settings model.token, Nothing )

        NameChanged name ->
            ( { model | name = name }, Cmd.none, Nothing )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, Nothing )

        RepeatMsg inner ->
            let
                ( repeat, cmd ) =
                    PasswordInput.update inner model.repeat
            in
            ( { model | repeat = repeat }, Cmd.map RepeatMsg cmd, Nothing )

        Submit ->
            if model.submitting then
                ( model, Cmd.none, Nothing )

            else if PasswordInput.value model.password /= PasswordInput.value model.repeat then
                ( { model | mismatch = True, failure = Nothing }, Klar.focus "accept-repeat" Ignored, Nothing )

            else
                ( { model | submitting = True, failure = Nothing, mismatch = False }
                , Api.request
                    { locale = locale
                    , method = "POST"
                    , path = path model.token
                    , key = "accept"
                    , body =
                        Just
                            (Encode.object
                                [ ( "name", Encode.string model.name )
                                , ( "password", Encode.string (PasswordInput.value model.password) )
                                ]
                            )
                    , decoder = Api.Session.sessionDecoder
                    , toMsg = Got
                    }
                , Nothing
                )

        Got (Ok session) ->
            ( { model | submitting = False }, Cmd.none, Just session )

        Got (Err failure) ->
            let
                refused =
                    List.member failure.code [ "invitationUsed", "invitationExpired", "invitationRevoked", "notFound" ]

                state =
                    case failure.code of
                        "invitationUsed" ->
                            "accepted"

                        "invitationExpired" ->
                            "expired"

                        "invitationRevoked" ->
                            "revoked"

                        _ ->
                            "unknown"
            in
            if refused then
                ( { model | submitting = False, preview = Remote.settle model.preview (Ok { state = state, tenantName = "", roleName = "", inviterName = inviterOf model, email = "" }) }
                , Cmd.none
                , Nothing
                )

            else
                ( { model | submitting = False, failure = Just failure, password = PasswordInput.clear model.password, repeat = PasswordInput.clear model.repeat }
                , Klar.focus
                    (if Api.fieldMessage "name" failure == Nothing then
                        "accept-password"

                     else
                        "accept-name"
                    )
                    Ignored
                , Nothing
                )

        Ignored ->
            ( model, Cmd.none, Nothing )


inviterOf : Model -> String
inviterOf model =
    Remote.toMaybe model.preview |> Maybe.map .inviterName |> Maybe.withDefault ""


frame : Settings -> List (Html msg) -> Html msg
frame settings content =
    Layout.container [ Layout.maxWidth 460, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 4 ]
            (Text.title (Copy.appName (Settings.locale settings)) :: content)
        ]


view : Settings -> Model -> Html Msg
view settings model =
    case Remote.toMaybe model.preview of
        Just preview ->
            if preview.state == "valid" then
                frame settings [ form settings model preview ]

            else
                refusal settings preview

        Nothing ->
            frame settings (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings settings ] model.preview (\_ -> []))


{-| A refused token: its own reason; an unknown token says only that the link is not valid.
-}
refusal : Settings -> Preview -> Html Msg
refusal settings preview =
    let
        locale =
            Settings.locale settings

        known =
            preview.state /= "unknown"
    in
    StatusPage.view
        [ StatusPage.title (Texts.invalidTitle locale preview.state)
        , StatusPage.description
            (if known then
                Texts.stateText locale preview.state
                    ++ (if preview.state == "accepted" || String.isEmpty preview.inviterName then
                            ""

                        else
                            " " ++ Texts.askFor locale preview.inviterName
                       )

             else
                Texts.unknownText locale
            )
        , StatusPage.id "accept-refused"
        , StatusPage.standalone
        , StatusPage.settings settings
        ]
        StatusPage.forbidden


form : Settings -> Model -> Preview -> Html Msg
form settings model preview =
    let
        locale =
            Settings.locale settings

        fieldError name =
            model.failure |> Maybe.andThen (Api.fieldMessage name)
    in
    Card.view [ Card.title (Texts.acceptTitle locale), Card.id "accept-card" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph (Texts.acceptIntro locale preview.tenantName (Copy.tenantRoleName locale preview.roleName) preview.inviterName)
            , Text.secondary (Texts.acceptedAs locale preview.email)
            , case model.failure of
                Just failure ->
                    if List.isEmpty (List.filterMap (\n -> fieldError n) [ "name", "password" ]) then
                        Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] failure.message

                    else
                        Html.text ""

                Nothing ->
                    Html.text ""
            , Html.form [ Html.Events.onSubmit Submit ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ TextInput.view
                        [ TextInput.id "accept-name"
                        , TextInput.label (Texts.nameLabel locale)
                        , TextInput.autocomplete "name"
                        , TextInput.autofocus
                        , TextInput.required
                        , TextInput.value model.name
                        , TextInput.onInput NameChanged
                        , TextInput.errorMaybe (fieldError "name")
                        , TextInput.settings settings
                        ]
                    , PasswordInput.view PasswordMsg
                        [ PasswordInput.label (Texts.passwordLabel locale)
                        , PasswordInput.newPassword
                        , PasswordInput.hint (Texts.passwordHint locale)
                        , PasswordInput.required
                        , PasswordInput.errorMaybe (fieldError "password")
                        , PasswordInput.settings settings
                        ]
                        model.password
                    , PasswordInput.view RepeatMsg
                        [ PasswordInput.label (Texts.repeatLabel locale)
                        , PasswordInput.newPassword
                        , PasswordInput.required
                        , PasswordInput.errorMaybe
                            (if model.mismatch then
                                Just (Texts.repeatMismatch locale)

                             else
                                Nothing
                            )
                        , PasswordInput.onEnter Submit
                        , PasswordInput.settings settings
                        ]
                        model.repeat
                    , Button.view
                        [ Button.primary
                        , Button.submit
                        , Button.loading model.submitting
                        , Button.id "accept-submit"
                        , Button.settings settings
                        ]
                        (Texts.acceptAction locale)
                    ]
                ]
            ]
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
        [ StatusPage.title (Texts.signOutFirst locale)
        , StatusPage.description (Texts.signOutFirstText locale)
        , StatusPage.actions [ Button.view [ Button.primary, Button.id "accept-sign-out", Button.onClick signOut, Button.settings settings ] (Copy.signOut locale) ]
        , StatusPage.standalone
        , StatusPage.settings settings
        ]
        StatusPage.forbidden
