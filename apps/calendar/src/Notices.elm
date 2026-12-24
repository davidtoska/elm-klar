module Notices exposing (Model, Msg(..), init, load, update)

{-| The reminders on screen (N15b): a toast that stays until it is closed or the meeting is opened.
The server writes a reminder once and marks it read when the meeting is over, so its clock decides
what is still to be shown. A reminder closed here does not come back until the page is loaded anew.
-}

import Api exposing (Failure)
import Api.Notifications as Api exposing (Notification)
import Api.Write as Write
import Context exposing (Context, Out(..))
import Copy.Notice as Copy
import Klar.Format as Format
import Klar.Theme as Theme
import Klar.Toast as Toast
import Route
import Set exposing (Set)
import Time
import WriteKey


type alias Model =
    { reminded : Set String
    , keys : WriteKey.State
    }


type Msg
    = GotReminders (Result Failure Api.Answer)
    | OpenReminder Notification
    | MarkedRead (Result Failure Int)


init : Model
init =
    { reminded = Set.empty, keys = WriteKey.init "notices" }


load : Cmd Msg
load =
    Api.reminders GotReminders


keyOf : String -> String
keyOf id =
    "reminder-" ++ id


update :
    Context
    -> (Msg -> msg)
    -> Msg
    -> Model
    -> Toast.State msg
    -> { model : Model, toasts : Toast.State msg, cmd : Cmd Msg, toastCmd : Cmd Toast.Msg, outs : List Out }
update ctx toMsg msg model toasts =
    let
        same =
            { model = model, toasts = toasts, cmd = Cmd.none, toastCmd = Cmd.none, outs = [] }
    in
    case msg of
        GotReminders (Ok answer) ->
            let
                due =
                    Set.fromList (List.map .id answer.items)

                left =
                    Set.diff model.reminded due |> Set.foldl (keyOf >> Toast.dismiss) toasts

                ( shown, cmds ) =
                    answer.items
                        |> List.filter (\n -> not (Set.member n.id model.reminded))
                        |> List.foldr
                            (\n ( state, cmd ) -> Toast.push (reminder ctx toMsg n) state |> Tuple.mapSecond (\c -> Cmd.batch [ cmd, c ]))
                            ( left, Cmd.none )
            in
            { same | model = { model | reminded = due }, toasts = shown, toastCmd = cmds }

        GotReminders (Err _) ->
            -- The next poll tries again.
            same

        OpenReminder n ->
            let
                ( keys, cmd ) =
                    Write.send ctx.now MarkedRead (Api.markRead [ n.id ]) model.keys
            in
            { same
                | model = { model | keys = keys }
                , cmd = cmd
                , outs = [ Go (Route.href (Route.EventDetail { calendarId = n.calendarId, eventId = n.eventId, at = Just n.startMs })) ]
            }

        MarkedRead _ ->
            { same | model = { model | keys = WriteKey.confirm model.keys } }


reminder : Context -> (Msg -> msg) -> Notification -> List (Toast.Attribute msg)
reminder ctx toMsg n =
    let
        l =
            Context.locale ctx
    in
    [ Toast.key (keyOf n.id)
    , Toast.sticky
    , Toast.tone Theme.Info
    , Toast.title (Copy.reminderTitle l n.title)
    , Toast.message (Copy.reminderWhen l { time = Format.time ctx.zone (Time.millisToPosix n.startMs), place = n.location })
    , Toast.action (Copy.open l) (toMsg (OpenReminder n))
    ]
