module Page.Reviews exposing (Model, Msg, init, update, view)

{-| Performance reviews: the list (mine, my team's, all), a form for a new draft and
the submit of a draft. The person under review sees a review once it is submitted.
-}

import Api exposing (Failure, Page, Review)
import Api.Employee exposing (EmployeeOption)
import Context exposing (Context)
import Copy
import Copy.Labels as Labels
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ui


type alias Fields =
    { employee : Form.Field (Maybe Int)
    , period : Form.Field String
    , rating : Form.Field (Maybe Float)
    , summary : Form.Field String
    }


type alias Values =
    { employee : Int
    , period : String
    , rating : Float
    , summary : Maybe String
    }


form : Context -> Form.Form () Fields Values
form ctx =
    let
        l =
            Ui.t ctx
    in
    Spec.define "review" Fields Values
        |> Spec.with (Spec.choice Ids.int (l Copy.reviewEmployee) |> Spec.required |> Spec.serverKey "employeeId")
        |> Spec.with (Spec.text (l Copy.reviewPeriod) |> Spec.hint (l Copy.periodHint) |> Spec.required |> Spec.serverKey "period")
        |> Spec.with (Spec.number (l Copy.rating) |> Spec.range 1 5 |> Spec.whole |> Spec.required |> Spec.serverKey "rating")
        |> Spec.with (Spec.text (l Copy.summary) |> Spec.serverKey "summary")
        |> Spec.build


type alias Model =
    { scope : String
    , reviews : Remote (Page Review)
    , table : Table.State Int
    , form : Form.State ()
    , people : Remote (List (Select.Option Int))
    , ask : Int
    , generation : Int
    , writes : Api.Writes
    , submits : Api.Writes
    , notice : Maybe ( Theme.Tone, String )
    }


type Msg
    = GotReviews Int (Result Failure (Page Review))
    | GotPeople Int (Result Failure (List EmployeeOption))
    | TableMsg Table.Msg
    | FormMsg Form.Msg
    | ScopeChanged String
    | Refresh
    | RetryPeople
    | Save
    | Replied Submission.Ticket (Result Failure Review)
    | SubmitReview Review
    | Submitted (Result Failure Review)
    | DismissNotice


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        f =
            form ctx

        model =
            { scope = "mine"
            , reviews = Remote.Loading
            , table = Table.init "reviews" |> Table.setPageSize 10
            , form = Form.init f
            , people = Remote.Loading
            , ask = 0
            , generation = 1
            , writes = Api.noWrites
            , submits = Api.noWrites
            , notice = Nothing
            }
    in
    ( model
    , Cmd.batch
        [ fetchReviews ctx model
        , if canWrite ctx then
            fetchPeople ctx ""

          else
            Cmd.none
        ]
    )


canWrite : Context -> Bool
canWrite ctx =
    Ui.can ctx "reviews.manage" || Ui.can ctx "leave.viewTeam"


fetchReviews : Context -> Model -> Cmd Msg
fetchReviews ctx model =
    Api.get (Ui.lang ctx) ("/api/reviews?scope=" ++ model.scope ++ "&pageSize=100&sort=period&dir=desc") Api.reviewPageDecoder (GotReviews model.generation)


fetchPeople : Context -> String -> Cmd Msg
fetchPeople ctx query =
    let
        reports =
            if ctx.me.user.role == "manager" then
                "&reports=1"

            else
                ""
    in
    Api.get (Ui.lang ctx) ("/api/employee-options?q=" ++ query ++ reports) Api.Employee.employeeOptionsDecoder (GotPeople 0)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    let
        f =
            form ctx

        fields =
            Form.fields f
    in
    case msg of
        GotReviews generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                ( { model | reviews = Ui.settle model.reviews result }, Cmd.none, Ui.expired result )

        GotPeople ask result ->
            if ask /= model.ask then
                ( model, Cmd.none, False )

            else
                ( { model | people = Ui.settle model.people (Result.map (List.map (\o -> Select.option o.id (o.name ++ " · " ++ o.number) |> Select.withDescription o.title)) result) }
                , Cmd.none
                , Ui.expired result
                )

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, fetchPeople ctx "", False )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, False )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update f inner model.form

                asked =
                    Form.query fields.employee state
            in
            if asked /= Form.query fields.employee model.form then
                ( { model | form = state, ask = model.ask + 1, people = Remote.refresh model.people }
                , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map (\m -> m) (fetchPeopleAsk ctx asked (model.ask + 1)) ]
                , False
                )

            else
                ( { model | form = state }, Cmd.map FormMsg cmd, False )

        ScopeChanged scope ->
            let
                next =
                    { model | scope = scope, generation = model.generation + 1, reviews = Remote.refresh model.reviews }
            in
            ( next, fetchReviews ctx next, False )

        Refresh ->
            let
                next =
                    { model | generation = model.generation + 1, reviews = Remote.refresh model.reviews }
            in
            ( next, fetchReviews ctx next, False )

        Save ->
            let
                attempt =
                    Form.submit (Ui.lang ctx) f model.form
            in
            case attempt.request of
                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

                Just request ->
                    let
                        v =
                            request.values

                        payload =
                            E.object
                                [ ( "employeeId", E.int v.employee )
                                , ( "period", E.string v.period )
                                , ( "rating", E.int (round v.rating) )
                                , ( "summary", E.string (Maybe.withDefault "" v.summary) )
                                ]

                        ( key, writes ) =
                            Api.keyFor ctx.keySeed "review" payload model.writes
                    in
                    ( { model | form = attempt.state, writes = writes, notice = Nothing }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send (Ui.lang ctx) "POST" "/api/reviews" key payload Api.reviewDecoder (Replied request.ticket)
                        ]
                    , False
                    )

        Replied ticket result ->
            let
                outcome =
                    result |> Result.map (\_ -> Ui.t ctx Copy.reviewCreated) |> Result.mapError Api.toSubmission

                ( state, cmd ) =
                    Form.finish ticket outcome f model.form

                cleared =
                    case result of
                        Ok _ ->
                            state
                                |> Form.set fields.employee Nothing
                                |> Form.set fields.period ""
                                |> Form.set fields.rating Nothing
                                |> Form.set fields.summary ""
                                |> Form.markClean

                        Err _ ->
                            state

                next =
                    { model | form = cleared, writes = Api.settleWrite result model.writes, generation = model.generation + 1 }
            in
            ( next
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , case result of
                    Ok _ ->
                        fetchReviews ctx next

                    Err _ ->
                        Cmd.none
                ]
            , Ui.expired result
            )

        SubmitReview review ->
            let
                ( key, submits ) =
                    Api.keyFor ctx.keySeed ("submit" ++ String.fromInt review.id) E.null model.submits
            in
            ( { model | submits = submits, notice = Nothing }
            , Api.send (Ui.lang ctx) "POST" ("/api/reviews/" ++ String.fromInt review.id ++ "/submit") key E.null Api.reviewDecoder Submitted
            , False
            )

        Submitted result ->
            let
                submits =
                    Api.settleWrite result model.submits
            in
            case result of
                Ok _ ->
                    let
                        next =
                            { model | submits = submits, notice = Just ( Theme.Success, Ui.t ctx Copy.reviewSubmitted ), generation = model.generation + 1 }
                    in
                    ( next, fetchReviews ctx next, False )

                Err failure ->
                    let
                        message =
                            case Dict.values failure.fields of
                                [] ->
                                    failure.message

                                problems ->
                                    String.join " " problems
                    in
                    ( { model | submits = submits, notice = Just ( Theme.Danger, message ) }, Cmd.none, Ui.expired result )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )


fetchPeopleAsk : Context -> String -> Int -> Cmd Msg
fetchPeopleAsk ctx query ask =
    fetchPeople ctx query
        |> Cmd.map
            (\msg ->
                case msg of
                    GotPeople _ result ->
                        GotPeople ask result

                    other ->
                        other
            )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx

        scopes =
            [ SegmentedControl.option "mine" (t Copy.reviewsMine) ]
                ++ (case ctx.me.user.role of
                        "manager" ->
                            [ SegmentedControl.option "team" (t Copy.reviewsTeam) ]

                        "hr" ->
                            [ SegmentedControl.option "all" (t Copy.reviewsAll) ]

                        _ ->
                            []
                   )
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t Copy.navReviews)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (t Copy.retry) ]
            ]
        , case model.notice of
            Just ( tone, message ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] message

            Nothing ->
                Html.text ""
        , if List.length scopes > 1 then
            SegmentedControl.view
                [ SegmentedControl.options scopes
                , SegmentedControl.selected model.scope
                , SegmentedControl.onChange ScopeChanged
                , SegmentedControl.label (t Copy.reviewsScope)
                , SegmentedControl.id "reviews-scope"
                , SegmentedControl.settings ctx.settings
                ]

          else
            Html.text ""
        , Card.view [ Card.title (t Copy.navReviews) ] [ reviewsTable ctx model ]
        , if canWrite ctx then
            Card.view [ Card.title (t Copy.newReview) ] [ reviewForm ctx model ]

          else
            Html.text ""
        ]


reviewsTable : Context -> Model -> Html Msg
reviewsTable ctx model =
    let
        t =
            Ui.t ctx

        lang =
            Ui.lang ctx
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel (\r -> r.employeeName ++ " " ++ r.period)
        , Table.remote (Remote.map .items model.reviews)
        , Table.columns
            [ Table.text (Table.columnId "employee") (t Copy.reviewEmployee) .employeeName [ Table.minWidth 160 ]
            , Table.text (Table.columnId "reviewer") (t Copy.reviewReviewer) .reviewerName []
            , Table.text (Table.columnId "period") (t Copy.reviewPeriod) .period [ Table.width 100 ]
            , Table.text (Table.columnId "rating")
                (t Copy.rating)
                (\r ->
                    if r.rating == 0 then
                        "-"

                    else
                        String.fromInt r.rating ++ " / 5"
                )
                [ Table.width 90 ]
            , Table.status (Table.columnId "status") (t Copy.status) (\r -> ( Ui.statusTone r.status, Labels.reviewStatusLabel lang r.status )) []
            , Table.text (Table.columnId "summary") (t Copy.summary) .summary [ Table.wrap, Table.minWidth 220 ]
            , Table.text (Table.columnId "actions")
                ""
                (\_ -> "")
                [ Table.unsortable
                , Table.cell
                    (\r ->
                        if r.canEdit then
                            Button.view [ Button.secondary, Button.small, Button.onClick (SubmitReview r), Button.settings ctx.settings ] (t Copy.submitReviewLabel)

                        else
                            Html.text ""
                    )
                ]
            ]
        , Table.pageSizes [ 10, 25 ]
        , Table.settings ctx.settings
        , Table.onRetry Refresh
        , Table.ariaLabel (t Copy.navReviews)
        , Table.emptyState [ EmptyState.title (t Copy.noReviews) ]
        ]
        model.table


reviewForm : Context -> Model -> Html Msg
reviewForm ctx model =
    let
        t =
            Ui.t ctx

        f =
            form ctx

        fields =
            Form.fields f

        v =
            Form.bind (Ui.lang ctx) FormMsg f model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    FormLayout.view [ FormLayout.id "review-form", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.grid 2
            [ Form.select v
                fields.employee
                model.people
                [ Select.serverSearch, Select.clearable, Select.onRetry RetryPeople, Select.searchPlaceholder (t Copy.searchEmployees), Select.settings ctx.settings ]
            , Form.textInput v fields.period [ TextInput.placeholder "2026-H2", TextInput.settings ctx.settings ]
            , Form.numberInput v fields.rating [ NumberInput.min 1, NumberInput.max 5, NumberInput.settings ctx.settings ]
            , FormLayout.fullRow (Form.textArea v fields.summary [ TextArea.minRows 4, TextArea.maxLength 2000, TextArea.settings ctx.settings ])
            ]
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "save-review", Button.loading saving, Button.settings ctx.settings ] (t Copy.saveDraft)
            ]
        ]
