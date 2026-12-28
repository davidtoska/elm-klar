module Page.Booking.Wizard exposing (Model, Msg, enter, init, isDirty, left, update, view)

{-| A booking page in four steps (E1): what it is called and where, the times of the week, the rules, and
a look at it all before it is saved. The same steps change a page, at the version it was read at.
-}

import Api
import Api.Booking as Booking exposing (Page, Values)
import Api.EventEdit
import Api.RoomRecords exposing (Room)
import Context exposing (Context, Out(..))
import Copy.Booking as Copy
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Links
import Page.Booking.Offer as Offer
import Page.Left as Left
import Page.People.HourRows as HourRows
import Page.People.Hours as Hours
import Page.Status as Status
import Slots



-- THE FORM


type Step
    = PageStep
    | TimesStep
    | RulesStep
    | ReviewStep


type alias Fields =
    { title : Form.Field String
    , slug : Form.Field String
    , description : Form.Field String
    , location : Form.Field String
    , room : Form.Field (Maybe String)
    , zone : Form.Field (Maybe String)
    , windows : Form.Field (Form.Rows HourRows.Fields)
    , minutes : Form.Field (Maybe Float)
    , step : Form.Field (Maybe Float)
    , before : Form.Field (Maybe Float)
    , after : Form.Field (Maybe Float)
    , notice : Form.Field (Maybe Int)
    , daysAhead : Form.Field (Maybe Float)
    , dailyCap : Form.Field (Maybe Float)
    }


{-| The keys of the fields are the English words, whatever the language is.
-}
form : Form.Form Step Fields Values
form =
    let
        make title slug description location room zone windows minutes step before after notice daysAhead dailyCap =
            { title = title
            , slug = slug
            , description = Maybe.withDefault "" description
            , location = Maybe.withDefault "" location
            , roomId = room
            , zone = zone
            , windows = List.map HourRows.hourOf windows
            , minutes = round minutes
            , step = round step
            , before = round before
            , after = round after
            , notice = notice
            , daysAhead = round daysAhead
            , dailyCap = round dailyCap
            }

        number name label low high start key =
            Spec.number name |> Spec.label label |> Spec.range low high |> Spec.whole |> Spec.required |> Spec.initial (Just start) |> Spec.serverKey key
    in
    Spec.define "booking" Fields make
        |> Spec.step PageStep Copy.steps.page
        |> Spec.with (Spec.text "Title" |> Spec.label Copy.title |> Spec.required |> Spec.serverKey "title")
        |> Spec.with (Spec.text "Address" |> Spec.label Copy.slugLabel |> Spec.required |> Spec.rules [ Validate.custom Slots.isSlug Copy.slugShape ] |> Spec.serverKey "slug")
        |> Spec.with (Spec.text "Description" |> Spec.label Copy.description |> Spec.serverKey "description")
        |> Spec.with (Spec.text "Where" |> Spec.label Copy.where_ |> Spec.serverKey "location")
        |> Spec.with (Spec.choice Ids.string "Room" |> Spec.label Copy.room |> Spec.required |> Spec.initial (Just "") |> Spec.serverKey "roomId")
        |> Spec.step TimesStep Copy.steps.times
        |> Spec.with (Spec.choice Ids.string "Time zone" |> Spec.label Copy.zone |> Spec.required |> Spec.serverKey "zone")
        |> Spec.with (HourRows.spec "windows" |> Spec.label Copy.times |> Spec.atLeast 1)
        |> Spec.step RulesStep Copy.steps.rules
        |> Spec.with (number "Length" Copy.duration 5 480 30 "minutes")
        |> Spec.with (number "Starts every" Copy.step 5 480 30 "stepMinutes")
        |> Spec.with (number "Free before" Copy.before 0 240 0 "bufferBefore")
        |> Spec.with (number "Free after" Copy.after 0 240 0 "bufferAfter")
        |> Spec.with (Spec.choice Ids.int "Notice" |> Spec.label Copy.notice |> Spec.required |> Spec.initial (Just 240) |> Spec.serverKey "noticeMinutes")
        |> Spec.with (number "Days ahead" Copy.daysAhead 1 180 30 "daysAhead")
        |> Spec.with (number "Most in a day" Copy.limit 0 50 0 "dailyCap")
        |> Spec.step ReviewStep Copy.steps.review
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| A new page offers the hours of an ordinary week; the owner takes away what does not fit.
-}
blank : Context -> Form.State Step
blank ctx =
    Form.init form
        |> Form.set fields.zone (Just ctx.zoneName)
        |> Form.fillRows fields.windows HourRows.put (List.map (\n -> { weekday = n, from = "09:00", to = "15:00" }) (List.range 1 5))
        |> Form.markClean


fill : Page -> Form.State Step -> Form.State Step
fill page =
    Form.set fields.title page.title
        >> Form.set fields.slug page.slug
        >> Form.set fields.description page.description
        >> Form.set fields.location page.location
        >> Form.set fields.room (Just page.roomId)
        >> Form.set fields.zone (Just page.zone)
        >> Form.fillRows fields.windows HourRows.put page.windows
        >> Form.set fields.minutes (Just (toFloat page.minutes))
        >> Form.set fields.step (Just (toFloat page.step))
        >> Form.set fields.before (Just (toFloat page.before))
        >> Form.set fields.after (Just (toFloat page.after))
        >> Form.set fields.notice (Just page.notice)
        >> Form.set fields.daysAhead (Just (toFloat page.daysAhead))
        >> Form.set fields.dailyCap (Just (toFloat page.dailyCap))
        >> Form.markClean



-- MODEL


type alias Model =
    { id : Maybe String
    , base : Remote Page
    , elsewhere : Bool
    , form : Form.State Step
    , zones : Remote (List String)
    , rooms : Remote (List Room)
    , keys : KlarApi.Keys
    }


type Msg
    = GotPage (Result Problem Booking.Detail)
    | GotZones (Result Problem (List String))
    | GotRooms (Result Problem (List Room))
    | FormMsg Form.Msg
    | Next
    | Previous
    | Saved Submission.Ticket (KlarApi.Reply Page)
    | ShowSaved
    | Told
    | Retry


init : String -> Model
init seed =
    { id = Nothing
    , base = Remote.NotAsked
    , elsewhere = False
    , form = Form.init form
    , zones = Remote.NotAsked
    , rooms = Remote.NotAsked
    , keys = KlarApi.keys (seed ++ "-booking-form")
    }


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


enter : Context -> Maybe String -> Model -> ( Model, Cmd Msg )
enter ctx id model =
    let
        fresh =
            init ""
    in
    ( { fresh | id = id, base = Remote.Loading, form = blank ctx, zones = Remote.refresh model.zones, rooms = Remote.refresh model.rooms, keys = model.keys }
    , Cmd.batch
        [ id |> Maybe.map (\page -> Booking.detail page GotPage) |> Maybe.withDefault Cmd.none
        , Api.EventEdit.zones GotZones
        , Booking.rooms GotRooms
        ]
    )


{-| The answer to a save of a form that was left before it came: the form on the screen stays as it is.
-}
left : Locale -> Msg -> Model -> ( Model, List Out )
left l msg model =
    case msg of
        Saved _ reply ->
            KlarApi.settle reply model.keys
                |> Tuple.mapBoth (\keys -> { model | keys = keys }) (Left.answered l (.title >> Copy.saved l))

        _ ->
            ( model, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        GotPage result ->
            ( { model
                | base = Remote.settle model.base (Result.map .page result)
                , form = result |> Result.map (\detail -> fill detail.page model.form) |> Result.withDefault model.form
              }
            , Cmd.none
            , []
            )

        GotZones result ->
            ( { model | zones = Remote.settle model.zones result }, Cmd.none, [] )

        GotRooms result ->
            ( { model | rooms = Remote.settle model.rooms result }, Cmd.none, [] )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = follow model.form state }, Cmd.map FormMsg cmd, [] )

        Next ->
            let
                next =
                    Form.advance form model.form

                attempt =
                    Form.submit l form next.state
            in
            case ( next.submit, attempt.request ) of
                ( Just _, Just request ) ->
                    let
                        ( keys, cmd ) =
                            Api.write
                                (case Remote.toMaybe model.base of
                                    Just page ->
                                        Booking.change page request.values

                                    Nothing ->
                                        Booking.create request.values
                                )
                                (Saved request.ticket)
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

                ( Just _, Nothing ) ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

                ( Nothing, _ ) ->
                    ( { model | form = next.state }, Cmd.map FormMsg next.cmd, [] )

        Previous ->
            Form.back form model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, [] ))

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (Result.map (.title >> Copy.saved l) result |> Result.mapError refused) form model.form

                refused =
                    Hours.refused (Hours.stored Booking.pageDecoder result /= Nothing) l

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok page ->
                    ( { next | form = Form.markClean state }
                    , Cmd.map FormMsg cmd
                    , [ Notify Theme.Success
                            (if model.id == Nothing then
                                Copy.created l page.title

                             else
                                Copy.saved l page.title
                            )
                      , Go (Links.bookingPage page.id)
                      ]
                    )

                Err failure ->
                    case Hours.stored Booking.pageDecoder result of
                        Just stored ->
                            -- Saving again is then at the stored version: the person has been told. The form's own command
                            -- would move the focus to its empty summary.
                            ( { next | base = Remote.Loaded stored, elsewhere = True }, Klar.focus "booking-elsewhere" Told, [] )

                        Nothing ->
                            ( next
                            , Cmd.map FormMsg cmd
                            , if KlarApi.sessionEnded failure then
                                [ SessionLost ]

                              else
                                []
                            )

        ShowSaved ->
            ( { model
                | elsewhere = False
                , form = Remote.toMaybe model.base |> Maybe.map (\page -> fill page model.form) |> Maybe.withDefault model.form
              }
            , Klar.focus "booking-next" Told
            , []
            )

        Told ->
            ( model, Cmd.none, [] )

        Retry ->
            enter ctx model.id model |> (\( next, cmd ) -> ( next, cmd, [] ))


{-| The address follows the title until somebody writes one; the steps between the times follow the
length in the same way.
-}
follow : Form.State Step -> Form.State Step -> Form.State Step
follow old state =
    let
        slugFollows =
            Form.get fields.slug old == Slots.slugOf (Form.get fields.title old) && Form.get fields.slug state == Form.get fields.slug old

        stepFollows =
            Form.get fields.step old == Form.get fields.minutes old && Form.get fields.step state == Form.get fields.step old
    in
    state
        |> (if slugFollows && Form.get fields.title state /= Form.get fields.title old then
                Form.set fields.slug (Slots.slugOf (Form.get fields.title state))

            else
                identity
           )
        |> (if stepFollows && Form.get fields.minutes state /= Form.get fields.minutes old then
                Form.set fields.step (Form.get fields.minutes state)

            else
                identity
           )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    Status.ofRecord ctx { href = Links.bookingPages, label = Copy.back (Context.locale ctx) } model.base (\_ -> viewRecord ctx model)


viewRecord : Context -> Model -> Html Msg
viewRecord ctx model =
    let
        l =
            Context.locale ctx

        ( title, back ) =
            case ( model.id, Remote.toMaybe model.base ) of
                ( Just id, Just page ) ->
                    ( Copy.edit l ++ " " ++ page.title, { href = Links.bookingPage id, label = page.title } )

                ( Just id, Nothing ) ->
                    ( Copy.edit l, { href = Links.bookingPage id, label = Copy.back l } )

                ( Nothing, _ ) ->
                    ( Copy.new l, { href = Links.bookingPages, label = Copy.back l } )
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view [ PageHeader.title title, PageHeader.backLink back ]
            :: (if model.id == Nothing then
                    [ viewForm ctx model ]

                else
                    RemoteView.view [ RemoteView.id "booking-form-read", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                        model.base
                        (\_ -> [ viewForm ctx model ])
               )
        )


viewForm : Context -> Model -> Html Msg
viewForm ctx model =
    let
        l =
            Context.locale ctx

        v =
            Form.bind l FormMsg form model.form

        step =
            Form.currentStep form model.form
    in
    FormLayout.view [ FormLayout.id "booking-form", FormLayout.onSubmit Next, FormLayout.settings ctx.settings ]
        [ Form.stepper v [ Stepper.ariaLabel (Copy.form l) ]
        , if model.elsewhere then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.id "booking-elsewhere"
                , Alert.settings ctx.settings
                , Alert.actions [ Button.view [ Button.id "booking-show-saved", Button.onClick ShowSaved, Button.settings ctx.settings ] (Copy.showSaved l) ]
                ]
                (Copy.changedElsewhere l)

          else
            Html.text ""
        , Form.summary v
        , Card.view []
            [ Form.stepBody v
                [ Layout.stack [ Layout.gap 4 ]
                    (case step of
                        Just PageStep ->
                            pageStep ctx v model

                        Just TimesStep ->
                            timesStep ctx v model

                        Just RulesStep ->
                            rulesStep l v model

                        _ ->
                            reviewStep ctx model
                    )
                ]
            ]
        , FormLayout.actions
            [ if step == Just PageStep then
                Html.text ""

              else
                Button.view [ Button.id "booking-back", Button.onClick Previous, Button.settings ctx.settings ] (Copy.previous l)
            , Submission.view [ FormLayout.onRetry Next, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Button.view [ Button.primary, Button.submit, Button.id "booking-next", Button.settings ctx.settings ]
                (if step == Just ReviewStep || step == Nothing then
                    Copy.save l

                 else
                    Copy.next l
                )
            ]
        ]


pageStep : Context -> Form.View Msg -> Model -> List (Html Msg)
pageStep ctx v model =
    let
        l =
            Context.locale ctx

        kept =
            -- A room that can no longer be chosen is still named in the list.
            case Remote.toMaybe model.base of
                Just page ->
                    if page.roomId == "" then
                        []

                    else
                        [ Select.option page.roomId page.roomName ]

                Nothing ->
                    []

        options rooms =
            Select.option "" (Copy.noRoom l)
                :: List.filter (\option -> not (List.member (Select.optionValue option) (List.map .id rooms))) kept
                ++ List.map (\room -> Select.option room.id room.name |> Select.withMeta room.site) rooms
    in
    [ Form.textInput v fields.title [ TextInput.hint (Copy.titleHelp l) ]
    , Form.textInput v fields.slug [ TextInput.prefixText "/book/", TextInput.hint (Copy.slugHelp l (Links.publicPage ctx (Form.get fields.slug model.form))), TextInput.maxLength 40 ]
    , Form.textArea v fields.description [ TextArea.hint (Copy.descriptionHelp l) ]
    , FormLayout.grid 2
        [ Form.textInput v fields.location [ TextInput.hint (Copy.whereHelp l) ]
        , Form.select v fields.room (Remote.map options model.rooms) [ Select.hint (Copy.roomHelp l), Select.onRetry Retry ]
        ]
    ]


timesStep : Context -> Form.View Msg -> Model -> List (Html Msg)
timesStep ctx v model =
    let
        l =
            Context.locale ctx

        withOwn names =
            case Form.get fields.zone model.form of
                Just own ->
                    if List.member own names then
                        names

                    else
                        own :: names

                Nothing ->
                    names
    in
    Form.select v fields.zone (Remote.map (withOwn >> List.map (\name -> Select.option name name)) model.zones) [ Select.hint (Copy.zoneHelp l), Select.onRetry Retry ]
        :: Text.secondary (Copy.timesHelp l)
        :: HourRows.view ctx v fields.windows model.form


rulesStep : Locale -> Form.View Msg -> Model -> List (Html Msg)
rulesStep l v model =
    let
        notices =
            List.filter (\n -> n >= 0) (Maybe.withDefault -1 (Form.get fields.notice model.form) :: [ 0, 60, 240, 1440, 2880, 10080 ])
                |> List.sort
                |> distinct
    in
    [ FormLayout.grid 2
        [ Form.numberInput v fields.minutes [ NumberInput.hint (Copy.minutesHelp l) ]
        , Form.numberInput v fields.step [ NumberInput.hint (Copy.stepHelp l) ]
        , Form.numberInput v fields.before []
        , Form.numberInput v fields.after []
        , Form.select v fields.notice (Remote.Loaded (List.map (\n -> Select.option n (Copy.noticeOf l n)) notices)) [ Select.hint (Copy.noticeHelp l) ]
        , Form.numberInput v fields.daysAhead [ NumberInput.hint (Copy.daysAheadHelp l) ]
        , Form.numberInput v fields.dailyCap [ NumberInput.hint (Copy.limitHelp l) ]
        ]
    ]


distinct : List Int -> List Int
distinct sorted =
    case sorted of
        first :: second :: rest ->
            if first == second then
                distinct (second :: rest)

            else
                first :: distinct (second :: rest)

        short ->
            short


reviewStep : Context -> Model -> List (Html Msg)
reviewStep ctx model =
    let
        l =
            Context.locale ctx
    in
    [ Text.paragraph (Copy.reviewHelp l { new = model.id == Nothing })
    , case Form.toValues l form model.form of
        Ok values ->
            DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                (DescriptionList.text (Copy.title l) values.title
                    :: DescriptionList.text (Copy.link l) (Links.publicPage ctx values.slug)
                    :: Offer.items l
                        { roomName = Remote.withDefault [] model.rooms |> List.filter (\room -> room.id == values.roomId) |> List.head |> Maybe.map .name |> Maybe.withDefault "" }
                        values
                )

        Err _ ->
            Html.text ""
    ]
