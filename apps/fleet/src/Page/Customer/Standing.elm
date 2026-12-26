module Page.Customer.Standing exposing (Model, Msg, dirty, failure, load, open, overlays, update, view)

{-| The standing orders of a customer (D3): a card on the customer page with each rule as a sentence
and its next five dates in the person's language, and a drawer that makes or changes one. A save
answers with the orders it made for the next 14 days.
-}

import Api exposing (Failure)
import Api.Customers exposing (Site)
import Api.Standing as Standing exposing (Answer, Standing)
import Clock
import Context exposing (Context)
import Copy.Failure as Failure
import Copy.Standing as Words
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Page.Customer.StandingForm as StandingForm exposing (fields, form)
import Ui
import Ui.Detail as Detail
import Ui.Discard as Discard


type alias Model =
    { customer : Int
    , rows : Remote (List Standing)
    , drawer : Drawer.State
    , discard : ConfirmDialog.State
    , editing : Maybe Standing
    , form : Form.State ()
    , picker : RecurrencePicker.State
    , opened : Maybe Recurrence.Rule
    , startOn : Date
    , busy : Maybe Int
    , problem : Maybe Failure
    , flash : Maybe (List String)
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    }


type Msg
    = GotRows (Result Failure (List Standing))
    | Retry
    | OpenNew
    | Edit Standing
    | Stop Standing
    | Generate Standing
    | Acted (Result Failure Answer)
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | PickerMsg RecurrencePicker.Msg
    | Cancel
    | DiscardMsg ConfirmDialog.Msg
    | Discard
    | Save
    | Saved Submission.Ticket (Result Failure Answer)
    | Focused


pickerId : String
pickerId =
    "standing-recurrence"


open : String -> Int -> ( Model, Cmd Msg )
open seed customer =
    ( { customer = customer
      , rows = Remote.Loading
      , drawer = Drawer.init "standing-drawer"
      , discard = Discard.init "standing-discard"
      , editing = Nothing
      , form = Form.markClean (Form.init form)
      , picker = RecurrencePicker.init pickerId (Date.fromEpochDay 0)
      , opened = Nothing
      , startOn = Date.fromEpochDay 0
      , busy = Nothing
      , problem = Nothing
      , flash = Nothing
      , attempt = Nothing
      , seed = seed
      , counter = 0
      }
    , load customer
    )


load : Int -> Cmd Msg
load customer =
    Api.get ("/api/standing-orders?customer=" ++ String.fromInt customer) (D.list Standing.decoder) GotRows


failure : Msg -> Maybe Failure
failure msg =
    let
        ended result =
            case result of
                Err f ->
                    if f.status == 401 then
                        Just f

                    else
                        Nothing

                Ok _ ->
                    Nothing
    in
    case msg of
        GotRows (Err f) ->
            Just f

        Acted result ->
            ended result

        Saved _ result ->
            ended result

        _ ->
            Nothing



-- UNSAVED CHANGES


{-| The drawer is open and something in it is not as it was when it opened.
-}
dirty : Model -> Bool
dirty model =
    Drawer.isOpen model.drawer && (Form.isDirty model.form || RecurrencePicker.value model.picker /= model.opened)



-- THE RULE


{-| The rule text and its dates of the next 26 weeks, from the later of its first day and today.
-}
ruleOf : Context -> Model -> Result String { rrule : String, startOn : String, dates : List String }
ruleOf ctx model =
    case RecurrencePicker.value model.picker of
        Nothing ->
            Err
                (RecurrencePicker.problem model.picker
                    |> Maybe.map (RecurrencePicker.problemText ctx.locale)
                    |> Maybe.withDefault (Words.word ctx.locale "chooseRepeat")
                )

        Just rule ->
            let
                today =
                    dayOf ctx

                from =
                    if Date.compare model.startOn today == LT then
                        today

                    else
                        model.startOn

                dates =
                    (Recurrence.between { start = model.startOn, from = from, to = Date.addDays 181 today } rule).dates
            in
            if List.isEmpty dates then
                Err (Words.word ctx.locale "noDates")

            else
                Ok { rrule = Recurrence.toRRule rule, startOn = Date.toIso model.startOn, dates = List.map Date.toIso dates }


dayOf : Context -> Date
dayOf ctx =
    Date.fromPosix (Settings.zone ctx.settings) ctx.now


{-| The picker's problem, as the form counts it.
-}
sync : Context -> Model -> Model
sync ctx model =
    let
        problems =
            case ruleOf ctx model of
                Err message ->
                    [ { field = pickerId, label = Words.word ctx.locale "repeats", message = message, step = Nothing } ]

                Ok _ ->
                    []
    in
    { model | form = Form.outside form problems model.form }



-- UPDATE


{-| The third part says that orders were made, so the page reads its list of orders again.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    let
        quiet next cmd =
            ( next, cmd, False )
    in
    case msg of
        GotRows result ->
            quiet { model | rows = Remote.settle model.rows (Result.mapError Api.failureProblem result) } Cmd.none

        Retry ->
            quiet { model | rows = Remote.refresh model.rows } (load model.customer)

        OpenNew ->
            openDrawer ctx "standing-new" Nothing model

        Edit row ->
            openDrawer ctx ("standing-edit-" ++ String.fromInt row.id) (Just row) model

        Stop row ->
            act row "PUT" ("/api/standing-orders/" ++ String.fromInt row.id) (Standing.stopBody row) model

        Generate row ->
            act row "POST" ("/api/standing-orders/" ++ String.fromInt row.id ++ "/generate") (E.object []) model

        Acted result ->
            let
                answered =
                    { model | busy = Nothing, attempt = Ui.attemptAnswered (errorOf result) model.attempt }
            in
            case result of
                Ok answer ->
                    ( { answered
                        | rows = Remote.refresh model.rows
                        , flash =
                            if answer.standing.active then
                                Just answer.made

                            else
                                Nothing
                      }
                    , Cmd.batch
                        [ load model.customer

                        -- Stop goes away with what it stopped, and "Make the orders" with the orders that were due
                        , Klar.focus
                            (if answer.standing.active then
                                "standing-flash"

                             else
                                "standing-edit-" ++ String.fromInt answer.standing.id
                            )
                            Focused
                        ]
                    , True
                    )

                Err f ->
                    quiet { answered | problem = Just f, rows = Remote.refresh model.rows } (Cmd.batch [ load model.customer, Klar.focus "standing-problem" Focused ])

        Focused ->
            quiet model Cmd.none

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( d, c ) -> quiet { model | drawer = d } (Cmd.map DrawerMsg c))

        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> quiet (sync ctx { model | form = state }) (Cmd.map FormMsg cmd))

        PickerMsg inner ->
            RecurrencePicker.update inner model.picker |> (\( picker, cmd ) -> quiet (sync ctx { model | picker = picker }) (Cmd.map PickerMsg cmd))

        Cancel ->
            if submitting model then
                quiet model Cmd.none

            else if dirty model then
                Discard.ask DiscardMsg model.discard |> (\( d, c ) -> quiet { model | discard = d } c)

            else
                Drawer.close model.drawer |> (\( d, c ) -> quiet { model | drawer = d } (Cmd.map DrawerMsg c))

        DiscardMsg inner ->
            ConfirmDialog.update inner model.discard |> (\( d, c ) -> quiet { model | discard = d } (Cmd.map DiscardMsg c))

        Discard ->
            Drawer.close model.drawer |> (\( d, c ) -> quiet { model | drawer = d, discard = Tuple.first (ConfirmDialog.close model.discard) } (Cmd.map DrawerMsg c))

        Save ->
            if submitting model then
                quiet model Cmd.none

            else
                save ctx model

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (.made >> Words.made ctx.locale) |> Result.mapError Api.submissionError)
                        form
                        model.form

                answered =
                    { model | form = state, attempt = Ui.attemptAnswered (errorOf result) model.attempt }
            in
            case result of
                Ok answer ->
                    let
                        ( drawer, closing ) =
                            Drawer.close model.drawer
                    in
                    ( { answered | drawer = drawer, form = Form.markClean state, flash = Just answer.made, rows = Remote.refresh model.rows }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closing, load model.customer ]
                    , True
                    )

                Err _ ->
                    quiet answered (Cmd.map FormMsg cmd)


errorOf : Result a b -> Maybe a
errorOf result =
    case result of
        Err e ->
            Just e

        Ok _ ->
            Nothing


openDrawer : Context -> String -> Maybe Standing -> Model -> ( Model, Cmd Msg, Bool )
openDrawer ctx opener editing model =
    let
        start =
            editing |> Maybe.andThen (.startOn >> Date.fromIso) |> Maybe.withDefault (dayOf ctx)

        blank =
            RecurrencePicker.init pickerId start

        picker =
            case Maybe.map (.rrule >> Recurrence.fromRRule { start = start }) editing of
                Just (Ok rule) ->
                    RecurrencePicker.setValue (Just rule) blank

                _ ->
                    blank

        ( drawer, cmd ) =
            Drawer.open opener (Drawer.setInitialFocus [ Form.domId fields.address ] model.drawer)
    in
    ( sync ctx
        { model
            | drawer = drawer
            , editing = editing
            , startOn = start
            , picker = picker
            , opened = RecurrencePicker.value picker
            , form = Form.init form |> (Maybe.map StandingForm.fill editing |> Maybe.withDefault identity) |> Form.markClean
            , flash = Nothing
            , problem = Nothing
            , attempt = Nothing
        }
    , Cmd.map DrawerMsg cmd
    , False
    )


act : Standing -> String -> String -> E.Value -> Model -> ( Model, Cmd Msg, Bool )
act row method path body model =
    if model.busy /= Nothing then
        ( model, Cmd.none, False )

    else
        let
            ( key, attempt ) =
                Ui.attemptKey (model.seed ++ "-act-" ++ String.fromInt model.counter) model.attempt (path ++ E.encode 0 body)
        in
        ( { model | busy = Just row.id, problem = Nothing, flash = Nothing, attempt = attempt, counter = model.counter + 1 }
        , Api.send method path (Just key) (Just body) Standing.answerDecoder Acted
        , False
        )


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


save : Context -> Model -> ( Model, Cmd Msg, Bool )
save ctx model =
    let
        attempt =
            Form.submit ctx.locale form model.form

        next =
            { model | form = attempt.state }
    in
    case ( attempt.request, ruleOf ctx model ) of
        ( Just request, Ok rule ) ->
            let
                ( target, method, path ) =
                    case model.editing of
                        Just row ->
                            ( Err row.version, "PUT", "/api/standing-orders/" ++ String.fromInt row.id )

                        Nothing ->
                            ( Ok model.customer, "POST", "/api/standing-orders" )

                body =
                    StandingForm.encode target rule request.values

                ( key, remembered ) =
                    Ui.attemptKey (model.seed ++ "-save-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
            in
            ( { next | attempt = remembered, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Api.send method path (Just key) (Just body) Standing.answerDecoder (Saved request.ticket)
                ]
            , False
            )

        _ ->
            ( next, Cmd.map FormMsg attempt.cmd, False )



-- VIEW


{-| `sites` are the customer's; a standing order can be made and changed for those of the person's
own depots.
-}
view : Context -> Bool -> List Site -> Model -> Html Msg
view ctx mayWrite allSites model =
    let
        word =
            Words.word ctx.locale

        own =
            ownSites ctx allSites

        canWrite =
            mayWrite && not (List.isEmpty own)
    in
    Detail.card ctx
        (word "title")
        [ Layout.stack [ Layout.gap 3 ]
            (List.concat
                [ case model.flash of
                    Just numbers ->
                        [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "standing-flash", Alert.settings ctx.settings ] (Words.made ctx.locale numbers) ]

                    Nothing ->
                        [ Html.text "" ]
                , case model.problem of
                    Just f ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "standing-problem", Alert.settings ctx.settings ] (Failure.text ctx.locale f) ]

                    Nothing ->
                        [ Html.text "" ]
                , RemoteView.view [ RemoteView.id "standing-orders", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                    model.rows
                    (\rows ->
                        if List.isEmpty rows then
                            [ EmptyState.view [ EmptyState.title (word "none"), EmptyState.description (word "noneBody"), EmptyState.settings ctx.settings ] ]

                        else
                            [ Layout.stack [ Layout.gap 3 ] (List.intersperse Layout.divider (List.map (\row -> rowView ctx (canWrite && List.any (\site -> site.id == row.addressId) own) model row) rows)) ]
                    )
                , if canWrite then
                    [ Layout.row [] [ Button.view [ Button.secondary, Button.id "standing-new", Button.icon Icon.plus, Button.onClick OpenNew, Button.settings ctx.settings ] (word "new") ] ]

                  else
                    [ Html.text "" ]
                ]
            )
        ]


ownSites : Context -> List Site -> List Site
ownSites ctx =
    List.filter (\site -> Context.mayChange site.depotId ctx)


{-| The next five dates, in the person's language.
-}
nextDates : Context -> List String -> String
nextDates ctx dates =
    if List.isEmpty dates then
        Words.word ctx.locale "noMore"

    else
        Words.word ctx.locale "next" ++ ": " ++ String.join ", " (List.map (Format.dateShort ctx.locale) (List.take 5 (List.filterMap Date.fromIso dates)))


rowView : Context -> Bool -> Model -> Standing -> Html Msg
rowView ctx canWrite model row =
    let
        word =
            Words.word ctx.locale

        id name =
            Button.id ("standing-" ++ name ++ "-" ++ String.fromInt row.id)

        small attributes name =
            Button.view (attributes ++ [ id name, Button.small, Button.disabled (model.busy /= Nothing), Button.settings ctx.settings ]) (word name)

        buttons =
            if not canWrite then
                []

            else if row.active then
                [ if row.due > 0 then
                    small [ Button.secondary, Button.onClick (Generate row) ] "generate"

                  else
                    Html.text ""
                , small [ Button.ghost, Button.onClick (Edit row) ] "edit"
                , small [ Button.ghost, Button.onClick (Stop row) ] "stop"
                ]

            else
                -- the same place as Change of an active one: the focus goes there when Stop is gone
                [ Html.text ""
                , Button.view [ id "edit", Button.small, Button.ghost, Button.onClick (Edit row), Button.settings ctx.settings ] (word "resume")
                ]
    in
    Layout.stack [ Layout.gap 1, Layout.id ("standing-" ++ String.fromInt row.id) ]
        [ Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
            [ Text.strong (Words.rule ctx.locale row.startOn row.rrule)
            , if row.active then
                Html.text ""

              else
                Badge.view [ Badge.tone Theme.Neutral, Badge.settings ctx.settings ] (word "stopped")
            ]
        , Text.muted (row.street ++ ", " ++ row.city)
        , Text.muted
            (Words.summary ctx.locale
                { window = Clock.window row.windowFromMin row.windowToMin, parcels = row.parcels, weight = Ui.weight ctx.settings row.weightG, orders = row.orders }
            )
        , if row.active then
            Text.muted (nextDates ctx row.dates)

          else
            Html.text ""
        , if canWrite then
            Layout.row [ Layout.gap 2, Layout.wrap ] buttons

          else
            Html.text ""
        ]


overlays : Context -> List Site -> Model -> List (Overlay.Overlay Msg)
overlays ctx sites model =
    let
        word =
            Words.word ctx.locale

        busy =
            submitting model
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium
        , Drawer.busy busy
        , Drawer.onRequestClose Cancel
        , Drawer.footerStart [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form) ]
        , Drawer.footer
            [ Button.view [ Button.secondary, Button.id "standing-cancel", Button.onClick Cancel, Button.settings ctx.settings ] (word "cancel")
            , Button.view [ Button.primary, Button.id "standing-save", Button.onClick Save, Button.loading busy, Button.settings ctx.settings ] (word "save")
            ]
        , Drawer.settings ctx.settings
        ]
        model.drawer
        (word
            (if model.editing == Nothing then
                "new"

             else
                "editTitle"
            )
        )
        [ formView ctx (ownSites ctx sites) model ]
    , Discard.view ctx DiscardMsg Discard model.discard
    ]


formView : Context -> List Site -> Model -> Html Msg
formView ctx sites model =
    let
        s =
            ctx.settings

        word =
            Words.word ctx.locale

        bound =
            Form.bind ctx.locale FormMsg form model.form

        addresses =
            Remote.Loaded (List.map (\a -> Select.option a.id a.street |> Select.withDescription (a.postalCode ++ " " ++ a.city)) sites)
    in
    FormLayout.view [ FormLayout.id "standing-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving (submitting model) ]
        [ Form.summary bound
        , Form.select bound fields.address addresses [ Select.settings s ]
        , RecurrencePicker.view PickerMsg [ RecurrencePicker.label (word "repeats"), RecurrencePicker.settings s ] model.picker
        , FormLayout.grid 2
            [ Form.timePicker bound fields.from [ TimePicker.step 15, TimePicker.settings s ]
            , Form.timePicker bound fields.to [ TimePicker.step 15, TimePicker.settings s ]
            , Form.numberInput bound fields.weight [ NumberInput.suffixText "kg", NumberInput.settings s ]
            , Form.numberInput bound fields.volume [ NumberInput.suffixText "l", NumberInput.settings s ]
            , Form.numberInput bound fields.parcels [ NumberInput.settings s ]
            , Form.moneyInput bound fields.price [ MoneyInput.settings s ]
            ]
        , Form.switch bound fields.cooled [ Switch.settings s ]
        , Text.muted (word "saveHint")
        ]
