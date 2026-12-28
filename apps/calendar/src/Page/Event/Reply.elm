module Page.Event.Reply exposing (Model, Msg, Result_(..), again, init, update, view)

{-| My reply on the event page (N15a): Yes, Maybe or No with a note, and for a series whether the
answer is for the date on the page or for all of it.
-}

import Api
import Api.EventDetail exposing (Detail)
import Api.Replies as Replies
import Context exposing (Context)
import Copy.Replies as Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Radio as Radio
import Klar.Remote exposing (Problem)
import Klar.SplitButton as SplitButton
import Klar.TextArea as TextArea


type alias Model =
    { note : String
    , onlyThis : Bool
    , split : SplitButton.State
    , sending : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = NoteTyped String
    | OnlyThis Bool
    | SplitMsg SplitButton.Msg
    | Send Detail String
    | Sent String (KlarApi.Reply ())


{-| What the page does after a message: nothing, or read the event again and say so.
-}
type Result_
    = Quiet
    | Answered String
    | Refused Problem


init : String -> Model
init seed =
    { note = "", onlyThis = True, split = SplitButton.init "event-reply", sending = False, keys = KlarApi.keys (seed ++ "-event-reply") }


{-| For another event: the note starts as the one already sent. The keys of the answers go on.
-}
again : String -> Model -> Model
again note model =
    { model | note = note, onlyThis = True, sending = False }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Result_ )
update ctx msg model =
    case msg of
        NoteTyped text ->
            ( { model | note = text }, Cmd.none, Quiet )

        OnlyThis on ->
            ( { model | onlyThis = on }, Cmd.none, Quiet )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    SplitButton.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd, Quiet )

        Send detail response ->
            if model.sending then
                ( model, Cmd.none, Quiet )

            else
                let
                    o =
                        detail.occurrence

                    request =
                        Replies.respond ""
                            { calendarId = o.calendarId, eventId = o.eventId }
                            { response = response
                            , comment = model.note
                            , at =
                                if isSeries detail && model.onlyThis then
                                    Just o.startMs

                                else
                                    Nothing
                            }

                    ( keys, cmd ) =
                        Api.writeAnew request (Sent response) model.keys
                in
                ( { model | sending = True, keys = keys }, cmd, Quiet )

        Sent response reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    ( { model | sending = False, keys = keys }, Cmd.none, Answered response )

                ( keys, Err failure ) ->
                    ( { model | keys = keys, sending = False }, Cmd.none, Refused failure )


isSeries : Detail -> Bool
isSeries detail =
    detail.occurrence.recurring && detail.occurrence.seriesId == ""


view : Context -> Detail -> Model -> Html Msg
view ctx detail model =
    let
        l =
            Context.locale ctx

        current =
            detail.occurrence.response

        ( main, others ) =
            case List.partition ((==) current) Replies.answers of
                ( [ one ], rest ) ->
                    ( one, rest )

                _ ->
                    ( "accepted", [ "tentative", "declined" ] )
    in
    Layout.stack [ Layout.gap 3, Layout.maxWidth 560 ]
        [ TextArea.view
            [ TextArea.id "event-reply-note"
            , TextArea.label (Copy.noteLabel l)
            , TextArea.optionalText (Copy.addNote l)
            , TextArea.hint (Copy.noteHint l)
            , TextArea.rows 2
            , TextArea.maxLength 500
            , TextArea.value model.note
            , TextArea.onInput NoteTyped
            , TextArea.settings ctx.settings
            ]
        , if isSeries detail then
            Radio.view
                [ Radio.id "event-reply-scope"
                , Radio.label (Copy.scopeLabel l)
                , Radio.horizontal
                , Radio.options [ Radio.option True (Copy.onlyThis l), Radio.option False (Copy.allEvents l) ]
                , Radio.selected (Just model.onlyThis)
                , Radio.onChange OnlyThis
                ]

          else
            Html.text ""
        , Layout.row []
            [ SplitButton.view SplitMsg
                [ SplitButton.primary, SplitButton.loading model.sending, SplitButton.menuLabel (Copy.otherAnswers l), SplitButton.settings ctx.settings ]
                { label = Copy.answerNames l main
                , onClick = Send detail main
                , items = List.map (\response -> Menu.item (Copy.answerNames l response) (Send detail response)) others
                }
                model.split
            ]
        ]
