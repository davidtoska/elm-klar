module Ui.ReportProblem exposing (Model, Msg, failure, focus, init, sent, update, view)

{-| "Report a problem" on a route that is out (plan 5.4, D2): a button that opens a small form in
place, on the driver's run sheet and on the route page. The answer opens the breakdown exception.
-}

import Api exposing (Failure)
import Api.Problem as Problem
import Context exposing (Context)
import Copy.Failure as Failure
import Copy.Problem as Words
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Radio as Radio
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Ui
import Ui.Refused as Refused


type alias Model =
    { path : String
    , seed : String
    , counter : Int
    , open : Bool
    , kind : Maybe String
    , note : String
    , busy : Bool
    , problem : Maybe Failure
    , attempt : Ui.Attempt
    }


type Msg
    = NoOp
    | Open
    | Close
    | Kind String
    | Note String
    | Send
    | Sent (Result Failure ())


{-| `path` is the address of the report: the driver's own route or a route by its id.
-}
init : String -> String -> Model
init seed path =
    { path = path, seed = seed, counter = 0, open = False, kind = Nothing, note = "", busy = False, problem = Nothing, attempt = Nothing }


{-| The report is accepted: the page reads the route again.
-}
sent : Msg -> Bool
sent msg =
    case msg of
        Sent (Ok ()) ->
            True

        _ ->
            False


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Sent (Err f) ->
            Just f

        _ ->
            Nothing


{-| Move the focus after an accepted report, when the page shows what became of it: the form is gone.
-}
focus : String -> Cmd Msg
focus id =
    Klar.focus id NoOp


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        Open ->
            ( { model | open = True, problem = Nothing }, Klar.focus "problem-kind" NoOp )

        Close ->
            ( { model | open = False, problem = Nothing }, Klar.focus "problem-open" NoOp )

        Kind kind ->
            ( { model | kind = Just kind, problem = Nothing }, Cmd.none )

        Note note ->
            ( { model | note = note, problem = Nothing }, Cmd.none )

        Send ->
            if model.busy then
                ( model, Cmd.none )

            else
                let
                    payload =
                        Problem.body (Maybe.withDefault "" model.kind) model.note

                    ( key, attempt ) =
                        Ui.attemptKey (model.seed ++ "-problem-" ++ String.fromInt model.counter) model.attempt (E.encode 0 payload)
                in
                ( { model | busy = True, problem = Nothing, attempt = attempt, counter = model.counter + 1 }
                , Api.send "POST" model.path (Just key) (Just payload) (D.succeed ()) Sent
                )

        Sent (Ok ()) ->
            ( init (model.seed ++ "+") model.path, Cmd.none )

        Sent (Err f) ->
            ( { model | busy = False, problem = Just f, attempt = Ui.attemptAnswered (Just f) model.attempt }
            , Refused.focus [ ( "kind", "problem-kind" ), ( "note", "problem-note" ) ] NoOp f
            )


view : Context -> Model -> Html Msg
view ctx model =
    let
        word =
            Words.word ctx.locale

        fieldError name =
            Maybe.andThen (.fields >> Dict.get name) model.problem
    in
    if not model.open then
        Layout.row []
            [ Button.view [ Button.secondary, Button.id "problem-open", Button.icon Icon.alertOctagon, Button.onClick Open, Button.settings ctx.settings ] (word "report") ]

    else
        Card.view [ Card.title (word "report"), Card.headingLevel 2, Card.accent Theme.Danger, Card.id "problem-card" ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Text.paragraph (word "reportIntro")
                , case model.problem of
                    Just f ->
                        if Dict.isEmpty f.fields then
                            Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings ctx.settings ] (Failure.text ctx.locale f)

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                , Radio.view
                    [ Radio.label (word "what")
                    , Radio.id "problem-kind"
                    , Radio.options (List.map (\kind -> Radio.option kind (word kind)) [ "breakdown", "accident", "cannotContinue" ])
                    , Radio.selected model.kind
                    , Radio.onChange Kind
                    , Radio.errorMaybe (fieldError "kind")
                    ]
                , TextArea.view
                    [ TextArea.label (word "note")
                    , TextArea.id "problem-note"
                    , TextArea.hint (word "noteHint")
                    , TextArea.value model.note
                    , TextArea.onInput Note
                    , TextArea.rows 3
                    , TextArea.errorMaybe (fieldError "note")
                    , TextArea.settings ctx.settings
                    ]
                , Layout.row [ Layout.gap 2, Layout.wrap ]
                    [ Button.view [ Button.primary, Button.id "problem-send", Button.loading model.busy, Button.onClick Send, Button.settings ctx.settings ] (word "send")
                    , Button.view [ Button.ghost, Button.id "problem-cancel", Button.onClick Close, Button.settings ctx.settings ] (word "cancel")
                    ]
                ]
            ]
