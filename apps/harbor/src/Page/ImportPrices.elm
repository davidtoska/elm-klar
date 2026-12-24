module Page.ImportPrices exposing (Exit(..), Model, Msg, init, isDirty, update, view)

{-| The price import in five steps (screen 55, H42): the file, its columns and number format, what the
server found in the rows, the plan with the rows to leave out, and the change itself. The server reads
the file when the columns are chosen (`imports.create`); the plan stays there as a prepared import, so
another person can finish it from its own page.
-}

import Api exposing (Failure)
import Api.Import as Import exposing (Plan, Row)
import Api.Records exposing (Outcome)
import Api.Sourcing exposing (money)
import Context exposing (Context)
import Copy.Import as T
import Dict
import File
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.FileDrop as FileDrop
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Route
import Task


type Step
    = FileStep
    | ColumnsStep
    | CheckStep
    | ReviewStep
    | CommitStep


type alias Fields =
    { files : Form.Field (List FileDrop.FileInfo)
    , csv : Form.Field String
    , sku : Form.Field (Maybe String)
    , price : Form.Field (Maybe String)
    , currency : Form.Field (Maybe String)
    , format : Form.Field (Maybe String)
    , reason : Form.Field String
    }


type alias Values =
    { files : List FileDrop.FileInfo, csv : String, sku : String, price : String, currency : Maybe String, format : String, reason : String }



-- KLAR GAP: Spec.step has no `label` that follows the language, as a field has, so the form is made per language.


form : Locale -> Form.Form Step Fields Values
form locale =
    Spec.define "import" Fields Values
        |> Spec.step FileStep (T.stepFile locale)
        |> Spec.with (Spec.files "Price file" |> Spec.label T.file)
        |> Spec.with (Spec.text "Content" |> Spec.label T.content |> Spec.required)
        |> Spec.step ColumnsStep (T.stepColumns locale)
        |> Spec.with (Spec.choice Ids.string "Product number" |> Spec.label T.sku |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "New price" |> Spec.label T.price |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.label T.currency)
        |> Spec.with (Spec.choice Ids.string "Number format" |> Spec.label T.format |> Spec.required)
        |> Spec.step CheckStep (T.stepCheck locale)
        |> Spec.step ReviewStep (T.stepReview locale)
        |> Spec.step CommitStep (T.stepCommit locale)
        |> Spec.with (Spec.text "Reason" |> Spec.label T.reason |> Spec.required)
        |> Spec.build


fields : Fields
fields =
    Form.fields (form Locale.en)


{-| What the server says of the file: not asked, on its way, refused, or a plan.
-}
type Check
    = Waiting
    | Refused Failure
    | Ready Plan


type alias Model =
    { form : Form.State Step
    , check : Check
    , rows : Table.State Int
    , wrong : Table.State Int
    , busy : Bool
    , failure : Maybe Failure
    , key : String
    , sequence : Int
    }


type Msg
    = FormMsg Form.Msg
    | Read String
    | Next
    | Back
    | Retry
    | Prepared (Result Failure Outcome)
    | GotPlan Bool (Result Failure Plan)
    | Excluded (Result Failure Outcome)
    | Committed (Result Failure Outcome)
    | Dropped
    | RowsMsg Table.Msg
    | WrongMsg Table.Msg


type Exit
    = Done String
    | Unauthenticated Failure


init : String -> Model
init key =
    { form = Form.init (form Locale.en) |> Form.set fields.format (Just "auto") |> Form.markClean
    , check = Waiting
    , rows = Table.init "import-rows"
    , wrong = Table.init "import-wrong"
    , busy = False
    , failure = Nothing
    , key = key
    , sequence = 0
    }


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Maybe Exit )
update ctx scope msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update (form ctx.locale) inner model.form

                files =
                    Form.get fields.files state

                next =
                    { model | form = state }
            in
            ( if Form.get fields.csv state /= Form.get fields.csv model.form then
                guess next

              else
                next
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , case ( files /= Form.get fields.files model.form, Form.rawFiles fields.files state ) of
                    ( True, file :: _ ) ->
                        Task.perform Read (File.toString file)

                    _ ->
                        Cmd.none
                ]
            , Nothing
            )

        Read text ->
            ( guess { model | form = Form.set fields.csv text model.form }, Cmd.none, Nothing )

        Next ->
            if model.busy then
                ( model, Cmd.none, Nothing )

            else
                forward ctx scope model

        Back ->
            if model.busy then
                ( model, Cmd.none, Nothing )

            else
                Form.back (form ctx.locale) model.form |> (\( state, cmd ) -> ( { model | form = state, failure = Nothing }, Cmd.map FormMsg cmd, Nothing ))

        Retry ->
            prepare scope model

        Prepared (Ok outcome) ->
            ( { model | sequence = model.sequence + 1 }, Import.get scope outcome.record (GotPlan False), Nothing )

        Prepared (Err failure) ->
            ( refused failure model, Cmd.none, unauthenticated failure )

        GotPlan advance (Ok plan) ->
            let
                shown =
                    { model | check = Ready plan, busy = False }
            in
            if advance then
                step ctx shown

            else
                ( { shown | rows = Table.init "import-rows" |> Table.setSelectedIds Ids.int (List.map .row plan.rows) }, Cmd.none, Nothing )

        GotPlan _ (Err failure) ->
            ( refused failure model, Cmd.none, unauthenticated failure )

        Excluded (Ok outcome) ->
            ( { model | sequence = model.sequence + 1 }, Import.get scope outcome.record (GotPlan True), Nothing )

        Excluded (Err failure) ->
            ( failed failure model, Cmd.none, unauthenticated failure )

        Committed (Ok outcome) ->
            ( { model | busy = False, form = Form.markClean model.form }, Cmd.none, Just (Done outcome.record) )

        Committed (Err failure) ->
            ( failed failure model, Cmd.none, unauthenticated failure )

        Dropped ->
            ( model, Cmd.none, Nothing )

        RowsMsg inner ->
            Table.update inner model.rows |> (\( table, cmd ) -> ( { model | rows = table }, Cmd.map RowsMsg cmd, Nothing ))

        WrongMsg inner ->
            Table.update inner model.wrong |> (\( table, cmd ) -> ( { model | wrong = table }, Cmd.map WrongMsg cmd, Nothing ))


{-| The columns whose names say what they are are chosen for the person; the step shows them.
-}
guess : Model -> Model
guess model =
    let
        names =
            Import.headers (Form.get fields.csv model.form)

        first known =
            names |> List.filter (\name -> List.member (String.toLower (String.trim name)) known) |> List.head
    in
    { model
        | form =
            model.form
                |> Form.set fields.sku (first [ "sku", "varenummer", "varenr", "produktnummer", "product number", "item number" ])
                |> Form.set fields.price (first [ "price", "new price", "pris", "ny pris" ])
                |> Form.set fields.currency (first [ "currency", "valuta" ])
    }


forward : Context -> (String -> String) -> Model -> ( Model, Cmd Msg, Maybe Exit )
forward ctx scope model =
    case ( Form.currentStep (form ctx.locale) model.form, model.check ) of
        ( Just ColumnsStep, _ ) ->
            let
                ( moved, cmd, _ ) =
                    step ctx model
            in
            if Form.currentStep (form ctx.locale) moved.form == Just CheckStep then
                prepare scope moved |> (\( m, c, out ) -> ( m, Cmd.batch [ cmd, dropOld scope model, c ], out ))

            else
                ( moved, cmd, Nothing )

        ( Just CheckStep, Ready _ ) ->
            step ctx model

        ( Just CheckStep, _ ) ->
            ( model, Cmd.none, Nothing )

        ( Just ReviewStep, Ready plan ) ->
            let
                left =
                    leftOut model plan
            in
            if List.length left == List.length plan.rows then
                ( model, Cmd.none, Nothing )

            else if List.length plan.rows - List.length left == plan.count && List.isEmpty left then
                step ctx model

            else
                command scope model plan "exclude-rows" [ ( "rows", E.encode 0 (E.list E.int left) ) ] Excluded

        ( Just CommitStep, Ready plan ) ->
            let
                attempt =
                    Form.advance (form ctx.locale) model.form

                reason =
                    String.trim (Form.get fields.reason model.form)
            in
            if reason == "" then
                ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

            else
                command scope model plan "commit" [ ( "reason", reason ) ] Committed

        _ ->
            step ctx model


step : Context -> Model -> ( Model, Cmd Msg, Maybe Exit )
step ctx model =
    Form.advance (form ctx.locale) model.form |> (\moved -> ( { model | form = moved.state, failure = Nothing }, Cmd.map FormMsg moved.cmd, Nothing ))


command : (String -> String) -> Model -> Plan -> String -> List ( String, String ) -> (Result Failure Outcome -> Msg) -> ( Model, Cmd Msg, Maybe Exit )
command scope model plan action values toMsg =
    ( { model | busy = True, failure = Nothing }
    , Import.send scope { key = keyOf model, id = plan.id, revision = plan.revision, action = action, fields = values } toMsg
    , Nothing
    )


prepare : (String -> String) -> Model -> ( Model, Cmd Msg, Maybe Exit )
prepare scope model =
    let
        chosen field =
            Form.get field model.form |> Maybe.withDefault ""
    in
    ( { model | check = Waiting, busy = True, failure = Nothing }
    , Import.send scope
        { key = keyOf model
        , id = ""
        , revision = 0
        , action = "create"
        , fields =
            [ ( "csv", Form.get fields.csv model.form )
            , ( "sku-column", chosen fields.sku )
            , ( "price-column", chosen fields.price )
            , ( "currency-column", chosen fields.currency )
            , ( "number-format", chosen fields.format )
            ]
        }
        Prepared
    , Nothing
    )


{-| A plan made with other columns is cancelled, so it does not wait in the list of imports.
-}
dropOld : (String -> String) -> Model -> Cmd Msg
dropOld scope model =
    case model.check of
        Ready plan ->
            Import.send scope { key = model.key ++ "-drop-" ++ plan.id, id = plan.id, revision = plan.revision, action = "cancel", fields = [ ( "reason", "Prepared again with other choices." ) ] } (\_ -> Dropped)

        _ ->
            Cmd.none


keyOf : Model -> String
keyOf model =
    model.key ++ "-" ++ String.fromInt model.sequence


{-| A lost answer keeps the command id, so the next try sends the same command; every answer takes a new one.
-}
after : Failure -> Model -> Model
after failure model =
    { model
        | busy = False
        , sequence =
            if failure.status == 0 then
                model.sequence

            else
                model.sequence + 1
    }


refused : Failure -> Model -> Model
refused failure model =
    after failure { model | check = Refused failure }


failed : Failure -> Model -> Model
failed failure model =
    after failure { model | failure = Just failure }


leftOut : Model -> Plan -> List Int
leftOut model plan =
    plan.rows |> List.filter (\r -> not (Table.isSelected Ids.int r.row model.rows)) |> List.map .row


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
            Route.href (Route.forKind ctx.user.actor.org "price-lists")

        current =
            Form.currentStep (form locale) model.form

        blocked =
            case ( current, model.check ) of
                ( Just CheckStep, Ready _ ) ->
                    False

                ( Just CheckStep, _ ) ->
                    True

                ( Just ReviewStep, Ready plan ) ->
                    List.length (leftOut model plan) == List.length plan.rows

                ( Just CommitStep, Ready plan ) ->
                    plan.needs /= ""

                _ ->
                    False
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (T.title locale), PageHeader.subtitle (T.intro locale), PageHeader.backLink { href = back, label = T.back locale } ]
        , Form.stepper v [ Stepper.ariaLabel (T.title locale), Stepper.settings settings ]
        , FormLayout.view [ FormLayout.onSubmit (toMsg Next), FormLayout.ariaLabel (T.title locale), FormLayout.settings settings ]
            [ Form.summary v
            , Form.stepBody v
                [ case ( current, model.check ) of
                    ( Just FileStep, _ ) ->
                        fileStep ctx v

                    ( Just ColumnsStep, _ ) ->
                        columnsStep ctx v model

                    ( Just ReviewStep, Ready plan ) ->
                        reviewStep ctx toMsg model plan

                    ( Just CommitStep, Ready plan ) ->
                        commitStep ctx v plan

                    _ ->
                        checkStep ctx toMsg model
                ]
            , model.failure |> Maybe.map (\f -> Alert.view [ Alert.tone Theme.Danger, Alert.id "import-failure", Alert.settings settings ] (Api.message locale f)) |> Maybe.withDefault (Html.text "")
            , FormLayout.actions
                [ Button.view [ Button.primary, Button.id "import-next", Button.submit, Button.loading model.busy, Button.disabled blocked, Button.settings settings ]
                    (case ( current, model.check ) of
                        ( Just CommitStep, Ready plan ) ->
                            T.commit locale plan.count

                        _ ->
                            T.next locale
                    )
                , if current == Just FileStep then
                    Html.text ""

                  else
                    Button.view [ Button.secondary, Button.id "import-back", Button.onClick (toMsg Back), Button.settings settings ] (T.back locale)
                , Button.view [ Button.secondary, Button.href (Link.internal back), Button.settings settings ] (T.cancel locale)
                ]
            ]
        ]


fileStep : Context -> Form.View msg -> Html msg
fileStep ctx v =
    Layout.stack [ Layout.gap 5 ]
        [ Form.fileDrop v fields.files [ FileDrop.accept [ ".csv", ".txt", "text/csv" ], FileDrop.maxSize 900000, FileDrop.hint (T.fileHint ctx.locale), FileDrop.settings ctx.settings ]
        , Form.textArea v fields.csv [ TextArea.rows 8, TextArea.hint (T.contentHint ctx.locale) ]
        ]


columnsStep : Context -> Form.View msg -> Model -> Html msg
columnsStep ctx v model =
    let
        locale =
            ctx.locale

        text =
            Form.get fields.csv model.form

        columns =
            Import.headers text |> List.map (\name -> Select.option name name) |> Remote.Loaded

        firstOf field =
            Form.get field model.form |> Maybe.map (Import.samples text) |> Maybe.withDefault [] |> T.firstValues locale
    in
    Layout.stack [ Layout.gap 5 ]
        [ FormLayout.grid 2
            [ Form.select v fields.sku columns [ Select.hint (firstOf fields.sku) ]
            , Form.select v fields.price columns [ Select.hint (firstOf fields.price) ]
            , Form.select v fields.currency columns [ Select.clearable, Select.hint (T.currencyHint locale) ]
            ]
        , Form.radio v fields.format [ Select.option "auto" (T.formatAuto locale), Select.option "comma" (T.formatComma locale), Select.option "point" (T.formatPoint locale) ] []
        ]


checkStep : Context -> (Msg -> msg) -> Model -> Html msg
checkStep ctx toMsg model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings
    in
    case model.check of
        Waiting ->
            Progress.view [ Progress.label (T.checking locale), Progress.indeterminate, Progress.settings settings ]

        Ready plan ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Success, Alert.id "import-ready", Alert.settings settings ] (T.ready locale (List.length plan.rows))
                , if plan.unchanged > 0 then
                    Text.muted (T.same locale plan.unchanged)

                  else
                    Html.text ""
                ]

        Refused failure ->
            let
                rows =
                    Import.rowProblems failure.fields
            in
            if List.isEmpty rows then
                Alert.view
                    [ Alert.tone Theme.Danger
                    , Alert.id "import-refused"
                    , Alert.settings settings
                    , Alert.actions
                        (if failure.status == 422 then
                            []

                         else
                            [ Button.view [ Button.secondary, Button.id "import-retry", Button.onClick (toMsg Retry), Button.settings settings ] (T.tryAgain locale) ]
                        )
                    ]
                    (Dict.values failure.fields |> (\texts -> String.join " " (Api.message locale failure :: List.filter ((/=) (Api.message locale failure)) texts)))

            else
                Layout.stack [ Layout.gap 4 ]
                    [ Alert.view [ Alert.tone Theme.Danger, Alert.id "import-refused", Alert.title (T.wrongTitle locale), Alert.settings settings ] (Api.message locale failure ++ " " ++ T.wrongHint locale)
                    , Table.view (WrongMsg >> toMsg)
                        [ Table.ariaLabel (T.wrongRows locale)
                        , Table.remote (Remote.Loaded rows)
                        , Table.settings settings
                        , Table.rowId Ids.int Tuple.first
                        , Table.pageSizes [ 25, 100 ]
                        , Table.columns
                            [ Table.int (Table.columnId "row") (T.row locale) Tuple.first [ Table.width 90 ]
                            , Table.text (Table.columnId "problem") (T.problem locale) Tuple.second [ Table.minWidth 220, Table.wrap ]
                            ]
                        ]
                        model.wrong
                    ]


reviewStep : Context -> (Msg -> msg) -> Model -> Plan -> Html msg
reviewStep ctx toMsg model plan =
    let
        locale =
            ctx.locale

        all =
            List.length plan.rows

        taken =
            all - List.length (leftOut model plan)

        amount read r =
            money r.currency (read r)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.paragraph (T.reviewIntro locale)
        , Text.muted
            (if taken == 0 then
                T.noneIncluded locale

             else
                T.included locale taken all
            )
        , Table.view (RowsMsg >> toMsg)
            [ Table.ariaLabel (T.planRows locale)
            , Table.remote (Remote.Loaded plan.rows)
            , Table.settings ctx.settings
            , Table.rowId Ids.int .row
            , Table.rowLabel .title
            , Table.selectable
            , Table.virtual
            , Table.maxHeight 480
            , Table.columns
                [ Table.text (Table.columnId "sku") (T.number locale) .sku [ Table.width 130 ]
                , Table.text (Table.columnId "title") (T.product locale) .title [ Table.minWidth 180 ]
                , Table.money (Table.columnId "before") (T.before locale) (amount .before) [ Table.width 130 ]
                , Table.money (Table.columnId "after") (T.after locale) (amount .after) [ Table.width 130 ]
                , Table.float (Table.columnId "change") (T.change locale ++ " %") 1 percent [ Table.width 110 ]
                ]
            ]
            model.rows
        ]


percent : Row -> Float
percent r =
    toFloat (r.after - r.before) * 100 / toFloat (max 1 r.before)


commitStep : Context -> Form.View msg -> Plan -> Html msg
commitStep ctx v plan =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 5 ]
        [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (T.up locale) (String.fromInt plan.up)
            , DescriptionList.text (T.down locale) (String.fromInt plan.down)
            , DescriptionList.text (T.leftOut locale) (String.fromInt (List.length plan.rows - plan.count))
            ]
        , if plan.needs == "" then
            Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (T.atOnce locale)

          else
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.id "import-approval"
                , Alert.title (T.approval locale)
                , Alert.settings ctx.settings
                , Alert.actions [ Button.view [ Button.secondary, Button.id "import-open", Button.href (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "imports" plan.id))), Button.settings ctx.settings ] (T.openPlan locale) ]
                ]
                plan.needs
        , if plan.needs == "" then
            Form.textArea v fields.reason [ TextArea.rows 3 ]

          else
            Html.text ""
        ]
