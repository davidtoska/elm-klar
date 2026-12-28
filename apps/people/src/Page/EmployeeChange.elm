module Page.EmployeeChange exposing (Model, Msg, init, isDirty, overlays, update, view)

{-| Change job or pay (screen 8): a kind, an effective date, then only the fields of
that kind. A panel "What will change" is a `Diff.fields` of the record in force against
the draft; the server's rules (outside the band, a change already scheduled, an
effective date before the latest record) come back on the fields they belong to.

  - The kind sets the reason the server wants (`promotion`, `transfer`, `contract`,
    `correction`; a pay change is a `merit` pay record).
  - Only fields that differ from the record in force are sent.
  - A scheduled change shows an `Alert` with "Cancel it and continue"
    (`Page.EmployeeScheduled`): one write that cancels it and keeps the draft.
  - Payroll may change pay and not the job: only the kinds that change pay are offered.
  - A manager who may only propose (S27) gets the same form with "Send for approval". The
    pay in force and the ends of the band are not theirs to see: the server says only on
    which side of the band the salary is.

-}

import Api
import Api.Employee exposing (Detail, Records)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.Employee as C
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Diff as Diff
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Page.EmployeeScheduled as Scheduled
import Page.NoAccess as NoAccess
import Route
import Ui
import Ui.Change
import Url.Builder



-- The declaration


type alias Fields =
    { kind : Form.Field (Maybe String)
    , effectiveFrom : Form.Field (Maybe Date)
    , title : Form.Field String
    , level : Form.Field (Maybe Float)
    , department : Form.Field (Maybe String)
    , manager : Form.Field (Maybe String)
    , salary : Form.Field (Maybe Float)
    , bonus : Form.Field (Maybe Float)
    , outsideBand : Form.Field Bool
    , note : Form.Field String
    }


type alias Values =
    { kind : String
    , effectiveFrom : Date
    , title : Maybe String
    , level : Maybe Float
    , department : Maybe String
    , manager : Maybe String
    , salary : Maybe Float
    , bonus : Maybe Float
    , outsideBand : Bool
    , note : Maybe String
    }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "change" Fields Values
        |> Spec.with (Spec.choice Ids.string "Kind of change" |> Spec.label (words "Type endring" "Kind of change") |> Spec.required |> Spec.serverKey "reason")
        |> Spec.with (Spec.date "Effective from" |> Spec.label (words "Gjelder fra" "Effective from") |> Spec.required |> Spec.serverKey "effectiveFrom")
        |> Spec.with (Spec.text "Job title" |> Spec.label Copy.jobTitle |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.number "Level" |> Spec.label (words "Nivå" "Level") |> Spec.range 1 7 |> Spec.whole |> Spec.serverKey "level")
        |> Spec.with (Spec.choice Ids.string "Department" |> Spec.label Copy.departmentName |> Spec.serverKey "departmentId")
        |> Spec.with (Spec.choice Ids.string "Manager" |> Spec.label Copy.manager |> Spec.serverKey "managerId")
        |> Spec.with (Spec.number "Annual salary" |> Spec.label (words "Årslønn (hele enheter)" "Annual salary (whole units)") |> Spec.range 0 100000000 |> Spec.whole |> Spec.serverKey "salaryMinor")
        |> Spec.with (Spec.number "Bonus percent" |> Spec.label (words "Bonus i prosent" "Bonus percent") |> Spec.range 0 100 |> Spec.whole |> Spec.serverKey "bonusPercent")
        |> Spec.with (Spec.toggle "Outside the band" |> Spec.label (words "Utenfor lønnsbåndet" "Outside the band") |> Spec.serverKey "outsideBand")
        |> Spec.with (Spec.text "Note" |> Spec.label (words "Merknad" "Note") |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "note")
        |> Spec.build


fields : Fields
fields =
    Form.fields form



-- The model


{-| `saveKeys` are the keys of the form. They are new when a scheduled change is cancelled on this page: the same
change is then a new wish, and no longer the save that got no answer. `keys` is what they are taken from.
-}
type alias Model =
    { id : Int
    , source : Remote Detail
    , records : Remote Records
    , departments : Remote (List (Select.Option String))
    , managers : Remote (List (Select.Option String))
    , names : Dict String String
    , form : Form.State ()
    , keys : KlarApi.Keys
    , saveKeys : KlarApi.Keys
    , scheduled : Scheduled.Model
    , band : Maybe String
    , currency : Maybe String
    , bandAsked : Maybe String
    }


type Msg
    = FormMsg Form.Msg
    | GotDetail (Result Remote.Problem Detail)
    | GotRecords (Result Remote.Problem Records)
    | GotDepartments (Result Remote.Problem (List Api.Department))
    | GotManagers String (Result Remote.Problem (List Api.Employee.EmployeeOption))
    | Reload
    | Save
    | Replied Submission.Ticket (KlarApi.Reply ())
    | ScheduledMsg Scheduled.Msg
    | GotBand String (Result Remote.Problem ( Maybe String, Maybe String ))


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , source = Remote.Loading
      , records = Remote.Loading
      , departments = Remote.Loading
      , managers = Remote.NotAsked
      , names = Dict.empty
      , form = Form.init form
      , keys = Context.keys ctx "change"
      , saveKeys = Context.keys ctx "change"
      , scheduled = Scheduled.init ctx
      , band = Nothing
      , currency = Nothing
      , bandAsked = Nothing
      }
    , Cmd.batch
        [ Api.get (Ui.lang ctx) (path id) Api.Employee.detailDecoder GotDetail
        , loadRecords ctx id
        , Api.get (Ui.lang ctx) "/api/departments" Api.departmentsDecoder GotDepartments
        ]
    )


path : Int -> String
path id =
    "/api/employees/" ++ String.fromInt id


loadRecords : Context -> Int -> Cmd Msg
loadRecords ctx id =
    Api.get (Ui.lang ctx) (path id ++ "/records") Api.Employee.recordsDecoder GotRecords


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| The record in force fills the form, so an unchanged field is not sent.
-}
fill : Detail -> Form.State () -> Form.State ()
fill d state =
    let
        e =
            d.employee
    in
    state
        |> Form.set fields.title e.title
        |> Form.set fields.level (Just (toFloat e.level))
        |> Form.setOption fields.department (Select.option (String.fromInt e.departmentId) e.departmentName)
        |> Form.setOption fields.manager (Select.option (String.fromInt e.managerId) e.managerName)
        |> Form.set fields.salary (d.salaryMinor |> Maybe.map (\m -> toFloat (m // 100)))
        |> Form.set fields.bonus (d.bonusPercent |> Maybe.map toFloat)
        |> Form.markClean


{-| The kinds of change the viewer may make. Payroll changes pay, not the job.
-}
kinds : Context -> List (Select.Option String)
kinds ctx =
    let
        l =
            Ui.lang ctx
    in
    [ Select.option "promotion" (words "Opprykk" "Promotion" l)
    , Select.option "transfer" (words "Overføring" "Transfer" l)
    , Select.option "pay" (words "Lønnsendring" "Pay change" l)
    , Select.option "contract" (words "Endring av kontrakt" "Contract change" l)
    , Select.option "correction" (words "Korrigering" "Correction" l)
    ]
        |> List.filter (\o -> changesJob ctx || List.member (Select.optionValue o) [ "pay", "correction" ])


{-| Whether the job fields are the viewer's to change or propose.
-}
changesJob : Context -> Bool
changesJob ctx =
    ctx.can "employment.change" || ctx.can "employment.propose"


showsJob : String -> Bool
showsJob kind =
    List.member kind [ "promotion", "transfer", "correction" ]


showsPay : String -> Bool
showsPay kind =
    List.member kind [ "promotion", "pay", "correction" ]


showsPart : String -> Bool
showsPart kind =
    kind == "contract" || kind == "correction"



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                text =
                    Form.query fields.manager state

                search =
                    if text /= Form.query fields.manager model.form && String.length text >= 2 then
                        Api.get (Ui.lang ctx) ("/api/employee-options?q=" ++ text) Api.Employee.employeeOptionsDecoder (GotManagers text)

                    else
                        Cmd.none
            in
            askBand ctx { model | form = state } |> (\( next, ask ) -> ( next, Cmd.batch [ Cmd.map FormMsg cmd, search, ask ], False ))

        GotBand asked result ->
            if model.bandAsked /= Just asked then
                ( model, Cmd.none, False )

            else
                let
                    ( band, currency ) =
                        Result.withDefault ( Nothing, model.currency ) result
                in
                ( { model | band = band, currency = currency }, Cmd.none, Ui.expired result )

        GotDetail result ->
            case result of
                Ok detail ->
                    ( { model | source = Remote.Loaded detail, form = fill detail model.form, names = Dict.insert (String.fromInt detail.employee.managerId) detail.employee.managerName model.names }, Cmd.none, False )

                Err _ ->
                    ( { model | source = Remote.settle model.source result }, Cmd.none, Ui.expired result )

        GotRecords result ->
            ( { model | records = Remote.settle model.records result }, Cmd.none, Ui.expired result )

        GotDepartments result ->
            ( { model | departments = Result.map (List.map (\d -> Select.option (String.fromInt d.id) d.name)) result |> Remote.settle model.departments }
            , Cmd.none
            , Ui.expired result
            )

        GotManagers text result ->
            if text /= Form.query fields.manager model.form then
                ( model, Cmd.none, False )

            else
                let
                    options =
                        Result.map (List.map (\o -> Select.option (String.fromInt o.id) (o.name ++ " · " ++ o.number))) result
                in
                ( { model
                    | managers = Remote.settle model.managers options
                    , names = Result.map (List.foldl (\o -> Dict.insert (String.fromInt o.id) o.name) model.names) result |> Result.withDefault model.names
                  }
                , Cmd.none
                , Ui.expired result
                )

        Reload ->
            ( { model | source = Remote.Loading, records = Remote.Loading }
            , Cmd.batch [ Api.get (Ui.lang ctx) (path model.id) Api.Employee.detailDecoder GotDetail, loadRecords ctx model.id ]
            , False
            )

        Save ->
            case Remote.toMaybe model.source of
                Just detail ->
                    save ctx detail model

                Nothing ->
                    ( model, Cmd.none, False )

        Replied ticket reply ->
            let
                ( saveKeys, result ) =
                    KlarApi.settle reply model.saveKeys

                outcome =
                    result
                        |> Result.map
                            (\_ ->
                                if proposes ctx then
                                    words "Forslaget er sendt." "The proposal is sent." (Ui.lang ctx)

                                else
                                    words "Endringen er lagret." "The change is saved." (Ui.lang ctx)
                            )
                        |> Result.mapError (KlarApi.submissionError >> onTheForm)

                ( state, cmd ) =
                    Form.finish ticket outcome form model.form
            in
            case result of
                Ok _ ->
                    ( { model | form = Form.markClean state, saveKeys = saveKeys }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Nav.pushUrl ctx.key (Route.toPath (Route.EmployeeJob model.id)) ]
                    , False
                    )

                Err _ ->
                    ( { model | form = state, saveKeys = saveKeys }, Cmd.batch [ Cmd.map FormMsg cmd, loadRecords ctx model.id ], Ui.expired result )

        ScheduledMsg inner ->
            let
                ( scheduled, cmd, out ) =
                    Scheduled.update ctx inner model.scheduled

                next =
                    { model | scheduled = scheduled }
            in
            case out of
                Scheduled.Changed _ ->
                    let
                        ( keys, saveKeys ) =
                            KlarApi.newKeys model.keys
                    in
                    ( { next | keys = keys, saveKeys = saveKeys }, Cmd.batch [ Cmd.map ScheduledMsg cmd, loadRecords ctx model.id, Form.focus fields.kind |> Cmd.map FormMsg ], False )

                _ ->
                    ( next, Cmd.map ScheduledMsg cmd, out == Scheduled.Expired )


{-| Whether the viewer can only propose: a manager without the right to change a job.
-}
proposes : Context -> Bool
proposes ctx =
    ctx.can "employment.propose" && not (ctx.can "employment.change")


{-| Whether this viewer may change this person at all: nobody who has left, and a manager only
in the own line.
-}
allowed : Context -> Detail -> Bool
allowed ctx detail =
    detail.employee.status
        /= "terminated"
        && (ctx.can "employment.change" || ctx.can "compensation.change" || detail.can.proposeChange)


{-| Asks on which side of the band a proposed salary is, once for each thing asked.
-}
askBand : Context -> Model -> ( Model, Cmd Msg )
askBand ctx model =
    let
        kind =
            Form.get fields.kind model.form |> Maybe.withDefault ""

        asked =
            case ( proposes ctx && showsPay kind, Form.get fields.salary model.form, Form.get fields.effectiveFrom model.form ) of
                ( True, Just salary, Just from ) ->
                    Just
                        (Url.Builder.toQuery
                            ([ Url.Builder.string "effectiveFrom" (Date.toIso from)
                             , Url.Builder.string "reason" "promotion"
                             , Url.Builder.string "payReason" "promotion"
                             , Url.Builder.int "salaryMinor" (round salary * 100)
                             ]
                                ++ (case ( showsJob kind, Form.get fields.level model.form ) of
                                        ( True, Just level ) ->
                                            [ Url.Builder.int "level" (round level) ]

                                        _ ->
                                            []
                                   )
                            )
                        )

                _ ->
                    Nothing
    in
    if asked == model.bandAsked then
        ( model, Cmd.none )

    else
        ( { model | bandAsked = asked, band = Nothing }
        , case asked of
            Just query ->
                Api.get (Ui.lang ctx) (path model.id ++ "/change-preview" ++ query) (D.map2 Tuple.pair (D.maybe (D.field "band" D.string)) (D.maybe (D.field "currency" D.string))) (GotBand query)

            Nothing ->
                Cmd.none
        )


{-| `payReason` is the same choice as the kind in the form.
-}
onTheForm : Submission.Error -> Submission.Error
onTheForm error =
    case error of
        Submission.Rejected named ->
            if List.any (\p -> p.field == "payReason") named then
                Submission.Rejected
                    (List.filterMap
                        (\p ->
                            case p.field of
                                "payReason" ->
                                    Just { p | field = "reason" }

                                "reason" ->
                                    Nothing

                                _ ->
                                    Just p
                        )
                        named
                    )

            else
                error

        Submission.Failed _ ->
            error


save : Context -> Detail -> Model -> ( Model, Cmd Msg, Bool )
save ctx detail model =
    if Submission.status (Form.submission model.form) == FormLayout.Submitting then
        ( model, Cmd.none, False )

    else
        let
            attempt =
                Form.submit (Ui.lang ctx) form model.form
        in
        case attempt.request of
            Just request ->
                let
                    payload =
                        body (changesJob ctx) detail request.values

                    url =
                        path model.id
                            ++ (if proposes ctx then
                                    "/change-requests"

                                else
                                    "/changes"
                               )

                    ( saveKeys, cmd ) =
                        Api.write (Ui.lang ctx) { method = "POST", url = url, body = Just payload } (D.succeed ()) (Replied request.ticket) model.saveKeys
                in
                ( { model | form = attempt.state, saveKeys = saveKeys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], False )

            Nothing ->
                ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )


{-| The date, the reason and the fields of the kind that differ from the record in force.
-}
body : Bool -> Detail -> Values -> E.Value
body withJob d v =
    let
        e =
            d.employee

        changedText current value =
            value
                |> Maybe.map String.trim
                |> Maybe.andThen
                    (\t ->
                        if t /= current && t /= "" then
                            Just t

                        else
                            Nothing
                    )

        changedInt current value =
            value
                |> Maybe.map round
                |> Maybe.andThen
                    (\n ->
                        if n /= current then
                            Just n

                        else
                            Nothing
                    )

        pair name encode value =
            value |> Maybe.map (\x -> [ ( name, encode x ) ]) |> Maybe.withDefault []

        id text =
            String.toInt text

        job =
            if withJob && (showsJob v.kind || showsPart v.kind) then
                pair "title" E.string (changedText e.title v.title)
                    ++ pair "level" E.int (changedInt e.level v.level)
                    ++ pair "departmentId"
                        E.int
                        (v.department
                            |> Maybe.andThen id
                            |> Maybe.andThen
                                (\n ->
                                    if n /= e.departmentId then
                                        Just n

                                    else
                                        Nothing
                                )
                        )
                    ++ pair "managerId"
                        E.int
                        (v.manager
                            |> Maybe.andThen id
                            |> Maybe.andThen
                                (\n ->
                                    if n /= e.managerId then
                                        Just n

                                    else
                                        Nothing
                                )
                        )

            else
                []

        pay =
            if showsPay v.kind then
                pair "salaryMinor" E.int (changedInt (Maybe.withDefault 0 d.salaryMinor // 100) v.salary |> Maybe.map (\n -> n * 100))
                    ++ pair "bonusPercent" E.int (changedInt (Maybe.withDefault 0 d.bonusPercent) v.bonus)

            else
                []

        reason =
            if withJob && v.kind /= "pay" then
                [ ( "reason", E.string v.kind ) ]

            else
                []

        payReason =
            case v.kind of
                "pay" ->
                    "merit"

                "promotion" ->
                    "promotion"

                _ ->
                    "correction"
    in
    E.object
        ([ ( "effectiveFrom", E.string (Date.toIso v.effectiveFrom) ), ( "payReason", E.string payReason ), ( "outsideBand", E.bool v.outsideBand ) ]
            ++ reason
            ++ job
            ++ pay
            ++ pair "note" E.string (changedText "" v.note)
        )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        backTo =
            Route.toPath (Route.EmployeeJob model.id)
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title
                (if proposes ctx then
                    Ui.pick ctx "Foreslå endring" "Propose a change"

                 else if changesJob ctx then
                    Ui.t ctx C.changeJobPay

                 else
                    Ui.pick ctx "Endre lønn" "Change pay"
                )
            , PageHeader.subtitle (Remote.toMaybe model.source |> Maybe.map (\d -> d.employee.firstName ++ " " ++ d.employee.lastName) |> Maybe.withDefault "")
            , PageHeader.backLink { href = backTo, label = Ui.t ctx Copy.back }
            ]
            :: RemoteView.view [ RemoteView.id "employee-change", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.source
                (\detail ->
                    if allowed ctx detail then
                        [ model.records |> Remote.toMaybe |> Maybe.map (Scheduled.alerts ctx ScheduledMsg) |> Maybe.withDefault (Html.text "")
                        , formView ctx model detail backTo
                        ]

                    else if detail.employee.status == "terminated" then
                        [ Text.paragraph (Ui.pick ctx "Personen har sluttet. Stilling og lønn kan ikke endres." "This person has left. The job and pay cannot be changed.") ]

                    else
                        [ NoAccess.view ctx.settings "employment.propose" ]
                )
        )


{-| The question before a scheduled change is cancelled.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Scheduled.overlay ctx model.id model.scheduled |> Klar.Overlay.map ScheduledMsg ]


formView : Context -> Model -> Detail -> String -> Html Msg
formView ctx model detail backTo =
    let
        t =
            Ui.t ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        kind =
            Form.get fields.kind model.form |> Maybe.withDefault ""

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        e =
            detail.employee

        canPay =
            propose || (detail.salaryMinor /= Nothing && ctx.can "compensation.change")

        propose =
            proposes ctx

        canJob =
            changesJob ctx

        -- Pay the viewer may not see: the row is there once something is entered for it.
        hidden before =
            if before == Nothing then
                Just (Ui.pick ctx "Skjult for deg" "Hidden from you")

            else
                before

        -- in the hidden pay's currency, which the server names with the side of the band
        salary minor =
            Ui.Change.value ctx (List.filterMap identity [ detail.currency, model.currency ] |> List.head |> Maybe.withDefault "") "salaryMinor" (String.fromInt minor)

        job =
            kind /= "" && canJob && (showsJob kind || showsPart kind)

        pay =
            kind /= "" && canPay && showsPay kind

        name key =
            Dict.get key model.names |> Maybe.withDefault key

        departmentName key =
            model.departments |> Remote.toMaybe |> Maybe.andThen (List.filter (\o -> Select.optionValue o == key) >> List.head) |> Maybe.map Select.optionLabel |> Maybe.withDefault key

        text field =
            String.trim (Form.get field model.form)

        rows =
            List.filter (\r -> r.after /= Nothing && r.before /= r.after)
                (jobRows ++ payRows)

        jobRows =
            if job then
                [ { label = Copy.jobTitle (Ui.lang ctx), before = Just e.title, after = Just (text fields.title) }
                , { label = Ui.t ctx C.level, before = Just (String.fromInt e.level), after = Form.get fields.level model.form |> Maybe.map (round >> String.fromInt) }
                , { label = Copy.departmentName (Ui.lang ctx), before = Just e.departmentName, after = Form.get fields.department model.form |> Maybe.map departmentName }
                , { label = Copy.manager (Ui.lang ctx), before = Just e.managerName, after = Form.get fields.manager model.form |> Maybe.map name }
                ]

            else
                []

        payRows =
            if pay then
                [ { label = Copy.salary (Ui.lang ctx)
                  , before = hidden (Maybe.map salary detail.salaryMinor)
                  , after = Form.get fields.salary model.form |> Maybe.map (\s -> salary (round s * 100))
                  }
                , { label = Copy.bonus (Ui.lang ctx)
                  , before = hidden (detail.bonusPercent |> Maybe.map (\p -> String.fromInt p ++ " %"))
                  , after = Form.get fields.bonus model.form |> Maybe.map (\p -> String.fromInt (round p) ++ " %")
                  }
                ]

            else
                []
    in
    FormLayout.view [ FormLayout.id "change", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.section (Ui.t ctx C.theChange)
            (Ui.t ctx C.theChangeHint)
            [ FormLayout.grid 2
                [ Form.select v fields.kind (Remote.Loaded (kinds ctx)) [ Select.settings ctx.settings ]
                , Form.datePicker v fields.effectiveFrom [ DatePicker.settings ctx.settings ]
                ]
            ]
        , if job then
            FormLayout.section (Ui.t ctx C.jobSection)
                ""
                [ FormLayout.grid 2
                    [ Form.textInput v fields.title [ TextInput.settings ctx.settings ]
                    , Form.numberInput v fields.level [ NumberInput.settings ctx.settings ]
                    , Form.select v fields.department model.departments [ Select.settings ctx.settings ]
                    , Form.select v fields.manager model.managers [ Select.serverSearch, Select.settings ctx.settings ]
                    ]
                ]

          else
            Html.text ""
        , if pay then
            FormLayout.section (Ui.t ctx C.paySection)
                (Ui.t ctx C.paySectionHint)
                [ FormLayout.grid 2
                    [ Form.numberInput v fields.salary [ NumberInput.settings ctx.settings ]
                    , Form.numberInput v fields.bonus [ NumberInput.settings ctx.settings ]
                    ]
                , Form.checkbox v fields.outsideBand []
                ]

          else
            Html.text ""
        , FormLayout.section (Ui.t ctx C.noteSection) "" [ Form.textInput v fields.note [ TextInput.settings ctx.settings ] ]
        , Card.view [ Card.title (Ui.t ctx C.whatWillChange) ]
            [ Layout.stack [ Layout.gap 3 ]
                [ if kind == "" then
                    Text.muted (Ui.t ctx C.chooseKindToSee)

                  else if List.isEmpty rows then
                    Text.muted (Ui.pick ctx "Ingenting er endret ennå." "Nothing is changed yet.")

                  else
                    Diff.viewStatic [ Diff.ariaLabel (Ui.t ctx C.whatWillChange), Diff.settings ctx.settings ] (Diff.fields rows)
                , model.band |> Maybe.andThen (Ui.Change.bandText ctx) |> Maybe.map Text.paragraph |> Maybe.withDefault (Html.text "")
                , if propose then
                    Text.muted (Ui.pick ctx "Forslaget går til lederen din og så til HR. Ingenting endres før begge har godkjent." "The proposal goes to your manager and then to HR. Nothing changes until both have approved.")

                  else
                    Html.text ""
                ]
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal backTo), Button.settings ctx.settings ] (t Copy.cancel)
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "save-change", Button.loading saving, Button.settings ctx.settings ]
                (if propose then
                    Ui.pick ctx "Send til godkjenning" "Send for approval"

                 else
                    t Copy.save
                )
            ]
        ]
