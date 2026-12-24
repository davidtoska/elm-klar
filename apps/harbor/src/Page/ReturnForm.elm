module Page.ReturnForm exposing (Exit(..), Model, Msg, init, isDirty, positions, update, view)

{-| A new return in three steps (screen 48, H31): the order, the goods with a reason, and a review.
`#/{org}/returns/new?order=...` starts with the order chosen. The lines come from
`P/orders/{id}/returnable`; a line with the quantity 0 is not sent.
-}

import Api exposing (Failure)
import Api.Quality as Quality exposing (Returnable)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy.Quality as T
import Dict
import Html exposing (Html)
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.TextArea as TextArea
import Narrowed
import Route


type Step
    = OrderStep
    | GoodsStep
    | ReviewStep


type alias RowFields =
    { line : Form.Field String
    , title : Form.Field String
    , note : Form.Field String
    , returnable : Form.Field (Maybe Float)
    , quantity : Form.Field (Maybe Float)
    , cause : Form.Field (Maybe String)
    }


type alias Row =
    { line : Maybe String, title : Maybe String, note : Maybe String, returnable : Maybe Float, quantity : Float, cause : Maybe String }


type alias Fields =
    { order : Form.Field (Maybe String), lines : Form.Field (Form.Rows RowFields), notes : Form.Field String }


type alias Values =
    { order : String, lines : List Row, notes : Maybe String }


row : Form.Form () RowFields Row
row =
    -- line, title, note and returnable are carried from the server and not drawn as controls.
    Spec.define "line" RowFields Row
        |> Spec.with (Spec.text "Line" |> Spec.serverKey "line")
        |> Spec.with (Spec.text "Title")
        |> Spec.with (Spec.text "Note")
        |> Spec.with (Spec.number "Returnable")
        |> Spec.with (Spec.number "Send back" |> Spec.label T.sendBack |> Spec.serverKey "quantity" |> Spec.whole |> Spec.range 0 1000000 |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Reason" |> Spec.label T.reason |> Spec.serverKey "cause")
        |> Spec.checkFields
            (\locale f state ->
                let
                    quantity =
                        Form.get f.quantity state |> Maybe.withDefault 0

                    most =
                        Form.get f.returnable state |> Maybe.withDefault 0
                in
                if quantity > most then
                    [ Form.problem f.quantity (T.atMost locale (round most)) ]

                else if quantity > 0 && Form.get f.cause state == Nothing then
                    [ Form.problem f.cause (T.chooseReason locale) ]

                else
                    []
            )
        |> Spec.build


{-| Takes the locale only for the names of the steps and of a row.
-- KLAR GAP: Spec.step and the `item` of Spec.rows have no `label` that follows the language, as a field has.
-}
form : Locale -> Form.Form Step Fields Values
form locale =
    Spec.define "return" Fields Values
        |> Spec.step OrderStep (T.stepOrder locale)
        |> Spec.with (Spec.choice Ids.string "Order with delivered goods" |> Spec.label T.chooseOrder |> Spec.serverKey "order" |> Spec.required)
        |> Spec.step GoodsStep (T.stepGoods locale)
        |> Spec.with (Spec.rows { label = "Goods", item = T.lineItem locale } row |> Spec.label T.goods |> Spec.serverKey "lines" |> Spec.rule (List.any (\l -> l.quantity > 0)) T.chooseSomething)
        |> Spec.with (Spec.text "Notes" |> Spec.label T.notesLabel |> Spec.serverKey "notes")
        |> Spec.step ReviewStep (T.stepReview locale)
        |> Spec.build


fields : Fields
fields =
    Form.fields (form Locale.en)


type alias Model =
    { form : Form.State Step
    , orders : Remote (List (Select.Option String))
    , lines : Remote (List Returnable)
    , pending : Maybe { ticket : Submission.Ticket, sent : List Int }
    , key : String
    , sequence : Int
    }


type Msg
    = FormMsg Form.Msg
    | GotOrders String (Result Failure (List (Select.Option String)))
    | GotLines String (Result Failure ( String, List Returnable ))
    | Retry
    | Next
    | Back
    | Saved (Result Failure Outcome)


type Exit
    = SavedReturn String
    | Unauthenticated Failure


init : Locale -> (String -> String) -> String -> String -> ( Model, Cmd Msg )
init locale scope key query =
    let
        given =
            Narrowed.hidden query |> List.filter (\( name, value ) -> name == "order" && value /= "") |> List.head |> Maybe.map Tuple.second
    in
    ( { form = Form.init (form locale) |> Form.set fields.order given |> Form.markClean
      , orders = Remote.Loading
      , lines =
            if given == Nothing then
                Remote.NotAsked

            else
                Remote.Loading
      , pending = Nothing
      , key = key
      , sequence = 0
      }
    , Cmd.batch [ Quality.orders scope "" (GotOrders ""), getLines scope (Maybe.withDefault "" given) ]
    )


getLines : (String -> String) -> String -> Cmd Msg
getLines scope order =
    if order == "" then
        Cmd.none

    else
        Api.get (scope ("orders/" ++ order ++ "/returnable")) Quality.returnableDecoder (GotLines order)


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


chosen : Model -> String
chosen model =
    Form.get fields.order model.form |> Maybe.withDefault ""


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Maybe Exit )
update ctx scope msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update (form ctx.locale) inner model.form

                next =
                    { model | form = state }

                query =
                    Form.query fields.order state

                changed =
                    chosen next /= chosen model
            in
            ( if changed then
                { next | lines = Remote.Loading, form = Form.fillRows fields.lines (\_ _ -> identity) [] state }

              else
                next
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , if query == Form.query fields.order model.form then
                    Cmd.none

                  else
                    Quality.orders scope query (GotOrders query)
                , if changed then
                    getLines scope (chosen next)

                  else
                    Cmd.none
                ]
            , Nothing
            )

        GotOrders query result ->
            if query == Form.query fields.order model.form then
                ( { model | orders = Remote.settle model.orders (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

            else
                ( model, Cmd.none, Nothing )

        GotLines order result ->
            if order /= chosen model then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok ( title, lines ) ->
                        ( { model | lines = Remote.Loaded lines, form = fill ctx order title lines model }, Cmd.none, Nothing )

                    Err failure ->
                        ( { model | lines = Remote.Failed (Api.failureProblem failure) }, Cmd.none, unauthenticated failure )

        Retry ->
            ( { model | lines = Remote.Loading }, getLines scope (chosen model), Nothing )

        Back ->
            Form.back (form ctx.locale) model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Nothing ))

        Next ->
            if Form.currentStep (form ctx.locale) model.form == Just ReviewStep then
                save ctx scope model

            else
                Form.advance (form ctx.locale) model.form |> (\next -> ( { model | form = next.state }, Cmd.map FormMsg next.cmd, Nothing ))

        Saved result ->
            saved ctx result model


{-| One row per delivered line; with one line its quantity is the obvious one to look at first, and
nothing is filled in for the person.
-}
fill : Context -> String -> String -> List Returnable -> Model -> Form.State Step
fill ctx order title lines model =
    let
        clean state =
            if isDirty model then
                state

            else
                Form.markClean state
    in
    model.form
        |> Form.setOption fields.order (Select.option order title)
        |> Form.fillRows fields.lines
            (\l f ->
                Form.set f.line l.line
                    >> Form.set f.title l.title
                    >> Form.set f.note (l.site ++ " · " ++ T.delivered ctx.locale l)
                    >> Form.set f.returnable (Just (toFloat l.returnable))
                    >> Form.set f.quantity (Just 0)
            )
            (List.filter (\l -> l.returnable > 0) lines)
        |> clean


{-| Where the lines that are sent stand among the rows.
-}
positions : List { a | quantity : Float } -> List Int
positions lines =
    lines
        |> List.indexedMap Tuple.pair
        |> List.filterMap
            (\( index, l ) ->
                if l.quantity > 0 then
                    Just index

                else
                    Nothing
            )


save : Context -> (String -> String) -> Model -> ( Model, Cmd Msg, Maybe Exit )
save ctx scope model =
    let
        attempt =
            Form.submit ctx.locale (form ctx.locale) model.form

        line l =
            { line = Maybe.withDefault "" l.line, quantity = round l.quantity, cause = Maybe.withDefault "" l.cause }
    in
    case attempt.request of
        Just request ->
            ( { model | form = attempt.state, pending = Just { ticket = request.ticket, sent = positions request.values.lines } }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Quality.create scope
                    (model.key ++ "-" ++ String.fromInt model.sequence)
                    { order = request.values.order, lines = request.values.lines |> List.filter (\l -> l.quantity > 0) |> List.map line, notes = Maybe.withDefault "" request.values.notes }
                    Saved
                ]
            , Nothing
            )

        Nothing ->
            ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )


saved : Context -> Result Failure Outcome -> Model -> ( Model, Cmd Msg, Maybe Exit )
saved ctx result model =
    case model.pending of
        Nothing ->
            ( model, Cmd.none, Nothing )

        Just request ->
            let
                ( state, cmd ) =
                    Form.finish request.ticket (result |> Result.map (\_ -> T.saved ctx.locale) |> Result.mapError (inRows request.sent >> Api.toSubmission ctx.locale)) (form ctx.locale) model.form
            in
            case result of
                Ok outcome ->
                    ( { model | form = Form.markClean state, pending = Nothing }, Cmd.map FormMsg cmd, Just (SavedReturn outcome.record) )

                Err failure ->
                    ( { model
                        | form = state
                        , pending = Nothing
                        , sequence =
                            -- A lost answer keeps the command id, so Try again sends the same command.
                            if failure.status == 0 then
                                model.sequence

                            else
                                model.sequence + 1
                      }
                    , Cmd.map FormMsg cmd
                    , unauthenticated failure
                    )


{-| The server numbers the lines it got; the form's rows also hold the lines that were not sent.
-}
inRows : List Int -> Failure -> Failure
inRows sent failure =
    let
        key name =
            case String.split "." name of
                "lines" :: index :: rest ->
                    String.toInt index
                        |> Maybe.andThen (\i -> List.drop i sent |> List.head)
                        |> Maybe.map (\at -> String.join "." ("lines" :: String.fromInt at :: rest))
                        |> Maybe.withDefault name

                _ ->
                    name
    in
    { failure | fields = Dict.toList failure.fields |> List.map (Tuple.mapFirst key) |> Dict.fromList }


unauthenticated : Failure -> Maybe Exit
unauthenticated failure =
    if failure.status == 401 then
        Just (Unauthenticated failure)

    else
        Nothing


view : Context -> (Msg -> msg) -> Model -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        v =
            Form.bind locale (FormMsg >> toMsg) (form locale) model.form

        back =
            Route.href (Route.forKind ctx.user.actor.org "returns")

        step =
            Form.currentStep (form locale) model.form
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (T.newReturn locale), PageHeader.backLink { href = back, label = T.returns locale } ]
        , Form.stepper v [ Stepper.ariaLabel (T.newReturn locale), Stepper.settings settings ]
        , FormLayout.view [ FormLayout.onSubmit (toMsg Next), FormLayout.ariaLabel (T.newReturn locale), FormLayout.settings settings ]
            [ Form.summary v
            , Form.stepBody v
                (case step of
                    Just OrderStep ->
                        [ Form.select v fields.order model.orders [ Select.serverSearch, Select.hint (T.chooseOrderHint locale) ] ]

                    Just GoodsStep ->
                        [ Layout.stack [ Layout.gap 5 ]
                            [ Layout.stack [] (RemoteView.view [ RemoteView.id "returnable", RemoteView.onRetry (toMsg Retry), RemoteView.settings settings ] model.lines (\_ -> goods ctx v model))
                            , Form.textArea v fields.notes [ TextArea.rows 3, TextArea.hint (T.notesHint locale) ]
                            ]
                        ]

                    _ ->
                        [ review ctx model ]
                )
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry (toMsg Next), FormLayout.settings settings ] (Form.submission model.form)
                , Button.view [ Button.primary, Button.id "return-next", Button.submit, Button.settings settings ]
                    (if step == Just ReviewStep then
                        T.sendRequest locale

                     else
                        T.next locale
                    )
                , if step == Just OrderStep then
                    Html.text ""

                  else
                    Button.view [ Button.secondary, Button.id "return-back", Button.onClick (toMsg Back), Button.settings settings ] (T.back locale)
                , Button.view [ Button.secondary, Button.href (Link.internal back), Button.settings settings ] (T.cancel locale)
                ]
            ]
        ]


goods : Context -> Form.View msg -> Model -> List (Html msg)
goods ctx v model =
    let
        options =
            Remote.Loaded (List.map (\c -> Select.option c (T.cause ctx.locale c)) T.causes)

        one f =
            FormLayout.section (Form.get f.title model.form)
                (Form.get f.note model.form)
                [ FormLayout.grid 2 [ Form.numberInput v f.quantity [], Form.select v f.cause options [] ] ]
    in
    case Form.rowFields fields.lines model.form of
        [] ->
            [ EmptyState.view [ EmptyState.title (T.nothingDelivered ctx.locale), EmptyState.settings ctx.settings ] ]

        rows ->
            [ Layout.stack [ Layout.gap 5 ] (List.map one rows) ]


review : Context -> Model -> Html msg
review ctx model =
    let
        locale =
            ctx.locale

        sent f =
            case ( Form.get f.quantity model.form, Form.get f.cause model.form ) of
                ( Just quantity, Just cause ) ->
                    if quantity > 0 then
                        Just (DescriptionList.text (Form.get f.title model.form) (String.fromInt (round quantity) ++ " · " ++ T.cause locale cause))

                    else
                        Nothing

                _ ->
                    Nothing

        notes =
            Form.get fields.notes model.form
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.paragraph (T.reviewIntro locale)
        , DescriptionList.view [ DescriptionList.settings ctx.settings ]
            (DescriptionList.text (T.order locale) (Form.chosenOption fields.order model.form |> Maybe.map Select.optionLabel |> Maybe.withDefault "")
                :: List.filterMap sent (Form.rowFields fields.lines model.form)
                ++ (if notes == "" then
                        []

                    else
                        [ DescriptionList.text (T.notes locale) notes ]
                   )
            )
        ]
