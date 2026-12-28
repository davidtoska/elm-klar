module Page.Survey exposing (Msg, State, init, language, open, update, view)

{-| The customer's survey page (`/survey/<token>`, X2): the only page a stranger sees besides
sign-in. It is in the customer's language until they choose the other one, and it has no shell
and no session: the link is all it knows.
-}

import Api
import Api.Surveys as Surveys exposing (Survey)
import Copy.Survey as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Route


type alias State =
    { token : String
    , survey : Remote Survey
    , chosen : Maybe Locale
    , score : Maybe Int
    , comment : String
    , errors : Dict String String
    , message : Maybe String
    , sending : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Survey)
    | Retry
    | Choose Locale
    | Score Int
    | Comment String
    | Send
    | Sent (KlarApi.Reply Survey)
    | NoOp


init : KlarApi.Keys -> State
init keys =
    { token = ""
    , survey = Remote.NotAsked
    , chosen = Nothing
    , score = Nothing
    , comment = ""
    , errors = Dict.empty
    , message = Nothing
    , sending = False
    , keys = keys
    }


open : Locale -> String -> State -> ( State, Cmd Msg )
open l token state =
    if token == state.token then
        ( state, Cmd.none )

    else
        let
            fresh =
                init state.keys
        in
        ( { fresh | token = token, survey = Remote.Loading }, Surveys.get l token Got )


{-| The language of the page: the one the person chose, else the customer's, else the browser's.
-}
language : Settings -> State -> Locale
language settings state =
    case ( state.chosen, Remote.toMaybe state.survey ) of
        ( Just l, _ ) ->
            l

        ( Nothing, Just survey ) ->
            survey.language

        _ ->
            Settings.locale settings


update : Settings -> Msg -> State -> ( State, Cmd Msg )
update settings msg state =
    let
        l =
            language settings state
    in
    case msg of
        Got result ->
            ( { state | survey = Remote.settle state.survey result }, Cmd.none )

        Retry ->
            ( { state | survey = Remote.refresh state.survey }, Surveys.get l state.token Got )

        Choose chosen ->
            ( { state | chosen = Just chosen }, Cmd.none )

        Score n ->
            ( { state | score = Just n, errors = Dict.remove "score" state.errors }, Cmd.none )

        Comment text ->
            ( { state | comment = text, errors = Dict.remove "comment" state.errors }, Cmd.none )

        Send ->
            if state.sending then
                ( state, Cmd.none )

            else
                Surveys.answer l state.token { score = Maybe.withDefault 0 state.score, comment = state.comment } Sent state
                    |> Tuple.mapFirst (\next -> { next | sending = True, errors = Dict.empty, message = Nothing })

        Sent reply ->
            case Api.settle reply state of
                ( next, Ok survey ) ->
                    ( { next | sending = False, survey = Remote.Loaded survey }, Klar.focus doneId NoOp )

                ( next, Err error ) ->
                    let
                        fields =
                            KlarApi.fields error
                    in
                    if Remote.kind error == Remote.conflict then
                        -- Rated in another tab, reopened or too late: the page says which.
                        ( { next | sending = False, survey = Remote.refresh next.survey }
                        , Cmd.batch [ Surveys.get l next.token Got, Klar.focus doneId NoOp ]
                        )

                    else if Dict.isEmpty fields then
                        ( { next | sending = False, message = Just (Api.message l error) }, Cmd.none )

                    else
                        ( { next | sending = False, errors = fields }
                        , if Dict.member "score" fields then
                            Klar.focus scoreId NoOp

                          else
                            Klar.focus commentId NoOp
                        )

        NoOp ->
            ( state, Cmd.none )


doneId : String
doneId =
    "survey-done"


scoreId : String
scoreId =
    "survey-score"


commentId : String
commentId =
    "survey-comment"



-- VIEW


view : Settings -> State -> Html Msg
view outer state =
    let
        l =
            language outer state

        settings =
            Settings.withLocale l outer

        other =
            if l == Locale.nb then
                Locale.en

            else
                Locale.nb
    in
    Layout.container [ Layout.maxWidth 620, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 5 ]
            (Layout.row [ Layout.justifyEnd ]
                [ Button.view [ Button.link, Button.small, Button.id "survey-language", Button.onClick (Choose other), Button.settings settings ] (Copy.language l) ]
                :: (case state.survey of
                        Remote.Failed problem ->
                            [ StatusPage.view [ StatusPage.id doneId, StatusPage.onRetry Retry, StatusPage.settings settings ] (StatusPage.fromProblem problem) ]

                        Remote.Loaded survey ->
                            body settings state survey

                        _ ->
                            Text.headingAt 1 (Route.title l (Route.Survey ""))
                                :: RemoteView.view [ RemoteView.id "survey-region", RemoteView.settings settings ] state.survey (body settings state)
                   )
            )
        ]


body : Settings -> State -> Survey -> List (Html Msg)
body settings state survey =
    let
        l =
            Settings.locale settings

        done kind title description =
            [ StatusPage.view [ StatusPage.id doneId, StatusPage.title title, StatusPage.description description, StatusPage.settings settings ] kind ]
    in
    case survey.state of
        Surveys.Rated n ->
            done StatusPage.success (Copy.thanks l) (Copy.thanksBody l n)

        Surveys.Expired ->
            done StatusPage.maintenance (Copy.expired l) (Copy.expiredBody l)

        Surveys.Reopened ->
            done StatusPage.maintenance (Copy.reopened l) (Copy.reopenedBody l)

        Surveys.Open ->
            [ Text.headingAt 1 (Route.title l (Route.Survey ""))
            , Layout.stack [ Layout.gap 1 ]
                [ Text.paragraph (Copy.greeting l survey.name ++ " " ++ Copy.lead l)
                , Text.muted (Copy.about l survey.ticketId survey.subject)
                ]
            , state.message |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
            , Card.view []
                [ Layout.stack [ Layout.gap 4 ]
                    [ Radio.view
                        [ Radio.id scoreId
                        , Radio.label (Copy.scoreLabel l)
                        , Radio.required
                        , Radio.options (List.map (\n -> Radio.option n (Copy.score l n)) [ 5, 4, 3, 2, 1 ])
                        , Radio.selected state.score
                        , Radio.onChange Score
                        , Radio.errorMaybe (Dict.get "score" state.errors)
                        , Radio.disabled state.sending
                        ]
                    , TextArea.view
                        [ TextArea.id commentId
                        , TextArea.label (Copy.comment l)
                        , TextArea.hint (Copy.commentHint l)
                        , TextArea.optionalText (Copy.optional l)
                        , TextArea.value state.comment
                        , TextArea.onInput Comment
                        , TextArea.maxLength 1000
                        , TextArea.rows 4
                        , TextArea.errorMaybe (Dict.get "comment" state.errors)
                        , TextArea.disabled state.sending
                        , TextArea.settings settings
                        ]
                    , Layout.row []
                        [ Button.view [ Button.primary, Button.id "survey-send", Button.onClick Send, Button.loading state.sending, Button.settings settings ] (Copy.send l) ]
                    ]
                ]
            ]
