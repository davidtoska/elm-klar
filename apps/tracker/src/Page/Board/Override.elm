module Page.Board.Override exposing (Ask, view)

{-| The question a lead gets when a move goes into a full column: a reason, and then the move anyway.
-}

import Copy.Board as T
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as KText
import Klar.TextInput as TextInput
import Page.Board.Data exposing (Loaded, Req, firstOf)


type alias Ask =
    { req : Req, text : String, problem : Maybe String }


view : Settings -> { onModal : Modal.Msg -> msg, onInput : String -> msg, onSubmit : msg } -> Modal.State -> Remote Loaded -> Maybe Ask -> Overlay msg
view settings on modal data asked =
    let
        l =
            Settings.locale settings

        question =
            Maybe.map2 (\ask loaded -> firstOf (\m -> m.key == ask.req.target) loaded.metas) asked (Remote.toMaybe data)
                |> Maybe.andThen identity
                |> Maybe.map (\m -> T.overrideQuestion l m.name (Maybe.withDefault 0 m.limit))
                |> Maybe.withDefault ""
    in
    Modal.view on.onModal
        [ Modal.settings settings
        , Modal.footer
            [ Button.view [ Button.id "board-override-submit", Button.primary, Button.onClick on.onSubmit, Button.settings settings ] (T.moveAnyway l) ]
        ]
        modal
        (T.overrideTitle l)
        [ Layout.stack [ Layout.gap 3 ]
            [ KText.paragraph question
            , TextInput.view
                [ TextInput.id "board-override-reason"
                , TextInput.label (T.reasonLabel l)
                , TextInput.value (Maybe.map .text asked |> Maybe.withDefault "")
                , TextInput.onInput on.onInput
                , TextInput.onEnter on.onSubmit
                , TextInput.errorMaybe (Maybe.andThen .problem asked)
                , TextInput.settings settings
                ]
            ]
        ]
