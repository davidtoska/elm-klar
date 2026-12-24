module Page.Calendar.Choices exposing
    ( Choices, Model, Msg
    , init, adopt, update, view, decoder
    , workFrom, workTo
    )

{-| What the "View" menu of the calendar chooses: weekends, declined events, working hours only
and the length of a slot. The choices are on screen at once and kept with the person's settings
(`api/settings`), one save at a time; a newer choice waits for the answer of the one before.

@docs Choices, Model, Msg
@docs init, adopt, update, view, decoder
@docs workFrom, workTo

-}

import Api exposing (Failure)
import Api.Write as Write
import Context exposing (Context, Out(..))
import Copy.Search as Copy
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Theme as Theme
import WriteKey


type alias Choices =
    { weekends : Bool
    , declined : Bool
    , workingHoursOnly : Bool
    , slotMinutes : Int
    , version : Int
    }


type alias Model =
    { value : Choices
    , menu : Menu.State
    , keys : WriteKey.State
    , saving : Bool
    , waiting : Bool
    }


type Msg
    = MenuMsg Menu.Msg
    | Choose Choices
    | Saved (Result Failure Choices)


init : Model
init =
    { value = { weekends = True, declined = False, workingHoursOnly = False, slotMinutes = 30, version = 0 }
    , menu = Menu.init "calendar-view"
    , keys = WriteKey.init "calendar-view"
    , saving = False
    , waiting = False
    }


{-| The working day, in hours.
-}
workFrom : Int
workFrom =
    8


workTo : Int
workTo =
    17


{-| The choices the session answered with. A choice made here since is newer and stays; version 0 is
"not known yet", when the menu cannot be opened (a choice would then write over the stored ones).
-}
adopt : Choices -> Model -> Model
adopt choices model =
    if model.saving || choices.version < model.value.version then
        model

    else
        { model | value = choices }


{-| The part of `user_settings` that belongs to the calendar page.
-}
decoder : Decoder Choices
decoder =
    Decode.map5 Choices
        (Decode.field "showWeekends" Decode.bool)
        (Decode.field "showDeclined" Decode.bool)
        (Decode.field "workingHoursOnly" Decode.bool)
        (Decode.field "slotMinutes" Decode.int)
        (Decode.field "version" Decode.int)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        MenuMsg inner ->
            Menu.update inner model.menu
                |> (\( menu, cmd ) -> ( { model | menu = menu }, Cmd.map MenuMsg cmd, [] ))

        Choose choices ->
            save ctx { model | value = { choices | version = model.value.version } }

        Saved (Ok stored) ->
            next ctx (withVersion stored.version model)

        Saved (Err failure) ->
            case ( failure.status, Decode.decodeString decoder failure.current ) of
                ( 409, Ok stored ) ->
                    -- Another tab saved: these choices are the newest, so they are sent on its version.
                    save ctx (withVersion stored.version model)

                _ ->
                    ( { model | saving = False, waiting = False }
                    , Cmd.none
                    , [ Notify Theme.Danger (Copy.viewNotSaved (Context.locale ctx) (Remote.title (Context.locale ctx) (Api.toProblem failure))) ]
                    )


withVersion : Int -> Model -> Model
withVersion version model =
    let
        value =
            model.value
    in
    { model | value = { value | version = version }, keys = WriteKey.confirm model.keys, saving = False }


next : Context -> Model -> ( Model, Cmd Msg, List Out )
next ctx model =
    if model.waiting then
        save ctx model

    else
        ( model, Cmd.none, [] )


save : Context -> Model -> ( Model, Cmd Msg, List Out )
save ctx model =
    if model.saving then
        ( { model | waiting = True }, Cmd.none, [] )

    else
        let
            ( keys, cmd ) =
                Write.send ctx.now Saved { method = "PUT", path = "api/settings", body = encode model.value, decoder = decoder } model.keys
        in
        ( { model | keys = keys, saving = True, waiting = False }, cmd, [] )


encode : Choices -> Encode.Value
encode choices =
    Encode.object
        [ ( "showWeekends", Encode.bool choices.weekends )
        , ( "showDeclined", Encode.bool choices.declined )
        , ( "workingHoursOnly", Encode.bool choices.workingHoursOnly )
        , ( "slotMinutes", Encode.int choices.slotMinutes )
        , ( "version", Encode.int choices.version )
        ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx

        value =
            model.value

        slot minutes =
            Menu.radioItem (Copy.minutes l minutes) (value.slotMinutes == minutes) (Choose { value | slotMinutes = minutes })
    in
    Menu.view MenuMsg
        [ Menu.label (Copy.view l)
        , Menu.trigger [ Button.icon Icon.sliders, Button.disabled (value.version == 0) ]
        , Menu.alignEnd
        , Menu.settings ctx.settings
        , Menu.items
            [ Menu.heading (Copy.showInGrid l)
            , Menu.checkItem (Copy.weekends l) value.weekends (Choose { value | weekends = not value.weekends })
            , Menu.checkItem (Copy.declinedEvents l) value.declined (Choose { value | declined = not value.declined })
            , Menu.checkItem (Copy.workingHoursOnly l) value.workingHoursOnly (Choose { value | workingHoursOnly = not value.workingHoursOnly })
            , Menu.separator
            , Menu.heading (Copy.slotHeading l)
            , slot 15
            , slot 30
            , slot 60
            ]
        ]
        model.menu
