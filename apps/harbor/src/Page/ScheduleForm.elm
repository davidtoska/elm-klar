module Page.ScheduleForm exposing (Model, Msg, Target(..), cancel, check, failed, focusWrong, init, isDirty, jobId, update, view)

{-| The "Schedule work item" dialog (H29), the way to a booking without a gesture: the work, the team
or van, the start on the wall clock, and how long. `check` gives the fields of the command, or the
form with its errors; the page sends it. A time the spring change skips is refused here, and the hour
the autumn change repeats is asked about, because only a typed time can be either.
-}

import Api
import Api.Schedule exposing (Booking, Job, Resource)
import Context exposing (Context)
import Copy.Schedule as T
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Date as Date
import Klar.DateTimePicker as DateTimePicker
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import LocalMoment
import Route
import Time


{-| A new booking of a job from the backlog (chosen in the dialog), or a booking to move.
-}
type Target
    = New
    | Move Booking


type alias Model =
    { target : Target
    , job : Select.State String
    , resource : Select.State String
    , start : DateTimePicker.State
    , hours : NumberInput.State
    , second : Bool
    , reason : String
    , errors : Dict String String
    , opened : Filled
    }


{-| What the fields hold, or the text in them that is no value yet, to compare with what they held when the dialog was opened.
-}
type alias Filled =
    { job : Maybe String
    , resource : Maybe String
    , day : Maybe Date.Date
    , time : Maybe TimePicker.Time
    , startText : { date : String, time : String }
    , hours : String
    , second : Bool
    , reason : String
    }


type Msg
    = JobMsg (Select.Msg String)
    | ResourceMsg (Select.Msg String)
    | StartMsg DateTimePicker.Msg
    | HoursMsg NumberInput.Msg
    | SecondChosen Bool
    | ReasonTyped String
    | NoOp


init : Time.Zone -> Target -> { job : Maybe String, resource : Maybe String, start : Maybe Time.Posix, hours : Float } -> Model
init zone target known =
    let
        model =
            { target = target
            , job = Select.init "booking-job" |> Select.setValue known.job
            , resource = Select.init "booking-resource" |> Select.setValue known.resource
            , start = DateTimePicker.init "booking-start" |> DateTimePicker.setValue (Maybe.map (DateTimePicker.fromPosix zone) known.start)
            , hours = NumberInput.init "booking-hours" |> NumberInput.setValue (Just known.hours)
            , second = False
            , reason = ""
            , errors = Dict.empty
            , opened = { job = Nothing, resource = Nothing, day = Nothing, time = Nothing, startText = { date = "", time = "" }, hours = "", second = False, reason = "" }
            }
    in
    { model | opened = filled model }


filled : Model -> Filled
filled model =
    { job = Select.value model.job
    , resource = Select.value model.resource
    , day = DateTimePicker.date model.start
    , time = DateTimePicker.time model.start
    , startText = DateTimePicker.text model.start
    , hours = NumberInput.value model.hours |> Maybe.map String.fromFloat |> Maybe.withDefault (NumberInput.text model.hours)
    , second = model.second
    , reason = model.reason
    }


{-| Something is changed since the dialog was opened. What it was opened with (the booking, or the hours that
were marked in the grid) is not the person's typing.
-}
isDirty : Model -> Bool
isDirty model =
    filled model /= model.opened


jobId : Model -> Maybe String
jobId model =
    case model.target of
        Move booking ->
            Just booking.workItem

        New ->
            Select.value model.job


{-| The chosen job's own estimate fills the duration.
-}
update : List Job -> Msg -> Model -> ( Model, Cmd Msg )
update jobs msg model =
    case msg of
        JobMsg inner ->
            let
                ( job, cmd ) =
                    Select.update inner model.job

                chosen =
                    if Select.value job == Select.value model.job then
                        Nothing

                    else
                        List.filter (\j -> Just j.id == Select.value job) jobs |> List.head
            in
            ( { model
                | job = job
                , hours =
                    case chosen of
                        Just j ->
                            NumberInput.setValue (Just (toFloat j.hours)) model.hours

                        Nothing ->
                            model.hours
              }
            , Cmd.map JobMsg cmd
            )

        ResourceMsg inner ->
            Select.update inner model.resource |> (\( resource, cmd ) -> ( { model | resource = resource }, Cmd.map ResourceMsg cmd ))

        StartMsg inner ->
            DateTimePicker.update inner model.start |> (\( start, cmd ) -> ( { model | start = start }, Cmd.map StartMsg cmd ))

        HoursMsg inner ->
            NumberInput.update inner model.hours |> (\( hours, cmd ) -> ( { model | hours = hours }, Cmd.map HoursMsg cmd ))

        SecondChosen second ->
            ( { model | second = second }, Cmd.none )

        ReasonTyped reason ->
            ( { model | reason = reason }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


{-| The fields of `book` or `rebook`, or the form with what is wrong.
-}
check : Context -> Model -> Result Model (List ( String, String ))
check ctx model =
    let
        locale =
            ctx.locale

        need key maybe message =
            if maybe == Nothing then
                Just ( key, message locale )

            else
                Nothing

        moment =
            DateTimePicker.value model.start |> Maybe.map (LocalMoment.read (Settings.zone ctx.settings))

        start =
            case moment of
                Just (LocalMoment.Once at) ->
                    Just at

                Just (LocalMoment.Twice first second) ->
                    Just
                        (if model.second then
                            second

                         else
                            first
                        )

                _ ->
                    Nothing

        hours =
            NumberInput.value model.hours |> Maybe.andThen (atLeast 0.5)

        errors =
            List.filterMap identity
                [ need "job" (jobId model) T.chooseWorkError
                , need "resource" (Select.value model.resource) T.chooseResourceError
                , if moment == Just LocalMoment.Never then
                    Just ( "start", T.missingTime locale )

                  else
                    need "start" start T.startError
                , need "end" hours T.hoursError
                ]
    in
    case ( Select.value model.resource, start, hours ) of
        ( Just resource, Just from, Just long ) ->
            if List.isEmpty errors then
                Ok
                    [ ( "resource", resource )
                    , ( "start", Date.posixToIso from )
                    , ( "end", Date.posixToIso (Time.millisToPosix (Time.posixToMillis from + round (long * 3600000))) )
                    , ( "zone", "Europe/Oslo" )
                    , ( "reason", String.trim model.reason )
                    ]

            else
                Err { model | errors = Dict.fromList errors }

        _ ->
            Err { model | errors = Dict.fromList errors }


atLeast : Float -> Float -> Maybe Float
atLeast least value =
    if value >= least then
        Just value

    else
        Nothing


{-| The fields of `unbook`: only the reason, which is needed.
-}
cancel : Context -> Model -> Result Model (List ( String, String ))
cancel ctx model =
    if String.trim model.reason == "" then
        Err { model | errors = Dict.singleton "reason" (T.reasonError ctx.locale) }

    else
        Ok [ ( "reason", String.trim model.reason ) ]


{-| The focus on the first field with an error, in the order of the form.
-}
focusWrong : Model -> Cmd Msg
focusWrong model =
    [ ( "job", "booking-job" ), ( "resource", "booking-resource" ), ( "start", "booking-start-date" ), ( "end", "booking-hours" ), ( "reason", "booking-reason" ) ]
        |> List.filter (\( key, _ ) -> Dict.member key model.errors)
        |> List.head
        |> Maybe.map (\( _, id ) -> Klar.focus id NoOp)
        |> Maybe.withDefault Cmd.none


{-| The server's refusal, at its field when it names one of these.
-}
failed : Locale -> Remote.Problem -> Model -> Model
failed locale failure model =
    if List.any (\key -> Dict.member key (KlarApi.fields failure)) [ "resource", "start", "end", "reason" ] then
        { model | errors = KlarApi.fields failure }

    else
        { model | errors = Dict.singleton "" (Api.message locale failure) }


view : Context -> List Job -> List Resource -> Model -> Html Msg
view ctx jobs resources model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        error key =
            Dict.get key model.errors

        jobLabel job =
            String.join " · " (List.filter ((/=) "") [ job.title, job.customer, job.site ])

        repeated =
            case DateTimePicker.value model.start |> Maybe.map (LocalMoment.read (Settings.zone settings)) of
                Just (LocalMoment.Twice _ _) ->
                    True

                _ ->
                    False
    in
    Layout.stack [ Layout.gap 4 ]
        [ case error "" of
            Just message ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title (T.refused locale), Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , case model.target of
            Move booking ->
                Layout.stack [ Layout.gap 1 ]
                    [ Text.paragraph (String.join " · " (List.filter ((/=) "") [ booking.title, booking.customer ]))
                    , Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "work-items" booking.workItem))) (T.openWork locale)
                    ]

            New ->
                Select.view JobMsg
                    [ Select.label (T.workItem locale)
                    , Select.placeholder (T.chooseWork locale)
                    , Select.options (List.map (\j -> Select.option j.id (jobLabel j)) jobs)
                    , Select.errorMaybe (error "job")
                    , Select.required
                    , Select.settings settings
                    ]
                    model.job
        , Select.view ResourceMsg
            [ Select.label (T.resource locale)
            , Select.placeholder (T.chooseResource locale)
            , Select.options (List.map (\r -> Select.option r.id r.name) resources)
            , Select.errorMaybe (error "resource")
            , Select.required
            , Select.settings settings
            ]
            model.resource
        , DateTimePicker.view StartMsg
            [ DateTimePicker.label (T.start locale)
            , DateTimePicker.hint (T.startHint locale)
            , DateTimePicker.step 30
            , DateTimePicker.errorMaybe (error "start")
            , DateTimePicker.required
            , DateTimePicker.settings settings
            ]
            model.start
        , if repeated then
            SegmentedControl.view
                [ SegmentedControl.id "booking-second"
                , SegmentedControl.label (T.repeated locale)
                , SegmentedControl.options [ SegmentedControl.option False (T.firstTime locale), SegmentedControl.option True (T.secondTime locale) ]
                , SegmentedControl.selected model.second
                , SegmentedControl.onChange SecondChosen
                , SegmentedControl.settings settings
                ]

          else
            Html.text ""
        , NumberInput.view HoursMsg
            [ NumberInput.label (T.hours locale)
            , NumberInput.hint (T.hoursHint locale)
            , NumberInput.suffixText (T.hoursUnit locale)
            , NumberInput.min 0.5
            , NumberInput.max 12
            , NumberInput.step 0.5
            , NumberInput.decimals 1
            , NumberInput.errorMaybe (error "end")
            , NumberInput.settings settings
            ]
            model.hours
        , if model.target == New && ctx.user.actor.role /= "manager" then
            Html.text ""

          else
            TextArea.view
                [ TextArea.id "booking-reason"
                , TextArea.label (T.reason locale)
                , TextArea.hint
                    (if ctx.user.actor.role == "manager" then
                        T.reasonHintManager locale

                     else
                        T.reasonHint locale
                    )
                , TextArea.rows 2
                , TextArea.value model.reason
                , TextArea.onInput ReasonTyped
                , TextArea.errorMaybe (error "reason")
                , TextArea.settings settings
                ]
        ]
