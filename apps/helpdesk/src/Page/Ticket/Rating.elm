module Page.Ticket.Rating exposing (Msg, State, init, load, update, view)

{-| The rating card of the ticket page: what the customer answered, or for a solved ticket the
button that makes the link to the survey (X2), then the link in a field with Copy. The desk
sends no mail, so the agent pastes it into the reply.
-}

import Api
import Api.Surveys as Surveys
import Api.Tickets as Api
import Copy.Properties as Props
import Copy.Survey as Copy
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.CopyField as CopyField
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.ShowMore as ShowMore
import Klar.Text as Text
import Klar.Theme as Theme
import Ports


type alias State =
    { ticket : Int
    , url : Maybe String
    , busy : Bool
    , error : Maybe String
    , field : CopyField.State
    , comment : ShowMore.State
    , keys : KlarApi.Keys
    }


type Msg
    = Make
    | Made Int (KlarApi.Reply String)
    | FieldMsg CopyField.Msg
    | CommentMsg ShowMore.Msg
    | NoOp


init : KlarApi.Keys -> State
init keys =
    { ticket = 0, url = Nothing, busy = False, error = Nothing, field = CopyField.init "survey-link", comment = ShowMore.init "ticket-rating-comment", keys = keys }


{-| The page shows this ticket: another ticket's link goes away.
-}
load : Api.Ticket -> State -> ( State, Cmd Msg )
load ticket state =
    let
        fresh =
            init state.keys
    in
    ( if ticket.id == state.ticket && isDone ticket then
        state

      else
        { fresh | ticket = ticket.id }
    , Cmd.map CommentMsg (ShowMore.measure fresh.comment)
    )


isDone : Api.Ticket -> Bool
isDone ticket =
    List.member ticket.status [ "solved", "closed" ]


{-| The `Bool` says the session has ended.
-}
update : Locale -> Msg -> State -> ( State, Cmd Msg, Bool )
update l msg state =
    case msg of
        Make ->
            if state.busy then
                ( state, Cmd.none, False )

            else
                let
                    ( next, cmd ) =
                        Surveys.link l state.ticket (Made state.ticket) state
                in
                ( { next | busy = True, error = Nothing }, cmd, False )

        Made ticket reply ->
            let
                ( next, result ) =
                    Api.settle reply state
            in
            if ticket /= state.ticket then
                ( next, Cmd.none, False )

            else
                case result of
                    Ok url ->
                        ( { next | busy = False, url = Just url }, Klar.focus "survey-link" NoOp, False )

                    Err error ->
                        ( { next | busy = False, error = Just (Api.message l error) }, Cmd.none, KlarApi.sessionEnded error )

        FieldMsg inner ->
            let
                ( field, cmd ) =
                    CopyField.update Ports.copyToClipboard inner state.field
            in
            ( { state | field = field }, Cmd.map FieldMsg cmd, False )

        CommentMsg inner ->
            let
                ( comment, cmd ) =
                    ShowMore.update inner state.comment
            in
            ( { state | comment = comment }, Cmd.map CommentMsg cmd, False )

        NoOp ->
            ( state, Cmd.none, False )


{-| `mayWork` says whether the person may change the ticket: only they can make the link.
-}
view : Settings -> Bool -> State -> Api.Ticket -> Html Msg
view settings mayWork state ticket =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title (Props.rating l), Card.headingLevel 2, Card.id "ticket-rating" ]
        (case ticket.csat of
            Just score ->
                Text.paragraph (Props.ratingGiven l score)
                    :: (if String.isEmpty ticket.csatComment then
                            []

                        else
                            [ ShowMore.view CommentMsg [ ShowMore.lines 3, ShowMore.settings settings ] state.comment [ Text.paragraph ticket.csatComment ] ]
                       )

            Nothing ->
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.muted (Props.noRating l)
                    , if mayWork && isDone ticket && ticket.mergedInto == Nothing then
                        link settings state

                      else
                        Html.text ""
                    ]
                ]
        )


link : Settings -> State -> Html Msg
link settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 2 ]
        [ case state.url of
            Just url ->
                CopyField.view FieldMsg [ CopyField.label (Copy.copyLabel l), CopyField.hint (Copy.copyHint l), CopyField.settings settings ] url state.field

            Nothing ->
                Layout.row []
                    [ Button.view [ Button.secondary, Button.small, Button.id "make-survey-link", Button.onClick Make, Button.loading state.busy, Button.settings settings ] (Copy.makeLink l) ]
        , state.error |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
        ]
