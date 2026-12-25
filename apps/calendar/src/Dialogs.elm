module Dialogs exposing (Model, Msg, apply, init, newCalendar, overlays, settingsOf, shortcuts, start, update)

{-| The four dialogs of the signed-in shell: the event details, the event editor, the
confirmation before a deletion and the calendar dialog. They open one another (details
to editor, details to confirmation) and the pages open them, all through `Out`; this
module answers the requests that are about dialogs and hands the rest to the shell.
-}

import Api
import CalendarSettings
import Context exposing (Context, Out(..))
import Copy
import Copy.Calendar
import DeleteConfirm exposing (Pending(..))
import Event.Details as Details
import Event.Quick as Quick
import Gcal exposing (CalendarEntry, Event, ResponseStatus(..))
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote exposing (Problem)
import Klar.Shortcut exposing (Shortcut)
import Klar.Theme as Theme
import Time


type alias Model =
    { details : Details.Model
    , quick : Quick.Model
    , confirm : DeleteConfirm.Model
    , settings : CalendarSettings.Model
    }


type Msg
    = DetailsMsg Details.Msg
    | QuickMsg Quick.Msg
    | ConfirmMsg DeleteConfirm.Msg
    | SettingsMsg CalendarSettings.Msg
    | Answered (Result Problem Event)


init : Model
init =
    { details = Details.init
    , quick = Quick.init
    , confirm = DeleteConfirm.init
    , settings = CalendarSettings.init
    }


{-| The message that opens the calendar dialog on a new calendar.
-}
newCalendar : Msg
newCalendar =
    SettingsMsg CalendarSettings.OpenNew


{-| The message that opens the settings and sharing of a calendar.
-}
settingsOf : CalendarEntry -> Msg
settingsOf entry =
    SettingsMsg (CalendarSettings.OpenSettings entry)


{-| The clock has been read: keys for writes are made from it.
-}
start : Time.Posix -> Model -> Model
start now model =
    { model | quick = Quick.start now model.quick }


{-| An answer to an invitation came back: the event on show is the new one.
-}
refresh : Event -> Model -> Model
refresh event model =
    { model | details = Details.refresh event model.details }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        DetailsMsg inner ->
            Details.update inner model.details
                |> (\( s, cmd, outs ) ->
                        ( { model | details = s }
                        , Cmd.batch (Cmd.map DetailsMsg cmd :: List.filterMap (answering ctx) outs)
                        , List.filter (not << isAnswer) outs
                        )
                   )

        Answered (Ok event) ->
            let
                answer =
                    Gcal.selfAttendee event |> Maybe.map .responseStatus |> Maybe.withDefault NeedsAction
            in
            ( refresh event model
            , Cmd.none
            , [ Notify Theme.Success (Copy.Calendar.answered (Context.locale ctx) (Copy.answerText (Context.locale ctx) answer) event.summary), Reload ]
            )

        Answered (Err problem) ->
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message (Context.locale ctx) problem) ] )

        QuickMsg inner ->
            Quick.update ctx inner model.quick
                |> (\( s, cmd, outs ) -> ( { model | quick = s }, Cmd.map QuickMsg cmd, outs ))

        ConfirmMsg inner ->
            DeleteConfirm.update ctx inner model.confirm
                |> (\( s, cmd, outs ) -> ( { model | confirm = s }, Cmd.map ConfirmMsg cmd, outs ))

        SettingsMsg inner ->
            CalendarSettings.update ctx inner model.settings
                |> (\( s, cmd, outs ) -> ( { model | settings = s }, Cmd.map SettingsMsg cmd, outs ))


answering : Context -> Out -> Maybe (Cmd Msg)
answering ctx out =
    case out of
        Answer event status ->
            Just (Api.respond "primary" event ctx.user.email status Answered)

        _ ->
            Nothing


isAnswer : Out -> Bool
isAnswer out =
    case out of
        Answer _ _ ->
            True

        _ ->
            False


{-| Does what the pages asked of the dialogs, and gives back what is the shell's to do.
-}
apply : List Out -> Model -> ( Model, Cmd Msg, List Out )
apply outs model =
    List.foldl
        (\out ( m, cmd, rest ) ->
            let
                ( next, c, others ) =
                    applyOne out m
            in
            ( next, Cmd.batch [ cmd, c ], rest ++ others )
        )
        ( model, Cmd.none, [] )
        outs


applyOne : Out -> Model -> ( Model, Cmd Msg, List Out )
applyOne out model =
    case out of
        OpenEditor editor opener ->
            Quick.open editor opener model.quick
                |> (\( s, cmd ) -> ( { model | quick = s }, Cmd.map QuickMsg cmd, [] ))

        ShowDetails occ opener ->
            Details.open occ opener model.details
                |> (\( s, cmd ) -> ( { model | details = s }, Cmd.map DetailsMsg cmd, [] ))

        AskDeleteEvent occ ->
            ask (DeleteEvent occ) "details-delete" model

        AskDeleteCalendar entry opener ->
            ask (DeleteCalendar entry) opener model

        AskUnsubscribe entry opener ->
            ask (Unsubscribe entry) opener model

        NewCalendar opener ->
            CalendarSettings.openNew opener model.settings
                |> (\( s, cmd ) -> ( { model | settings = s }, Cmd.map SettingsMsg cmd, [] ))

        Deleted ->
            let
                ( details, detailsCmd ) =
                    Details.close model.details

                ( settings, settingsCmd ) =
                    CalendarSettings.close model.settings
            in
            ( { model | details = details, settings = settings }
            , Cmd.batch [ Cmd.map DetailsMsg detailsCmd, Cmd.map SettingsMsg settingsCmd ]
            , []
            )

        _ ->
            ( model, Cmd.none, [ out ] )


ask : Pending -> String -> Model -> ( Model, Cmd Msg, List Out )
ask pending opener model =
    DeleteConfirm.ask pending opener model.confirm
        |> (\( s, cmd ) -> ( { model | confirm = s }, Cmd.map ConfirmMsg cmd, [] ))


{-| The keys of the dialog on top: the event details have some, the question before a deletion has none.
-}
shortcuts : (Msg -> msg) -> { a | locale : Locale, permissions : List String } -> Model -> List (Shortcut msg)
shortcuts toMsg person model =
    if DeleteConfirm.isOpen model.confirm then
        []

    else
        Details.shortcuts (DetailsMsg >> toMsg) person model.details


{-| For `AppShell.overlays`, in the order they are laid over the page.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    (Details.view ctx model.details |> Overlay.map DetailsMsg)
        :: List.map (Overlay.map QuickMsg) (Quick.view ctx model.quick)
        ++ List.map (Overlay.map SettingsMsg) (CalendarSettings.view ctx model.settings)
        ++ [ DeleteConfirm.view ctx model.confirm |> Overlay.map ConfirmMsg ]
