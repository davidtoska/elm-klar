module Away exposing (Model, Msg(..), init, open, update, view)

{-| The out-of-office dialog (N15b), opened from the account menu: the days the person has set, and
the form for new ones. The server puts them in the calendar and declines what they cover.
-}

import Api
import Api.Away as Away exposing (Stretch)
import Context exposing (Context, Out(..))
import Copy.Away as Copy
import Dict
import Discard
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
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
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme


type alias Model =
    { modal : Modal.State
    , discard : Discard.Model
    , items : Remote (List Stretch)
    , days : DateRangePicker.State
    , note : String
    , errors : { days : Maybe String, note : Maybe String, other : Maybe String }
    , sending : Bool
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = ModalMsg Modal.Msg
    | DiscardMsg Discard.Msg
    | Got (Result Problem (List Stretch))
    | Retry
    | DaysMsg DateRangePicker.Msg
    | NoteTyped String
    | Save
    | Saved (KlarApi.Reply Int)
    | Remove String
    | Removed (KlarApi.Reply ())
    | Close


{-| The seed of the keys of its writes: no two people who sign in here have the same.
-}
init : String -> Model
init seed =
    { modal = Modal.init "away-dialog"
    , discard = Discard.init "away-discard"
    , items = Remote.NotAsked
    , days = DateRangePicker.init "away-days"
    , note = ""
    , errors = noErrors
    , sending = False
    , keys = KlarApi.keys (seed ++ "-away")
    , openings = KlarApi.keys (seed ++ "-away-dialog")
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

        ( openings, keys ) =
            KlarApi.newKeys model.openings
    in
    ( { model | modal = modal, openings = openings, keys = keys, items = Remote.refresh model.items, errors = noErrors }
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
            ( { model | items = Remote.settle model.items result }, Cmd.none, [] )

        Retry ->
            ( { model | items = Remote.refresh model.items }, Away.mine Got, [] )

        DaysMsg m ->
            DateRangePicker.update m model.days
                |> (\( s, cmd ) -> ( { model | days = s, errors = noErrors }, Cmd.map DaysMsg cmd, [] ))

        NoteTyped text ->
            ( { model | note = text, errors = noErrors }, Cmd.none, [] )

        Save ->
            save ctx model

        Saved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok declined ) ->
                    ( { model | sending = False, days = DateRangePicker.clear model.days, note = "", keys = keys, items = Remote.refresh model.items }
                    , Away.mine Got
                    , [ Notify Theme.Success (Copy.declined (Context.locale ctx) declined), Reload ]
                    )

                ( keys, Err failure ) ->
                    failed ctx failure { model | keys = keys }

        Remove id ->
            if model.sending then
                ( model, Cmd.none, [] )

            else
                send (Away.end id) Removed model

        Removed reply ->
            case KlarApi.settle reply model.keys of
                ( _, Ok () ) ->
                    let
                        -- The same days set again are a new stretch from here on, also when the answer to the first was lost.
                        ( openings, keys ) =
                            KlarApi.newKeys model.openings
                    in
                    ( { model | sending = False, openings = openings, keys = keys, items = Remote.refresh model.items }
                    , Away.mine Got
                    , [ Notify Theme.Success (Copy.ended (Context.locale ctx)), Reload ]
                    )

                ( keys, Err failure ) ->
                    failed ctx failure { model | keys = keys }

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
            send (Away.set { from = from, to = to, note = model.note }) Saved { model | days = days, errors = noErrors }


{-| Both change what is there once: a stretch that is set or ended again after a lost answer is the same one.
-}
send : Api.Write a -> (KlarApi.Reply a -> Msg) -> Model -> ( Model, Cmd Msg, List Out )
send request toMsg model =
    Api.write request toMsg model.keys
        |> (\( keys, cmd ) -> ( { model | keys = keys, sending = True, errors = noErrors }, cmd, [] ))


failed : Context -> Problem -> Model -> ( Model, Cmd Msg, List Out )
failed ctx failure model =
    let
        field name =
            Dict.get name (KlarApi.fields failure)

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
                    Just (Api.message (Context.locale ctx) failure)

                else
                    Nothing
            }
      }
    , Cmd.none
    , if KlarApi.sessionEnded failure then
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
