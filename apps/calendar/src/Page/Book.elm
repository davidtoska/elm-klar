module Page.Book exposing (Model, Msg, enter, init, update, view)

{-| A booking page as its visitor sees it (E2): choose a time on your own clock, say who you are, and get
the link that moves or cancels it. Drawn without the shell; nobody signs in.
-}

import Api exposing (Failure)
import Api.PublicBooking as Public exposing (Booking, Guest, Page)
import Api.Write as Write
import Browser.Dom as Dom
import Context exposing (Visitor)
import Copy.Book as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Links
import Page.Book.Picker as Picker
import Task
import WriteKey


type alias Fields =
    { name : Form.Field String, email : Form.Field String, note : Form.Field String }


form : Form.Form () Fields Guest
form =
    Spec.define "guest" Fields (\name email note -> { name = name, email = email, note = Maybe.withDefault "" note })
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Email" |> Spec.label Copy.email |> Spec.required |> Spec.serverKey "email")
        |> Spec.with (Spec.text "Note" |> Spec.label Copy.note |> Spec.serverKey "note")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| Choosing a time, telling who one is for that time, or done.
-}
type Stage
    = Choosing
    | Telling Int
    | Done Booking


type alias Model =
    { slug : String
    , page : Remote Page
    , picker : Picker.Model
    , stage : Stage
    , taken : Bool
    , form : Form.State ()
    , keys : WriteKey.State
    }


type Msg
    = GotPage String (Result Failure Page)
    | Read
    | PickerMsg Picker.Msg
    | FormMsg Form.Msg
    | Change
    | Book
    | Booked Submission.Ticket (Result Failure Booking)
    | NoOp


{-| The seed of the browser makes its keys its own: many visitors write to one page.
-}
init : String -> Model
init seed =
    { slug = "", page = Remote.NotAsked, picker = Picker.init, stage = Choosing, taken = False, form = Form.init form, keys = WriteKey.init ("book-" ++ seed) }


enter : String -> Model -> ( Model, Cmd Msg )
enter slug model =
    ( { model | slug = slug, page = Remote.Loading, picker = Picker.init, stage = Choosing, taken = False, form = Form.init form }
    , Public.page slug (GotPage slug)
    )


update : Visitor -> Msg -> Model -> ( Model, Cmd Msg )
update visitor msg model =
    let
        l =
            Settings.locale visitor.settings
    in
    case msg of
        GotPage slug result ->
            if slug /= model.slug then
                ( model, Cmd.none )

            else
                case result of
                    Ok page ->
                        let
                            ( picker, cmd ) =
                                Picker.start { path = Public.slotsOfPage slug, first = page.first, last = page.last, zone = Nothing, fallback = page.zone }
                        in
                        ( { model | page = Remote.Loaded page, picker = picker }, Cmd.map PickerMsg cmd )

                    Err failure ->
                        ( { model | page = Remote.Failed (Api.toProblem failure) }, Cmd.none )

        Read ->
            enter model.slug model

        PickerMsg inner ->
            let
                ( picker, cmd ) =
                    Picker.update inner model.picker

                next =
                    { model | picker = picker }
            in
            case ( picker.chosen == model.picker.chosen, picker.chosen ) of
                ( False, Just ms ) ->
                    ( { next | stage = Telling ms, taken = False }, Cmd.batch [ Cmd.map PickerMsg cmd, Cmd.map FormMsg (Form.focus fields.name) ] )

                _ ->
                    ( next, Cmd.map PickerMsg cmd )

        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

        Change ->
            chooseAgain False model

        Book ->
            case model.stage of
                Telling ms ->
                    let
                        attempt =
                            Form.submit l form model.form
                    in
                    case attempt.request of
                        Just request ->
                            let
                                ( keys, cmd ) =
                                    Write.send visitor.now
                                        (Booked request.ticket)
                                        (Public.book model.slug { startMs = ms, zone = Picker.zoneName model.picker } request.values)
                                        model.keys
                            in
                            ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ] )

                        Nothing ->
                            ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd )

                _ ->
                    ( model, Cmd.none )

        Booked ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Copy.booked l) result |> Result.mapError Api.toSubmission) form model.form

                next =
                    { model | form = state }
            in
            case result of
                Ok booking ->
                    ( { next | stage = Done booking, keys = WriteKey.confirm model.keys, form = Form.markClean state }, focusOn "book-manage" )

                Err failure ->
                    if failure.code == "slotTaken" then
                        chooseAgain True { next | keys = WriteKey.confirm model.keys, form = keep model.form }

                    else
                        ( next, Cmd.map FormMsg cmd )

        NoOp ->
            ( model, Cmd.none )


{-| What was typed, in a form that has not been sent.
-}
keep : Form.State () -> Form.State ()
keep old =
    Form.init form
        |> Form.set fields.name (Form.get fields.name old)
        |> Form.set fields.email (Form.get fields.email old)
        |> Form.set fields.note (Form.get fields.note old)


chooseAgain : Bool -> Model -> ( Model, Cmd Msg )
chooseAgain taken model =
    let
        ( picker, cmd ) =
            Picker.refresh model.picker
    in
    ( { model | stage = Choosing, taken = taken, picker = picker }
    , Cmd.batch
        [ Cmd.map PickerMsg cmd
        , if taken then
            focusOn "book-taken"

          else
            case model.stage of
                Telling ms ->
                    focusOn ("book-at-" ++ String.fromInt ms)

                _ ->
                    Cmd.none
        ]
    )


focusOn : String -> Cmd Msg
focusOn id =
    Task.attempt (\_ -> NoOp) (Dom.focus id)



-- VIEW


view : Visitor -> Model -> Html Msg
view visitor model =
    let
        l =
            Settings.locale visitor.settings
    in
    Overlay.host
        { attributes = []
        , page =
            [ Settings.scope visitor.settings
                [ Html.main_ []
                    [ Layout.container [ Layout.maxWidth 880, Layout.padding 6 ]
                        (case model.page of
                            Remote.Failed problem ->
                                if Remote.kind problem == Remote.notFound then
                                    [ notHere visitor.settings ]

                                else
                                    [ StatusPage.view [ StatusPage.onRetry Read, StatusPage.settings visitor.settings ] (StatusPage.fromProblem problem) ]

                            _ ->
                                [ Layout.stack [ Layout.gap 5 ]
                                    (viewHeader l model.page
                                        :: RemoteView.view [ RemoteView.id "book-read", RemoteView.settings visitor.settings ] model.page (\page -> [ viewPage visitor l page model ])
                                    )
                                ]
                        )
                    ]
                ]
            ]
        , overlays = []
        }


notHere : Settings -> Html msg
notHere settings =
    let
        l =
            Settings.locale settings
    in
    StatusPage.view
        [ StatusPage.title (Copy.notHere l), StatusPage.description (Copy.notHereHelp l), StatusPage.standalone, StatusPage.settings settings ]
        StatusPage.pageNotFound


{-| The page's heading is there before the page is read.
-}
viewHeader : Locale -> Remote Page -> Html msg
viewHeader l remote =
    PageHeader.view
        (case Remote.toMaybe remote of
            Just page ->
                [ PageHeader.title page.title
                , PageHeader.subtitle (String.join " · " (List.filter (\text -> text /= "") [ Copy.with l page.ownerName, Copy.minutes l page.minutes, page.place ]))
                ]

            Nothing ->
                [ PageHeader.title (Copy.title l) ]
        )


viewPage : Visitor -> Locale -> Page -> Model -> Html Msg
viewPage visitor l page model =
    let
        settings =
            visitor.settings

        current =
            case model.stage of
                Choosing ->
                    0

                Telling _ ->
                    1

                Done _ ->
                    2
    in
    Layout.stack [ Layout.gap 5 ]
        [ if page.description == "" || current == 2 then
            Html.text ""

          else
            Text.paragraph page.description
        , Stepper.view [ Stepper.current current, Stepper.ariaLabel (Copy.steps l), Stepper.small, Stepper.settings settings ]
            [ Stepper.step (Copy.choose l), Stepper.step (Copy.details l), Stepper.step (Copy.done l) ]
        , if model.taken then
            Alert.view [ Alert.tone Theme.Warning, Alert.id "book-taken", Alert.settings settings ] (Copy.taken l)

          else
            Html.text ""
        , case model.stage of
            Choosing ->
                Card.view [] [ Picker.view settings model.picker |> Html.map PickerMsg ]

            Telling ms ->
                viewForm settings l ms model

            Done booking ->
                viewDone visitor l page booking model
        ]


viewForm : Settings -> Locale -> Int -> Model -> Html Msg
viewForm settings l ms model =
    let
        v =
            Form.bind l FormMsg form model.form
    in
    Card.view
        [ Card.title (Picker.at settings model.picker ms)
        , Card.subtitle (Picker.zoneName model.picker)
        , Card.headingLevel 2
        , Card.actions [ Button.view [ Button.id "book-change", Button.onClick Change, Button.settings settings ] (Copy.change l) ]
        ]
        [ FormLayout.view [ FormLayout.id "book-form", FormLayout.onSubmit Book, FormLayout.settings settings ]
            [ Form.summary v
            , Form.textInput v fields.name [ TextInput.autocomplete "name" ]
            , Form.textInput v fields.email [ TextInput.email, TextInput.autocomplete "email", TextInput.hint (Copy.emailHelp l) ]
            , Form.textArea v fields.note [ TextArea.hint (Copy.noteHelp l), TextArea.maxLength 500 ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Book, FormLayout.settings settings ] (Form.submission model.form)
                , Button.view [ Button.primary, Button.submit, Button.id "book-confirm", Button.settings settings ] (Copy.confirmBook l)
                ]
            ]
        ]


viewDone : Visitor -> Locale -> Page -> Booking -> Model -> Html Msg
viewDone visitor l page booking model =
    let
        settings =
            visitor.settings

        address =
            Links.managePage (Maybe.withDefault "" booking.token)
    in
    Card.view []
        [ StatusPage.view
            [ StatusPage.title (Copy.booked l)
            , StatusPage.description (Copy.bookedHelp l { when = Picker.at settings model.picker booking.startMs ++ " (" ++ Picker.zoneName model.picker ++ ")", owner = page.ownerName })
            , StatusPage.headingLevel 2
            , StatusPage.settings settings
            ]
            StatusPage.success
        , if booking.token == Nothing then
            Html.text ""

          else
            Layout.stack [ Layout.gap 3 ]
                [ TextInput.view
                    [ TextInput.id "book-link"
                    , TextInput.label (Copy.manageLink l)
                    , TextInput.hint (Copy.manageHelp l)
                    , TextInput.value (visitor.address ++ address)
                    , TextInput.onInput (\_ -> NoOp)
                    , TextInput.readOnly True
                    , TextInput.verbatim
                    , TextInput.settings settings
                    ]
                , Layout.row [ Layout.justifyCenter ]
                    [ Button.view [ Button.primary, Button.id "book-manage", Button.icon Icon.calendar, Button.href (Link.internal address), Button.settings settings ] (Copy.manage l) ]
                ]
        ]
