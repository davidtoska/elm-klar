module Page.Calendar.Move exposing (Ask, Model, Msg, Step(..), askFor, init, start, undo, update, view)

{-| A move or resize on the grid, written through the event API (N10, plan section 5 A).
When the event repeats or has other guests, one dialog asks first: how many guests will be
asked to reply again, and for a series which events change ("This event", "This and
following", "All events"). The save reads the event's editor shape, changes the time and
sends a PATCH with the scope, the occurrence's original start and the version, under its own
Idempotency-Key. A single event or scope "this" then offers Undo, which is a PATCH with
`undoOf` that key (the server accepts it for 60 seconds).
-}

import Api exposing (Failure)
import Api.EventEdit as EventEdit
import Context exposing (Context, Out(..))
import Dict exposing (Dict)
import Json.Encode as Encode
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import WriteKey
import Zone


{-| The ask for a gesture on an occurrence: the new time as wall clock in the viewer's zone.
-}
askFor : Context -> Occurrence -> TimeGrid.When -> Ask
askFor ctx occ when =
    let
        wall minutes =
            Date.toIso (Date.fromEpochDay (minutes // 1440)) ++ "T" ++ two (modBy 1440 minutes // 60) ++ ":" ++ two (modBy 60 minutes)

        two n =
            String.padLeft 2 '0' (String.fromInt n)

        ( allDay, begin, finish ) =
            case when of
                TimeGrid.Timed t ->
                    ( False, wall (Zone.posixToWall ctx.zone t.start), wall (Zone.posixToWall ctx.zone t.end) )

                TimeGrid.AllDay d ->
                    ( True, Date.toIso d.from, Date.toIso d.to )
    in
    { calendarId = occ.calendar.id
    , eventId = occ.event.id
    , title = Occurrence.title occ
    , allDay = allDay
    , start = begin
    , end = finish
    , zone = ctx.zoneName
    , originalStartMs = Maybe.map .startMs occ.served |> Maybe.withDefault 0
    , guests = Maybe.map (\s -> max 0 (s.attendeeCount - 1)) occ.served |> Maybe.withDefault 0
    , recurring = Maybe.map .recurring occ.served |> Maybe.withDefault False
    }


{-| What a gesture asks for: the new time as wall clock in `zone`, the occurrence's start.
-}
type alias Ask =
    { calendarId : String
    , eventId : String
    , title : String
    , allDay : Bool
    , start : String
    , end : String
    , zone : String
    , originalStartMs : Int
    , guests : Int
    , recurring : Bool
    }


type alias Undoable =
    { calendarId : String, eventId : String, key : String, title : String }


type alias Model =
    { dialog : ConfirmDialog.State
    , asking : Maybe Ask
    , scope : String
    , keys : WriteKey.State
    , undos : Dict Int Undoable
    }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | SetScope String
    | Confirm
    | Cancel
    | GotEditor Ask String (Result Failure EventEdit.Editor)
    | Saved Ask String String (Result Failure EventEdit.Saved)
    | Undone String (Result Failure EventEdit.Saved)


{-| `Working` while a request or the dialog is open; `Finished` when the gesture is over
(the page drops its draft, loads again and passes the outs on); the Bool says the save went through.
-}
type Step
    = Working
    | Finished Bool (List Out)


init : Model
init =
    { dialog = ConfirmDialog.init "move-confirm", asking = Nothing, scope = "this", keys = WriteKey.init "grid-move", undos = Dict.empty }


{-| A finished gesture: asks first when the event repeats or has guests, else saves.
-}
start : Int -> Ask -> Model -> ( Model, Cmd Msg )
start millis ask model =
    let
        keyed =
            { model | keys = WriteKey.start millis model.keys, asking = Just ask, scope = "this" }
    in
    if ask.recurring || ask.guests > 0 then
        ConfirmDialog.open "create-event" keyed.dialog
            |> (\( dialog, cmd ) -> ( { keyed | dialog = dialog }, Cmd.map DialogMsg cmd ))

    else
        ( keyed, EventEdit.get ask.calendarId ask.eventId (GotEditor ask "") )


{-| Undo of the write offered under `id`.
-}
undo : Int -> Model -> ( Model, Cmd Msg )
undo id model =
    case Dict.get id model.undos of
        Just u ->
            let
                body =
                    Encode.object [ ( "undoOf", Encode.string u.key ) ]

                target =
                    { calendarId = u.calendarId, eventId = u.eventId }

                ( keys, key ) =
                    WriteKey.for (EventEdit.editPath u.calendarId u.eventId) body model.keys
            in
            ( { model | keys = WriteKey.confirm keys, undos = Dict.remove id model.undos }
            , EventEdit.save (Just target) key body (Undone u.title)
            )

        Nothing ->
            ( model, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg, Step )
update msg model =
    case msg of
        DialogMsg m ->
            ConfirmDialog.update m model.dialog
                |> (\( s, cmd ) -> ( { model | dialog = s }, Cmd.map DialogMsg cmd, Working ))

        SetScope scope ->
            ( { model | scope = scope }, Cmd.none, Working )

        Cancel ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog, asking = Nothing }, Cmd.map DialogMsg cmd, Finished False [] )

        Confirm ->
            case model.asking of
                Just ask ->
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog }
                    , EventEdit.get ask.calendarId ask.eventId (GotEditor ask (scopeOf ask model))
                    , Working
                    )

                Nothing ->
                    ( model, Cmd.none, Finished False [] )

        GotEditor ask scope (Ok editor) ->
            let
                body =
                    EventEdit.encodeWith
                        ([ ( "originalStartMs", Encode.int ask.originalStartMs ) ]
                            ++ (if scope == "" then
                                    []

                                else
                                    [ ( "scope", Encode.string scope ) ]
                               )
                        )
                        { calendarId = editor.calendarId
                        , title = editor.title
                        , allDay = editor.allDay
                        , start = ask.start
                        , end = ask.end
                        , from = ask.start
                        , to = ask.end
                        , zone = ask.zone
                        , rrule = editor.rrule
                        , guests = editor.guests
                        , location = editor.location
                        , visibility = editor.visibility
                        , description = editor.description
                        , version = Just editor.version
                        }

                ( keys, key ) =
                    WriteKey.for (EventEdit.editPath ask.calendarId ask.eventId) body model.keys
            in
            ( { model | keys = keys }
            , EventEdit.save (Just { calendarId = ask.calendarId, eventId = ask.eventId }) key body (Saved ask scope key)
            , Working
            )

        GotEditor _ _ (Err failure) ->
            refused failure model

        Saved ask scope key (Ok _) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog

                id =
                    (Dict.keys model.undos |> List.maximum |> Maybe.withDefault 0) + 1

                done =
                    { model | dialog = dialog, asking = Nothing, keys = WriteKey.confirm model.keys }
            in
            if scope == "" || scope == "this" then
                ( { done | undos = Dict.insert id { calendarId = ask.calendarId, eventId = ask.eventId, key = key, title = ask.title } done.undos }
                , Cmd.map DialogMsg cmd
                , Finished True [ OfferUndo ("\"" ++ ask.title ++ "\" was moved.") id ]
                )

            else
                ( done, Cmd.map DialogMsg cmd, Finished True [ Notify Theme.Success ("\"" ++ ask.title ++ "\" was changed.") ] )

        Saved _ _ _ (Err failure) ->
            refused failure model

        Undone title (Ok _) ->
            ( model, Cmd.none, Finished False [ Notify Theme.Success ("The change of \"" ++ title ++ "\" was undone.") ] )

        Undone _ (Err failure) ->
            ( model, Cmd.none, Finished False [ Notify Theme.Danger ("The change could not be undone: " ++ failure.message) ] )


{-| The server said no: the draft goes, the event springs back and the toast says why.
-}
refused : Failure -> Model -> ( Model, Cmd Msg, Step )
refused failure model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, asking = Nothing, keys = WriteKey.confirm model.keys }
    , Cmd.map DialogMsg cmd
    , Finished False [ Notify Theme.Danger ("The event could not be moved: " ++ failure.message) ]
    )


scopeOf : Ask -> Model -> String
scopeOf ask model =
    if ask.recurring then
        model.scope

    else
        ""


guestLine : Int -> String
guestLine n =
    if n == 1 then
        "1 guest will be asked to reply again."

    else
        String.fromInt n ++ " guests will be asked to reply again."


view : Model -> Overlay Msg
view model =
    let
        ask =
            model.asking

        guests =
            Maybe.map .guests ask |> Maybe.withDefault 0

        recurring =
            Maybe.map .recurring ask |> Maybe.withDefault False

        scopes =
            if recurring then
                [ Radio.view
                    [ Radio.label "Which events?"
                    , Radio.options [ Radio.option "this" "This event", Radio.option "following" "This and following events", Radio.option "all" "All events" ]
                    , Radio.selected (Just model.scope)
                    , Radio.onChange SetScope
                    , Radio.id "move-scope"
                    ]
                ]

            else
                []

        text =
            if guests > 0 then
                [ ConfirmDialog.message (guestLine guests) ]

            else
                []
    in
    ConfirmDialog.view DialogMsg
        ([ ConfirmDialog.onConfirm Confirm
         , ConfirmDialog.onCancel Cancel
         , ConfirmDialog.confirmLabel "Move"
         , ConfirmDialog.body scopes
         ]
            ++ text
        )
        model.dialog
        (if recurring then
            "Change a repeating event"

         else
            "Move the event?"
        )
