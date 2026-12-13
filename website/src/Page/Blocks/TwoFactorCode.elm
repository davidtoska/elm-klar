module Page.Blocks.TwoFactorCode exposing (Model, Msg, init, update, view)

{-| The second step of a sign-in: a six-digit code from an authenticator app or a
text message. The code is checked the moment the last box is filled. A wrong code
empties the boxes, shows why and puts focus back in the first box. A right one
replaces the form with a result that takes focus. "Resend code" waits 30 seconds
between sends.
-}

import Html exposing (Html)
import Klar
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form.Layout as FormLayout
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PinInput as PinInput
import Klar.Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Klar.Text as Text
import Process
import Task


type alias Model =
    { code : PinInput.State
    , checking : Bool
    , problem : Maybe String
    , verified : Bool

    -- seconds until "Resend code" works again, and a counter that drops
    -- the ticks of an earlier countdown
    , cooldown : Int
    , countdown : Int
    , resent : Bool
    }


init : Model
init =
    { code = PinInput.init "two-factor-code"
    , checking = False
    , problem = Nothing
    , verified = False
    , cooldown = 0
    , countdown = 0
    , resent = False
    }


type Msg
    = CodeMsg PinInput.Msg
    | Checked String
    | Resend
    | Tick Int
    | StartOver
    | NoOp


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        CodeMsg inner ->
            let
                ( code, cmd ) =
                    PinInput.update inner model.code
            in
            case ( PinInput.value model.code, PinInput.value code ) of
                ( Nothing, Just entered ) ->
                    -- the last box was just filled: check the code at once
                    ( { model | code = code, checking = True, problem = Nothing }
                    , Cmd.batch [ Cmd.map CodeMsg cmd, checkCode entered ]
                    )

                _ ->
                    ( { model | code = code }, Cmd.map CodeMsg cmd )

        Checked entered ->
            if entered == rightCode then
                ( { model | checking = False, verified = True }, Klar.focus "two-factor-done" NoOp )

            else
                ( { model
                    | checking = False
                    , code = PinInput.clear model.code
                    , problem = Just "That code is wrong or has expired. Try again with the newest code."
                  }
                , Klar.focus "two-factor-code" NoOp
                )

        Resend ->
            if model.cooldown > 0 then
                ( model, Cmd.none )

            else
                let
                    countdown =
                        model.countdown + 1
                in
                ( { model | cooldown = 30, countdown = countdown, resent = True }, tick countdown )

        Tick countdown ->
            if countdown /= model.countdown || model.cooldown <= 0 then
                ( model, Cmd.none )

            else if model.cooldown == 1 then
                ( { model | cooldown = 0 }, Cmd.none )

            else
                ( { model | cooldown = model.cooldown - 1 }, tick countdown )

        StartOver ->
            ( init, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


{-| The code this stand-in server accepts. A real application sends the code to
its server and never knows the right one.
-}
rightCode : String
rightCode =
    "246810"


{-| Stands in for the request that checks the code.
-}
checkCode : String -> Cmd Msg
checkCode entered =
    Process.sleep 700 |> Task.perform (\_ -> Checked entered)


tick : Int -> Cmd Msg
tick countdown =
    Process.sleep 1000 |> Task.perform (\_ -> Tick countdown)


view : Settings -> Model -> Html Msg
view settings model =
    Layout.container [ Layout.maxWidth 420 ]
        [ Card.view [ Card.title "Two-factor code", Card.headingLevel 3 ]
            [ if model.verified then
                StatusPage.view
                    [ StatusPage.id "two-factor-done"
                    , StatusPage.headingLevel 4
                    , StatusPage.title "You are signed in"
                    , StatusPage.description "The code was right. This device is now signed in."
                    , StatusPage.actions [ Button.view [ Button.ghost, Button.onClick StartOver ] "Try the block again" ]
                    , StatusPage.settings settings
                    ]
                    StatusPage.success

              else
                FormLayout.view [ FormLayout.id "two-factor-form", FormLayout.stacked, FormLayout.settings settings ]
                    [ PinInput.view CodeMsg
                        [ PinInput.label "Code from your authenticator app"
                        , PinInput.hint "Open the app and type the six digits it shows. In this example the right code is 246810."
                        , PinInput.errorMaybe model.problem
                        , PinInput.disabled model.checking
                        , PinInput.required
                        , PinInput.settings settings
                        ]
                        model.code
                    , if model.checking then
                        Text.secondary "Checking the code ..."

                      else if model.resent && model.cooldown > 0 then
                        Text.secondary "A new code is on its way by text message."

                      else
                        Html.text ""
                    , Button.view
                        [ Button.ghost
                        , Button.small
                        , Button.onClick Resend
                        , Button.disabled (model.cooldown > 0 || model.checking)
                        , Button.settings settings
                        ]
                        (if model.cooldown > 0 then
                            "Resend code in " ++ String.fromInt model.cooldown ++ " s"

                         else
                            "Resend code"
                        )
                    , Link.view [ Link.settings settings ] (Link.internal "#/blocks/sign-in") "Use another way to sign in"
                    ]
            ]
        ]
