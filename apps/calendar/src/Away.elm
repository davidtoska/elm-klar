module Away exposing (Model, Msg, init, open, update, view)

{-| The out-of-office dialog (N15b), opened from the account menu: the days the person has set, and
the form for new ones. The server puts them in the calendar and declines what they cover.
-}

import Api exposing (Failure)
import Api.Away as Away exposing (Stretch)
import Api.Write as Write
import Context exposing (Context, Out(..))
import Copy.Away as Copy
import Dict
import Discard
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import WriteKey


type alias Model =
    { modal : Modal.State
    , discard : Discard.Model
    , items : Remote (List Stretch)
    , days : DateRangePicker.State
    , note : String
    , errors : { days : Maybe String, note : Maybe String, other : Maybe String }
    , sending : Bool
    , keys : WriteKey.State
    }


type Msg
    = ModalMsg Modal.Msg
    | DiscardMsg Discard.Msg
    | Got (Result Failure (List Stretch))
    | Retry
    | DaysMsg DateRangePicker.Msg
    | NoteTyped String
    | Save
    | Saved (Result Failure Int)
    | Remove String
    | Removed (Result Failure ())
    | Close


{-| `session` counts the sign-ins on this page, so two people never use one write key.
-}
init : Int -> Model
init session =
    { modal = Modal.init "away-dialog"
    , discard = Discard.init "away-discard"
    , items = Remote.NotAsked
    , days = DateRangePicker.init "away-days"
    , note = ""
    , errors = noErrors
    , sending = False
    , keys = WriteKey.init ("away" ++ String.fromInt session)
    }


noErrors : { days : Maybe String, note : Maybe String, other : Maybe String }
noErrors =
    { days = Nothing, note = Nothing, other = Nothing }


{-| Opens the dialog; the focus goes back to `opener` when it closes. What was typed the last time
is still there.
-}
open : String -> Model -> ( Model, Cmd Msg )
open opener model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal
    in
    ( { model | modal = modal, items = Remote.refresh model.items, errors = noErrors }
    , Cmd.batch [ Cmd.map ModalMsg cmd, Away.mine Got ]
    )


limits : Context -> List (DateRangePicker.Attribute msg)
limits ctx =
    [ DateRangePicker.settings ctx.settings, DateRangePicker.min ctx.today, DateRangePicker.maxRangeDays 366, DateRangePicker.noPresets ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ModalMsg m ->
            Modal.update m model.modal
                |> (\( s, cmd ) -> ( { model | modal = s }, Cmd.map ModalMsg cmd, [] ))

        Got result ->
            ( { model | items = Remote.settle model.items (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        Retry ->
            ( { model | items = Remote.refresh model.items }, Away.mine Got, [] )

        DaysMsg m ->
            DateRangePicker.update m model.days
                |> (\( s, cmd ) -> ( { model | days = s, errors = noErrors }, Cmd.map DaysMsg cmd, [] ))

        NoteTyped text ->
            ( { model | note = text, errors = noErrors }, Cmd.none, [] )

        Save ->
            save ctx model

        Saved (Ok declined) ->
            ( { model | sending = False, days = DateRangePicker.clear model.days, note = "", keys = WriteKey.confirm model.keys, items = Remote.refresh model.items }
            , Away.mine Got
            , [ Notify Theme.Success (Copy.declined (Context.locale ctx) declined), Reload ]
            )

        Saved (Err failure) ->
            failed ctx failure model

        Remove id ->
            if model.sending then
                ( model, Cmd.none, [] )

            else
                send (Away.end id) Removed ctx model

        Removed (Ok ()) ->
            ( { model | sending = False, keys = WriteKey.confirm model.keys, items = Remote.refresh model.items }
            , Away.mine Got
            , [ Notify Theme.Success (Copy.ended (Context.locale ctx)), Reload ]
            )

        Removed (Err failure) ->
            failed ctx failure model

        Close ->
            if DateRangePicker.value model.days /= Nothing || String.trim model.note /= "" then
                Discard.ask model.modal model.discard |> (\( s, cmd ) -> ( { model | discard = s }, Cmd.map DiscardMsg cmd, [] ))

            else
                close model

        DiscardMsg m ->
            case Discard.update m model.discard of
                ( s, _, True ) ->
                    close { model | discard = s, days = DateRangePicker.clear model.days, note = "" }

                ( s, cmd, False ) ->
                    ( { model | discard = s }, Cmd.map DiscardMsg cmd, [] )


close : Model -> ( Model, Cmd Msg, List Out )
close model =
    Modal.close model.modal
        |> (\( s, cmd ) -> ( { model | modal = s }, Cmd.map ModalMsg cmd, [] ))


save : Context -> Model -> ( Model, Cmd Msg, List Out )
save ctx model =
    let
        days =
            DateRangePicker.setLimits (limits ctx) model.days
    in
    case ( model.sending, DateRangePicker.value days ) of
        ( True, _ ) ->
            ( model, Cmd.none, [] )

        ( False, Nothing ) ->
            ( { model | days = days, errors = { noErrors | days = Just (DateRangePicker.problem (limits ctx) days |> Maybe.withDefault (Copy.needDays (Context.locale ctx))) } }
            , Cmd.none
            , []
            )

        ( False, Just ( from, to ) ) ->
            send (Away.set { from = from, to = to, note = model.note }) Saved ctx { model | days = days, errors = noErrors }


send : Write.Request a -> (Result Failure a -> Msg) -> Context -> Model -> ( Model, Cmd Msg, List Out )
send request toMsg ctx model =
    Write.send ctx.now toMsg request model.keys
        |> (\( keys, cmd ) -> ( { model | keys = keys, sending = True, errors = noErrors }, cmd, [] ))


failed : Context -> Failure -> Model -> ( Model, Cmd Msg, List Out )
failed ctx failure model =
    let
        field name =
            Dict.get name failure.fields

        days =
            case field "from" of
                Just text ->
                    Just text

                Nothing ->
                    field "to"
    in
    ( { model
        | sending = False
        , errors =
            { days = days
            , note = field "note"
            , other =
                if days == Nothing && field "note" == Nothing then
                    Just (Api.message (Context.locale ctx) (Api.toProblem failure))

                else
                    Nothing
            }
      }
    , Cmd.none
    , if failure.status == 401 then
        [ SessionLost ]

      else
        []
    )


view : Context -> Model -> List (Overlay Msg)
view ctx model =
    [ viewDialog ctx model, Discard.view ctx model.discard |> Overlay.map DiscardMsg ]


viewDialog : Context -> Model -> Overlay Msg
viewDialog ctx model =
    let
        l =
            Context.locale ctx
    in
    Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.onRequestClose Close
        , Modal.footer
            [ Button.view [ Button.secondary, Button.settings ctx.settings, Button.onClick Close ] (Copy.close l)
            , Button.view [ Button.primary, Button.settings ctx.settings, Button.loading model.sending, Button.onClick Save ] (Copy.add l)
            ]
        ]
        model.modal
        (Copy.title l)
        [ Layout.stack [ Layout.gap 5 ]
            ([ Text.paragraph (Copy.help l)
             , Layout.stack [ Layout.gap 3 ]
                [ Text.headingAt 3 (Copy.newDays l)
                , DateRangePicker.view DaysMsg
                    (DateRangePicker.label (Copy.days l) :: DateRangePicker.errorMaybe model.errors.days :: limits ctx)
                    model.days
                , TextArea.view
                    [ TextArea.id "away-note"
                    , TextArea.label (Copy.note l)
                    , TextArea.hint (Copy.noteHint l)
                    , TextArea.value model.note
                    , TextArea.onInput NoteTyped
                    , TextArea.maxLength 500
                    , TextArea.rows 2
                    , TextArea.errorMaybe model.errors.note
                    , TextArea.settings ctx.settings
                    ]
                ]
             ]
                ++ (model.errors.other
                        |> Maybe.map (\text -> [ Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] text ])
                        |> Maybe.withDefault []
                   )
                ++ [ Layout.stack [ Layout.gap 3 ]
                        [ Text.headingAt 3 (Copy.planned l)
                        , ListItem.viewRemote
                            [ ListItem.listId "away-list"
                            , ListItem.ariaLabel (Copy.planned l)
                            , ListItem.skeletonRows 1
                            , ListItem.emptyState [ EmptyState.compact, EmptyState.headingLevel 4, EmptyState.title (Copy.empty l) ]
                            , ListItem.onRetry Retry
                            , ListItem.settings ctx.settings
                            ]
                            (Remote.map (List.map (row l model.sending)) model.items)
                        , Text.muted (Copy.removeHelp l)
                        ]
                   ]
            )
        ]


row : Locale -> Bool -> Stretch -> ( String, Html Msg )
row l sending stretch =
    let
        when =
            if stretch.from == stretch.to then
                Format.dateLong l stretch.from

            else
                Format.dateLong l stretch.from ++ " – " ++ Format.dateLong l stretch.to
    in
    ( stretch.id
    , ListItem.view
        [ ListItem.secondary stretch.note
        , ListItem.trailing
            [ Button.iconOnly
                [ Button.ghost, Button.small, Button.ariaDisabled sending, Button.onClick (Remove stretch.id) ]
                Icon.trash
                (Copy.remove l when)
            ]
        ]
        when
    )
