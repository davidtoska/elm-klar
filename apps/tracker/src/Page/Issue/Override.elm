module Page.Issue.Override exposing (ask, overlay, update)

{-| A status change the server refuses with 409 `wipLimitReached` opens, for a lead, the same reason
dialog as the board's: "In review is at its limit of 5. Move anyway?" and a reason that goes to the
audit log. Anyone else sees the server's sentence under the control.
-}

import Api.Issues
import Context exposing (Context, Out)
import Copy.Board as T
import Copy.Failure
import Dict
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Text as KText
import Klar.TextInput as TextInput
import Page.Issue.Types exposing (Change, Model, Msg(..), Save(..))


{-| Open the dialog for a status change the server refused over the limit.
-}
ask : Context -> Change -> Remote.Problem -> Model -> ( Model, Cmd Msg, List Out )
ask ctx change problem model =
    let
        l =
            Settings.locale ctx.settings

        question =
            T.moveAnywayQuestion l (Dict.get "status" (KlarApi.fields problem) |> Maybe.withDefault (Copy.Failure.message l problem))

        ( modal, cmd ) =
            Modal.open "" model.wipModal
    in
    ( { model
        | wipAsk = Just { change = change, question = question, text = "", problem = Nothing }
        , wipModal = modal
        , saves = Dict.remove change.field model.saves
      }
    , Cmd.map WipModalMsg cmd
    , []
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        WipInput text ->
            ( { model | wipAsk = Maybe.map (\a -> { a | text = text, problem = Nothing }) model.wipAsk }, Cmd.none )

        WipModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.wipModal
            in
            ( { model
                | wipModal = modal
                , wipAsk =
                    if Modal.isOpen modal then
                        model.wipAsk

                    else
                        Nothing
              }
            , Cmd.map WipModalMsg cmd
            )

        WipSubmit ->
            case ( model.wipAsk, Remote.toMaybe model.detail ) of
                ( Just a, Just d ) ->
                    if String.length (String.trim a.text) < 3 then
                        ( { model | wipAsk = Just { a | problem = Just (T.reasonShort l) } }, Klar.focus "issue-wip-reason" NoFocus )

                    else
                        let
                            ( modal, close ) =
                                Modal.close model.wipModal

                            ( sent, cmd ) =
                                { model
                                    | wipAsk = Nothing
                                    , wipModal = modal
                                    , saves = Dict.insert a.change.field Saving model.saves
                                    , changes = Dict.insert a.change.field a.change model.changes
                                }
                                    |> Api.Issues.patchOverride d.issue.id d.issue.version ( a.change.field, a.change.value ) (String.trim a.text) (Saved model.generation a.change)
                        in
                        ( sent
                        , Cmd.batch
                            [ cmd
                            , Cmd.map WipModalMsg close
                            ]
                        )

                _ ->
                    ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


overlay : Context -> Model -> Overlay Msg
overlay ctx model =
    let
        l =
            Settings.locale ctx.settings

        a =
            model.wipAsk
    in
    Modal.view WipModalMsg
        [ Modal.settings ctx.settings
        , Modal.footer
            [ Button.view [ Button.id "issue-wip-submit", Button.primary, Button.onClick WipSubmit, Button.settings ctx.settings ] (T.moveAnyway l) ]
        ]
        model.wipModal
        (T.overrideTitle l)
        [ Layout.stack [ Layout.gap 3 ]
            [ KText.paragraph (Maybe.map .question a |> Maybe.withDefault "")
            , TextInput.view
                [ TextInput.id "issue-wip-reason"
                , TextInput.label (T.reasonLabel l)
                , TextInput.value (Maybe.map .text a |> Maybe.withDefault "")
                , TextInput.onInput WipInput
                , TextInput.onEnter WipSubmit
                , TextInput.errorMaybe (Maybe.andThen .problem a)
                , TextInput.settings ctx.settings
                ]
            ]
        ]
