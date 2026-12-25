module Page.Settings exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| The person's own settings (screen 24, N19b): how the app looks, which takes effect at once;
how the calendar opens and what a new event starts with, saved with a button; and the working hours.
-}

import Api exposing (Failure)
import Api.EventEdit
import Api.People as People exposing (Detail)
import Api.Settings as Settings exposing (Personal, Settings)
import Api.Write as Write
import Context exposing (Context, Out(..))
import Copy.Search
import Copy.Settings as Copy
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings
import Klar.Theme as Theme
import Page.People.Hours as Hours
import Page.Settings.Delegates as Delegates
import WriteKey



-- THE FORM


type alias Fields =
    { zone : Form.Field (Maybe String)
    , second : Form.Field (Maybe String)
    , weekStart : Form.Field (Maybe Int)
    , view : Form.Field (Maybe String)
    , minutes : Form.Field (Maybe Float)
    , reminder : Form.Field (Maybe Int)
    }


type alias Values =
    { zone : String, second : String, weekStart : Int, view : String, minutes : Float, reminder : Int }


{-| The empty text is a choice of its own: "the same as this device", and no second zone.
-}
form : Form.Form () Fields Values
form =
    Spec.define "settings" Fields Values
        |> Spec.with (Spec.choice Ids.string "Time zone" |> Spec.label Copy.zone |> Spec.required |> Spec.serverKey "zone")
        |> Spec.with (Spec.choice Ids.string "Second time zone" |> Spec.label Copy.secondZone |> Spec.required |> Spec.serverKey "secondZone")
        |> Spec.with (Spec.choice Ids.int "Week starts on" |> Spec.label Copy.weekStart |> Spec.required |> Spec.serverKey "weekStart")
        |> Spec.with (Spec.choice Ids.string "Opens in" |> Spec.label Copy.defaultView |> Spec.required |> Spec.serverKey "defaultView")
        |> Spec.with (Spec.number "Length" |> Spec.label Copy.defaultLength |> Spec.range 5 480 |> Spec.whole |> Spec.required |> Spec.serverKey "defaultMinutes")
        |> Spec.with (Spec.choice Ids.int "Reminder" |> Spec.label Copy.reminder |> Spec.required |> Spec.serverKey "reminderMinutes")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Settings -> Form.State () -> Form.State ()
fill stored state =
    state
        |> Form.set fields.zone (Just stored.zone)
        |> Form.set fields.second (Just stored.second)
        |> Form.set fields.weekStart (Just stored.weekStart)
        |> Form.set fields.view (Just stored.view)
        |> Form.set fields.minutes (Just (toFloat stored.minutes))
        |> Form.set fields.reminder (Just stored.reminder)
        |> Form.markClean



-- MODEL


type alias Model =
    { personal : Remote Personal
    , form : Form.State ()
    , elsewhere : Maybe Settings
    , keys : WriteKey.State
    , zones : Remote (List String)
    , detail : Remote Detail
    , hours : Hours.Model
    , delegates : Delegates.Model
    }


type Msg
    = GotPersonal (Result Failure Personal)
    | GotZones (Result Failure (List String))
    | GotDetail (Result Failure Detail)
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Failure Settings)
    | ShowSaved Settings
    | Told
    | Look Klar.Settings.Settings
    | HoursMsg Hours.Msg
    | DelegatesMsg Delegates.Msg
    | Retry


init : Model
init =
    { personal = Remote.NotAsked
    , form = Form.init form
    , elsewhere = Nothing
    , keys = WriteKey.init "settings"
    , zones = Remote.NotAsked
    , detail = Remote.NotAsked
    , hours = Hours.init ""
    , delegates = Delegates.init
    }


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form || Hours.isDirty model.hours


enter : Context -> Model -> ( Model, Cmd Msg )
enter ctx model =
    let
        ( delegates, delegatesCmd ) =
            Delegates.enter model.delegates
    in
    ( { model
        | personal = Remote.refresh model.personal
        , detail = Remote.refresh model.detail
        , zones = Remote.refresh model.zones
        , delegates = delegates
      }
    , Cmd.batch [ Cmd.map DelegatesMsg delegatesCmd, Settings.fetch GotPersonal, People.detail ctx.user.email GotDetail, Api.EventEdit.zones GotZones ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        GotPersonal result ->
            let
                next =
                    { model | personal = Remote.settle model.personal (Result.mapError Api.toProblem result) }
            in
            case result of
                Ok personal ->
                    ( if Form.isDirty model.form then
                        next

                      else
                        { next | form = fill personal.settings model.form, elsewhere = Nothing }
                    , Cmd.none
                    , []
                    )

                Err failure ->
                    ( next, Cmd.none, lost failure )

        GotZones result ->
            ( { model | zones = Remote.settle model.zones (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        GotDetail result ->
            ( { model
                | detail = Remote.settle model.detail (Result.mapError Api.toProblem result)
                , hours = result |> Result.map (\detail -> Hours.fill detail model.hours) |> Result.withDefault model.hours
              }
            , Cmd.none
            , []
            )

        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, [] ))

        Save ->
            let
                attempt =
                    Form.submit l form model.form
            in
            case ( attempt.request, Remote.toMaybe model.personal ) of
                ( Just request, Just personal ) ->
                    let
                        values =
                            request.values

                        ( keys, cmd ) =
                            Write.send ctx.now
                                (Saved request.ticket)
                                (Settings.save
                                    { zone = values.zone
                                    , second = values.second
                                    , weekStart = values.weekStart
                                    , view = values.view
                                    , minutes = round values.minutes
                                    , reminder = values.reminder
                                    , version = personal.settings.version
                                    }
                                )
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket result ->
            let
                elsewhere =
                    Hours.stored Settings.decoder result

                ( state, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Copy.saved l) result |> Result.mapError (Hours.refused (elsewhere /= Nothing) l)) form model.form

                next =
                    { model | form = state }
            in
            case result of
                Ok stored ->
                    ( { next | elsewhere = Nothing, keys = WriteKey.confirm model.keys } |> store stored, Cmd.map FormMsg cmd, [ SettingsChanged ] )

                Err failure ->
                    case elsewhere of
                        Just stored ->
                            -- What was typed stays and goes on the version that is stored now.
                            ( { next | elsewhere = Just stored } |> store stored, Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "settings-elsewhere" Told ], [] )

                        Nothing ->
                            ( next, Cmd.map FormMsg cmd, lost failure )

        ShowSaved stored ->
            ( { model | form = fill stored (Form.init form), elsewhere = Nothing }, Cmd.map FormMsg (Form.focus fields.zone), [] )

        Told ->
            ( model, Cmd.none, [] )

        Look settings ->
            ( model, Cmd.none, [ Display settings ] )

        HoursMsg inner ->
            let
                ( hours, cmd, result ) =
                    Hours.update ctx (Remote.toMaybe model.detail) inner model.hours

                next =
                    { model | hours = hours }

                wrapped =
                    Cmd.map HoursMsg cmd
            in
            case result of
                Hours.Quiet ->
                    ( next, wrapped, [] )

                Hours.Changed detail ->
                    ( { next | detail = Remote.Loaded detail }, wrapped, [ SettingsChanged ] )

                Hours.Lost ->
                    ( next, wrapped, [ SessionLost ] )

                Hours.ReadAgain ->
                    ( next, Cmd.batch [ wrapped, People.detail ctx.user.email GotDetail ], [] )

        DelegatesMsg inner ->
            Delegates.update ctx inner model.delegates |> (\( delegates, cmd, outs ) -> ( { model | delegates = delegates }, Cmd.map DelegatesMsg cmd, outs ))

        Retry ->
            enter ctx model |> (\( next, cmd ) -> ( next, cmd, [] ))


store : Settings -> Model -> Model
store stored model =
    { model | personal = Remote.map (\personal -> { personal | settings = stored }) model.personal }


lost : Failure -> List Out
lost failure =
    if failure.status == 401 then
        [ SessionLost ]

    else
        []



-- VIEW


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    Delegates.overlays ctx model.delegates |> List.map (Overlay.map DelegatesMsg)


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view [ PageHeader.title (Copy.settings l), PageHeader.subtitle (Copy.settingsSubtitle l) ]
        , appearance l ctx.settings
        , Card.view [ Card.title (Copy.calendarTitle l), Card.subtitle (Copy.calendarHelp l), Card.headingLevel 2 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings ctx.settings, RemoteView.id "settings-read" ]
                model.personal
                (\personal -> [ calendar ctx l model personal ])
            )
        , case Remote.toMaybe model.detail of
            Just _ ->
                Card.view [ Card.title (Copy.hoursTitle l), Card.headingLevel 2 ] [ Hours.view ctx model.hours |> Html.map HoursMsg ]

            _ ->
                -- An account that is not in the directory has no working hours to set.
                Html.text ""
        , Delegates.view ctx model.delegates |> Html.map DelegatesMsg
        ]


appearance : Locale -> Klar.Settings.Settings -> Html Msg
appearance l settings =
    let
        choice label id options selected change =
            Layout.stack [ Layout.gap 1 ]
                [ SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label label
                    , SegmentedControl.id id
                    , SegmentedControl.options (List.map (\( value, name ) -> SegmentedControl.option value name) options)
                    , SegmentedControl.selected selected
                    , SegmentedControl.onChange (\value -> Look (change value settings))
                    ]
                ]
    in
    Card.view [ Card.title (Copy.appearance l), Card.subtitle (Copy.appearanceHelp l), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ choice (Copy.language l) "settings-language" [ ( Locale.en, Copy.Search.english ), ( Locale.nb, Copy.Search.norwegian ) ] (Klar.Settings.locale settings) Klar.Settings.withLocale
            , choice (Copy.mode l) "settings-mode" [ ( Theme.Light, Copy.light l ), ( Theme.Dark, Copy.dark l ), ( Theme.System, Copy.system l ) ] (Klar.Settings.mode settings) Klar.Settings.withMode
            , choice (Copy.density l) "settings-density" (List.map (\d -> ( d, Copy.densityName l d )) [ Theme.Compact, Theme.Normal, Theme.Comfortable ]) (Klar.Settings.density settings) Klar.Settings.withDensity
            ]
        ]


calendar : Context -> Locale -> Model -> Personal -> Html Msg
calendar ctx l model personal =
    let
        v =
            Form.bind l FormMsg form model.form

        zones first =
            Remote.map (\names -> Select.option "" (first l) :: List.map (\name -> Select.option name name) names) model.zones

        fixed list =
            Remote.Loaded list

        typed =
            Form.get fields.minutes model.form |> Maybe.map round |> Maybe.withDefault personal.settings.minutes

        reminders =
            personal.settings.reminder
                :: [ 0, 5, 10, 15, 30, 60, 120, 1440 ]
                |> List.sort
                |> List.foldr
                    (\n list ->
                        if List.member n list then
                            list

                        else
                            n :: list
                    )
                    []
    in
    FormLayout.view [ FormLayout.id "settings-form", FormLayout.onSubmit Save, FormLayout.settings ctx.settings ]
        [ case model.elsewhere of
            Just stored ->
                Alert.view
                    [ Alert.tone Theme.Warning
                    , Alert.id "settings-elsewhere"
                    , Alert.settings ctx.settings
                    , Alert.actions [ Button.view [ Button.id "settings-show-saved", Button.onClick (ShowSaved stored), Button.settings ctx.settings ] (Copy.showSaved l) ]
                    ]
                    (Copy.changedElsewhere l)

            Nothing ->
                Html.text ""
        , Form.summary v
        , FormLayout.grid 2
            [ Form.select v fields.zone (zones Copy.asDevice) [ Select.hint (Copy.zoneHelp l) ]
            , Form.select v fields.second (zones Copy.noZone) []
            , Form.select v fields.view (fixed (List.map (\key -> Select.option key (Copy.viewName l key)) [ "day", "workWeek", "week", "month", "agenda" ])) []
            , Form.select v fields.weekStart (fixed [ Select.option 1 (Copy.monday l), Select.option 0 (Copy.sunday l) ]) []
            , Form.numberInput v fields.minutes [ NumberInput.hint (Copy.lengthHelp personal.speedy (Settings.eventMinutes personal typed) l) ]
            , Form.select v fields.reminder (fixed (List.map (\n -> Select.option n (Copy.reminderAt l n)) reminders)) [ Select.hint (Copy.reminderHelp l) ]
            ]
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Button.view [ Button.primary, Button.submit, Button.id "settings-save", Button.settings ctx.settings ] (Copy.save l)
            ]
        ]
