module Page.LeavePolicies exposing (Model, Msg, init, overlays, update, view)

{-| Leave policies and days off (screen 16): the policies of one leave type side by side for
the countries (`Compare`), each editable in a drawer; and the days off of a country and year,
with "Add company day off" (approved leave on that day gets the day back) and removal.
-}

import Api
import Api.Leave as Leave exposing (Holiday)
import Api.LeaveAdmin as Admin exposing (Policies, Policy)
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Json.Decode as D
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.LeavePolicies.Forms as F
import Page.LeavePolicies.Words exposing (countries, countryName, countryRank, methodLabel, nonEmpty, yesNo)
import Ui
import Ui.Conflict as Conflict
import Ui.Discard as Discard
import Ui.Leave


type Tab
    = PoliciesTab
    | HolidaysTab


tabIds : Ids.Ids Tab
tabIds =
    Ids.make
        { toKey =
            \tab ->
                case tab of
                    PoliciesTab ->
                        "policies"

                    HolidaysTab ->
                        "holidays"
        , fromKey =
            \key ->
                if key == "holidays" then
                    Just HolidaysTab

                else if key == "policies" then
                    Just PoliciesTab

                else
                    Nothing
        }


{-| `addKeys` are the keys of the dialog for a day off and `removeKeys` those of the question before one is
removed, both anew at each opening, for a day can be added and removed several times; `keys` the ones of the
other writes.
-}
type alias Model =
    { tabs : Tabs.State Tab
    , policies : Remote Policies
    , typeCode : String
    , onlyDifferences : Bool
    , drawer : Drawer.State
    , policyDiscard : Discard.State
    , editing : Maybe Policy
    , policyForm : Form.State ()
    , policyConflict : Maybe (List Conflict.Change)
    , holidays : Remote (List Holiday)
    , country : String
    , year : Maybe Int
    , holidayTable : Table.State String
    , holidayModal : Modal.State
    , holidayDiscard : Discard.State
    , holidayForm : Form.State ()
    , confirm : ConfirmDialog.State
    , removing : Maybe Holiday
    , notice : Maybe ( Theme.Tone, String )
    , keys : KlarApi.Keys
    , addKeys : KlarApi.Keys
    , removeKeys : KlarApi.Keys
    }


type Msg
    = TabsMsg (Tabs.Msg Tab)
    | GotPolicies (Result Remote.Problem Policies)
    | ReloadPolicies
    | TypePicked String
    | OnlyDifferences Bool
    | EditPolicy Policy
    | DrawerMsg Drawer.Msg
    | PolicyFormMsg Form.Msg
    | SavePolicy
    | PolicySaved Submission.Ticket (KlarApi.Reply Admin.PolicyAnswer)
    | PolicyDiscardMsg Discard.Msg
    | GotHolidays (Result Remote.Problem ( Int, List Holiday ))
    | ReloadHolidays
    | CountryPicked String
    | YearStep Int
    | HolidayTableMsg Table.Msg
    | NewHoliday
    | HolidayModalMsg Modal.Msg
    | HolidayFormMsg Form.Msg
    | SaveHoliday
    | HolidaySaved Submission.Ticket (KlarApi.Reply Admin.HolidayAdded)
    | HolidayDiscardMsg Discard.Msg
    | AskRemove Holiday
    | ConfirmMsg ConfirmDialog.Msg
    | DoRemove
    | CancelRemove
    | Removed (KlarApi.Reply ())
    | DismissNotice
    | NoOp


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { tabs = Tabs.init "leave-policies-tabs" PoliciesTab
      , policies = Remote.Loading
      , typeCode = "vacation"
      , onlyDifferences = False
      , drawer = Drawer.init "policy-drawer"
      , policyDiscard = Discard.init "policy-discard"
      , editing = Nothing
      , policyForm = Form.init F.policyForm
      , policyConflict = Nothing
      , holidays = Remote.Loading
      , country = "NO"
      , year = Nothing
      , holidayTable = Table.init "holidays"
      , holidayModal = Modal.init "holiday-dialog"
      , holidayDiscard = Discard.init "holiday-discard"
      , holidayForm = Form.init F.holidayForm
      , confirm = ConfirmDialog.init "holiday-remove-dialog"
      , removing = Nothing
      , notice = Nothing
      , keys = Context.keys ctx "leave-rules"
      , addKeys = Context.keys ctx "leave-rules"
      , removeKeys = Context.keys ctx "leave-rules"
      }
    , Cmd.batch [ fetchPolicies ctx, fetchHolidays ctx "NO" Nothing ]
    )


fetchPolicies : Context -> Cmd Msg
fetchPolicies ctx =
    Api.get (Ui.lang ctx) "/api/leave/policies" Admin.policiesDecoder GotPolicies


fetchHolidays : Context -> String -> Maybe Int -> Cmd Msg
fetchHolidays ctx country year =
    Api.get (Ui.lang ctx)
        ("/api/holidays?country=" ++ country ++ (year |> Maybe.map (\y -> "&year=" ++ String.fromInt y) |> Maybe.withDefault ""))
        (D.map2 Tuple.pair (D.field "year" D.int) Leave.holidaysDecoder)
        GotHolidays


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, False )

        GotPolicies result ->
            ( { model | policies = Remote.settle model.policies result }, Cmd.none, Ui.expired result )

        ReloadPolicies ->
            ( { model | policies = Remote.Loading }, fetchPolicies ctx, False )

        TypePicked code ->
            ( { model | typeCode = code }, Cmd.none, False )

        OnlyDifferences on ->
            ( { model | onlyDifferences = on }, Cmd.none, False )

        EditPolicy policy ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("edit-policy-" ++ policy.country) model.drawer
            in
            ( { model | drawer = drawer, editing = Just policy, policyForm = F.policyState policy (Form.init F.policyForm), policyConflict = Nothing, notice = Nothing }, Cmd.map DrawerMsg cmd, False )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, False )

        PolicyFormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update F.policyForm inner model.policyForm
            in
            ( { model | policyForm = state }, Cmd.map PolicyFormMsg cmd, False )

        PolicyDiscardMsg inner ->
            let
                next =
                    Discard.update { toModal = DrawerMsg, toDiscard = PolicyDiscardMsg } (Discard.ofForm model.policyForm) inner model.drawer model.policyDiscard
            in
            ( { model | drawer = next.modal, policyDiscard = next.discard }, next.cmd, False )

        SavePolicy ->
            case model.editing of
                Just policy ->
                    if Submission.status (Form.submission model.policyForm) == FormLayout.Submitting then
                        ( model, Cmd.none, False )

                    else
                        let
                            attempt =
                                Form.submit (Ui.lang ctx) F.policyForm model.policyForm
                        in
                        case attempt.request of
                            Just request ->
                                let
                                    ( keys, cmd ) =
                                        Api.write (Ui.lang ctx)
                                            { method = "PUT", url = "/api/leave/policies/" ++ String.fromInt policy.id, body = Just (F.policyBody policy request.values) }
                                            Admin.policyAnswerDecoder
                                            (PolicySaved request.ticket)
                                            model.keys
                                in
                                ( { model | policyForm = attempt.state, keys = keys }, Cmd.batch [ Cmd.map PolicyFormMsg attempt.cmd, cmd ], False )

                            Nothing ->
                                ( { model | policyForm = attempt.state }, Cmd.map PolicyFormMsg attempt.cmd, False )

                Nothing ->
                    ( model, Cmd.none, False )

        PolicySaved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Ui.pick ctx "Lagret." "Saved.") |> Result.mapError KlarApi.submissionError) F.policyForm model.policyForm
            in
            case result of
                Ok answer ->
                    let
                        ( drawer, dcmd ) =
                            Drawer.close model.drawer

                        notice =
                            case answer.warnings of
                                [] ->
                                    ( Theme.Success, Ui.pick ctx "Regelen er lagret." "The policy is saved." )

                                warnings ->
                                    ( Theme.Warning, Ui.pick ctx "Regelen er lagret, men: " "The policy is saved, but: " ++ String.join " " warnings )
                    in
                    ( { model | policyForm = Form.markClean state, keys = keys, drawer = drawer, notice = Just notice, policies = Remote.Loading }
                    , Cmd.batch [ Cmd.map PolicyFormMsg cmd, Cmd.map DrawerMsg dcmd, fetchPolicies ctx ]
                    , False
                    )

                Err failure ->
                    case ( model.editing, Remote.extension "current" Admin.policyDecoder failure ) of
                        ( Just old, Just policy ) ->
                            -- somebody else saved it first: go on from the policy as it is now, with what was typed on top
                            let
                                found =
                                    Conflict.merge (F.policyConflict (Ui.lang ctx))
                                        { base = F.policyState old (Form.init F.policyForm), mine = state, theirs = F.policyState policy state }
                            in
                            ( { model | policyForm = found.merged, policyConflict = Just found.changes, editing = Just policy, keys = keys }
                            , Cmd.batch [ fetchPolicies ctx, Klar.focus "policy-conflict" NoOp ]
                            , False
                            )

                        _ ->
                            ( { model | policyForm = state, keys = keys, policyConflict = Nothing }, Cmd.map PolicyFormMsg cmd, Ui.expired result )

        GotHolidays result ->
            case result of
                Ok ( year, items ) ->
                    ( { model | holidays = Remote.Loaded items, year = Just year }, Cmd.none, False )

                Err failure ->
                    ( { model | holidays = Remote.settle model.holidays (Err failure) }, Cmd.none, Ui.expired result )

        ReloadHolidays ->
            ( { model | holidays = Remote.Loading }, fetchHolidays ctx model.country model.year, False )

        CountryPicked code ->
            ( { model | country = code, holidays = Remote.Loading }, fetchHolidays ctx code model.year, False )

        YearStep delta ->
            let
                year =
                    Maybe.map (\y -> y + delta) model.year
            in
            ( { model | year = year, holidays = Remote.Loading }, fetchHolidays ctx model.country year, False )

        HolidayTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.holidayTable
            in
            ( { model | holidayTable = table }, Cmd.map HolidayTableMsg cmd, False )

        NewHoliday ->
            let
                ( modal, cmd ) =
                    Modal.open "add-holiday" model.holidayModal

                state =
                    Form.init F.holidayForm |> Form.set F.holidayFields.country (Just model.country) |> Form.markClean

                ( keys, addKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | holidayModal = modal, keys = keys, addKeys = addKeys, holidayForm = state, notice = Nothing }, Cmd.map HolidayModalMsg cmd, False )

        HolidayModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.holidayModal
            in
            ( { model | holidayModal = modal }, Cmd.map HolidayModalMsg cmd, False )

        HolidayFormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update F.holidayForm inner model.holidayForm
            in
            ( { model | holidayForm = state }, Cmd.map HolidayFormMsg cmd, False )

        HolidayDiscardMsg inner ->
            let
                next =
                    Discard.update { toModal = HolidayModalMsg, toDiscard = HolidayDiscardMsg } (Discard.ofForm model.holidayForm) inner model.holidayModal model.holidayDiscard
            in
            ( { model | holidayModal = next.modal, holidayDiscard = next.discard }, next.cmd, False )

        SaveHoliday ->
            if Submission.status (Form.submission model.holidayForm) == FormLayout.Submitting then
                ( model, Cmd.none, False )

            else
                let
                    attempt =
                        Form.submit (Ui.lang ctx) F.holidayForm model.holidayForm
                in
                case attempt.request of
                    Just request ->
                        let
                            ( addKeys, cmd ) =
                                Api.write (Ui.lang ctx)
                                    { method = "POST", url = "/api/holidays", body = Just (F.holidayBody request.values) }
                                    Admin.holidayAddedDecoder
                                    (HolidaySaved request.ticket)
                                    model.addKeys
                        in
                        ( { model | holidayForm = attempt.state, addKeys = addKeys }, Cmd.batch [ Cmd.map HolidayFormMsg attempt.cmd, cmd ], False )

                    Nothing ->
                        ( { model | holidayForm = attempt.state }, Cmd.map HolidayFormMsg attempt.cmd, False )

        HolidaySaved ticket reply ->
            let
                ( addKeys, result ) =
                    KlarApi.settle reply model.addKeys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Ui.pick ctx "Lagret." "Saved.") |> Result.mapError KlarApi.submissionError) F.holidayForm model.holidayForm
            in
            case result of
                Ok added ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.holidayModal

                        text =
                            Ui.pick ctx
                                ("Fridagen er lagt til. " ++ Ui.count ctx added.requests ( "søknad", "søknader" ) ( "request", "requests" ) ++ " fikk " ++ C.amount (Ui.lang ctx) added.returnedC ++ " tilbake.")
                                ("The day off is added. " ++ Ui.count ctx added.requests ( "søknad", "søknader" ) ( "request", "requests" ) ++ " got " ++ C.amount (Ui.lang ctx) added.returnedC ++ " back.")

                        shown =
                            if added.country == model.country then
                                fetchHolidays ctx model.country model.year

                            else
                                Cmd.none
                    in
                    ( { model | holidayForm = Form.markClean state, addKeys = addKeys, holidayModal = modal, notice = Just ( Theme.Success, text ) }
                    , Cmd.batch [ Cmd.map HolidayFormMsg cmd, Cmd.map HolidayModalMsg mcmd, shown ]
                    , False
                    )

                Err _ ->
                    ( { model | holidayForm = state, addKeys = addKeys }, Cmd.map HolidayFormMsg cmd, Ui.expired result )

        AskRemove holiday ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("remove-" ++ holiday.day) model.confirm

                ( keys, removeKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | confirm = dialog, removing = Just holiday, notice = Nothing, keys = keys, removeKeys = removeKeys }, Cmd.map ConfirmMsg cmd, False )

        ConfirmMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, False )

        CancelRemove ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, False )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.confirm
                in
                ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, False )

        DoRemove ->
            case model.removing of
                Just holiday ->
                    let
                        ( removeKeys, cmd ) =
                            Api.write (Ui.lang ctx)
                                { method = "DELETE", url = "/api/holidays/" ++ model.country ++ "/" ++ holiday.day, body = Nothing }
                                (D.succeed ())
                                Removed
                                model.removeKeys
                    in
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, removeKeys = removeKeys }, cmd, False )

                Nothing ->
                    ( model, Cmd.none, False )

        Removed reply ->
            let
                ( removeKeys, result ) =
                    KlarApi.settle reply model.removeKeys

                ( dialog, cmd ) =
                    ConfirmDialog.close model.confirm
            in
            case result of
                Ok () ->
                    ( { model | confirm = dialog, removeKeys = removeKeys, removing = Nothing, notice = Just ( Theme.Success, Ui.pick ctx "Fridagen er fjernet." "The day off is removed." ) }
                    , Cmd.batch [ Cmd.map ConfirmMsg cmd, fetchHolidays ctx model.country model.year, Klar.focus "policies-notice" NoOp ]
                    , False
                    )

                Err failure ->
                    ( { model | confirm = dialog, removeKeys = removeKeys, notice = Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure ) }
                      -- it may be gone all the same
                    , if Ui.expired result then
                        Cmd.map ConfirmMsg cmd

                      else
                        Cmd.batch [ Cmd.map ConfirmMsg cmd, fetchHolidays ctx model.country model.year ]
                    , Ui.expired result
                    )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )

        NoOp ->
            ( model, Cmd.none, False )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx
    in
    Layout.stack [ Layout.gap 6 ]
        ([ PageHeader.view
            [ PageHeader.title (t "Permisjonsregler og fridager" "Leave policies and days off")
            , PageHeader.tabs
                (Tabs.view TabsMsg
                    [ Tabs.ariaLabel (t "Permisjonsregler" "Leave policies")
                    , Tabs.tabs [ Tabs.tab PoliciesTab (t "Regler" "Policies"), Tabs.tab HolidaysTab (t "Fridager" "Days off") ]
                    , Tabs.settings ctx.settings
                    ]
                    model.tabs
                )
            ]
         , case model.notice of
            Just ( tone, text ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissNotice, Alert.id "policies-notice", Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
         ]
            ++ (case Tabs.active model.tabs of
                    PoliciesTab ->
                        [ policiesView ctx model ]

                    HolidaysTab ->
                        [ holidaysView ctx model ]
               )
        )


typeLabel : Context -> Admin.TypeName -> String
typeLabel ctx type_ =
    Ui.pick ctx type_.nameNb type_.nameEn


policiesView : Context -> Model -> Html Msg
policiesView ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx

        selected policies =
            policies.items
                |> List.filter (\p -> p.code == model.typeCode)
                |> List.sortBy (\p -> countryRank p.country)

        days c =
            C.amount lang c

        dayCount n =
            String.fromInt n
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.block ctx ReloadPolicies "policies" model.policies <|
            \policies ->
                [ Radio.view
                    [ Radio.label (t "Permisjonstype" "Leave type")
                    , Radio.id "policy-type"
                    , Radio.horizontal
                    , Radio.options (List.map (\ty -> Radio.option ty.code (typeLabel ctx ty)) policies.types)
                    , Radio.selected (Just model.typeCode)
                    , Radio.onChange TypePicked
                    ]
                , Compare.view
                    [ Compare.id "policy-compare"
                    , Compare.onlyDifferences model.onlyDifferences
                    , Compare.onOnlyDifferences OnlyDifferences
                    , Compare.settings ctx.settings
                    ]
                    { ariaLabel = t "Regler per land" "Policies by country"
                    , ids = Ids.string
                    , id = .country
                    , header =
                        \p ->
                            Layout.stack [ Layout.gap 1 ]
                                [ Html.text (countryName ctx p.country)
                                , Button.view [ Button.small, Button.secondary, Button.id ("edit-policy-" ++ p.country), Button.icon Icon.edit, Button.onClick (EditPolicy p), Button.settings ctx.settings ] (t "Rediger" "Edit")
                                ]
                    , fields =
                        [ Compare.heading (t "Opptjening" "Accrual")
                        , Compare.text (t "Metode" "Method") (\p -> methodLabel ctx p.method)
                        , Compare.text (t "Dager i året" "Days a year") (\p -> days p.annualC)
                        , Compare.text (t "Lovens minimum" "Statutory minimum") (\p -> days p.statutoryMinC)
                        , Compare.text (t "Ekstra fra alder" "Extra from age") (\p -> dayCount p.extraFromAge)
                        , Compare.text (t "Ekstra dager" "Extra days") (\p -> days p.extraC)
                        , Compare.heading (t "Overføring" "Carry-over")
                        , Compare.text (t "Største overføring" "Largest carry-over") (\p -> days p.carryCapC)
                        , Compare.maybe (t "Utløper" "Expires") (\p -> nonEmpty (Ui.Leave.dayOfYear ctx p.carryExpiry))
                        , Compare.heading (t "Søknader" "Requests")
                        , Compare.text (t "Halve dager" "Half days") (\p -> yesNo ctx p.halfDays)
                        , Compare.text (t "Varsel (dager)" "Notice (days)") (\p -> dayCount p.minNoticeDays)
                        , Compare.text (t "Lengste søknad (dager)" "Longest request (days)") (\p -> dayCount p.maxDays)
                        , Compare.text (t "Tillatt minus" "Allowed overdraft") (\p -> days p.negativeLimitC)
                        ]
                    }
                    (selected policies)
                ]
        )


holidaysView : Context -> Model -> Html Msg
holidaysView ctx model =
    let
        t =
            Ui.pick ctx

        year =
            model.year |> Maybe.map String.fromInt |> Maybe.withDefault ""
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 4, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.label (t "Land" "Country")
                , SegmentedControl.id "holiday-country"
                , SegmentedControl.options (List.map (\c -> SegmentedControl.option c (countryName ctx c)) countries)
                , SegmentedControl.selected model.country
                , SegmentedControl.onChange CountryPicked
                , SegmentedControl.settings ctx.settings
                ]
            , Button.view [ Button.secondary, Button.small, Button.id "year-previous", Button.icon Icon.chevronLeft, Button.onClick (YearStep -1), Button.settings ctx.settings ] (t "Året før" "Previous year")
            , Html.span [] [ Html.text year ]
            , Button.view [ Button.secondary, Button.small, Button.id "year-next", Button.icon Icon.chevronRight, Button.onClick (YearStep 1), Button.settings ctx.settings ] (t "Året etter" "Next year")
            , Layout.spacer
            , Button.view [ Button.primary, Button.id "add-holiday", Button.icon Icon.plus, Button.onClick NewHoliday, Button.settings ctx.settings ] (t "Legg til fridag for selskapet" "Add company day off")
            ]
        , Table.view HolidayTableMsg
            [ Table.rowId Ids.string .day
            , Table.rowLabel (\h -> Ui.day ctx h.day ++ " " ++ Ui.pick ctx h.nameNb h.nameEn)
            , Table.remote model.holidays
            , Table.columns
                [ Table.text (Table.columnId "day") (t "Dag" "Day") .day [ Table.cell (\r -> Html.text (Ui.day ctx r.day)), Table.minWidth 140 ]
                , Table.text (Table.columnId "name") (t "Navn" "Name") (\h -> Ui.pick ctx h.nameNb h.nameEn) [ Table.minWidth 220 ]
                , Table.text (Table.columnId "remove")
                    ""
                    (\h -> h.day)
                    [ Table.cell
                        (\h ->
                            Button.view [ Button.small, Button.secondary, Button.id ("remove-" ++ h.day), Button.icon Icon.trash, Button.onClick (AskRemove h), Button.settings ctx.settings ] (t "Fjern" "Remove")
                        )
                    ]
                ]
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings ctx.settings
            , Table.ariaLabel (t "Fridager" "Days off")
            , Table.emptyState [ EmptyState.title (t "Ingen fridager" "No days off") ]
            ]
            model.holidayTable
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        t =
            Ui.pick ctx

        policyView =
            Form.bind (Ui.lang ctx) PolicyFormMsg F.policyForm model.policyForm

        holidayView =
            Form.bind (Ui.lang ctx) HolidayFormMsg F.holidayForm model.holidayForm

        savingPolicy =
            Submission.status (Form.submission model.policyForm) == FormLayout.Submitting

        savingHoliday =
            Submission.status (Form.submission model.holidayForm) == FormLayout.Submitting

        title =
            case model.editing of
                Just p ->
                    t "Rediger regel: " "Edit policy: " ++ countryName ctx p.country

                Nothing ->
                    ""

        fields =
            F.policyFields

        number field =
            Form.numberInput policyView field [ NumberInput.settings ctx.settings ]

        countryOptions =
            Remote.Loaded (List.map (\c -> Select.option c (countryName ctx c)) countries)
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium, Drawer.right, Drawer.onRequestClose (PolicyDiscardMsg Discard.request), Drawer.settings ctx.settings ]
        model.drawer
        title
        [ FormLayout.view [ FormLayout.id "policy", FormLayout.onSubmit SavePolicy, FormLayout.saving savingPolicy, FormLayout.settings ctx.settings ]
            [ Conflict.view ctx "policy-conflict" model.policyConflict
            , Form.summary policyView
            , number fields.annual
            , number fields.extraAge
            , number fields.extra
            , number fields.carryCap
            , Form.textInput policyView fields.expiry [ TextInput.settings ctx.settings ]
            , Form.switch policyView fields.half [ Switch.settings ctx.settings ]
            , number fields.notice
            , number fields.maxDays
            , number fields.negative
            , Submission.view [ FormLayout.onRetry SavePolicy, FormLayout.settings ctx.settings ] (Form.submission model.policyForm)
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.id "policy-cancel", Button.onClick (PolicyDiscardMsg Discard.request), Button.settings ctx.settings ] (t "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "policy-save", Button.loading savingPolicy, Button.settings ctx.settings ] (t "Lagre" "Save")
                ]
            ]
        ]
    , Discard.view ctx PolicyDiscardMsg model.policyDiscard
    , Modal.view HolidayModalMsg
        [ Modal.medium, Modal.busy savingHoliday, Modal.onRequestClose (HolidayDiscardMsg Discard.request), Modal.settings ctx.settings ]
        model.holidayModal
        (t "Legg til fridag for selskapet" "Add company day off")
        [ FormLayout.view [ FormLayout.id "holiday", FormLayout.onSubmit SaveHoliday, FormLayout.saving savingHoliday, FormLayout.settings ctx.settings ]
            [ Form.summary holidayView
            , Form.select holidayView F.holidayFields.country countryOptions [ Select.settings ctx.settings ]
            , Form.datePicker holidayView F.holidayFields.day []
            , Form.textInput holidayView F.holidayFields.name [ TextInput.settings ctx.settings ]
            , Submission.view [ FormLayout.onRetry SaveHoliday, FormLayout.settings ctx.settings ] (Form.submission model.holidayForm)
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.id "holiday-cancel", Button.onClick (HolidayDiscardMsg Discard.request), Button.settings ctx.settings ] (t "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "holiday-save", Button.loading savingHoliday, Button.settings ctx.settings ] (t "Legg til" "Add")
                ]
            ]
        ]
    , Discard.view ctx HolidayDiscardMsg model.holidayDiscard
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (t "Fridagen forsvinner fra kalenderen. Fravær som allerede har fått dagen tilbake, får den ikke igjen." "The day leaves the calendar. Leave that already got the day back does not lose it again.")
        , ConfirmDialog.confirmLabel (t "Fjern fridagen" "Remove day off")
        , ConfirmDialog.onConfirm DoRemove
        , ConfirmDialog.onCancel CancelRemove
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (t "Fjerne " "Remove " ++ (model.removing |> Maybe.map (.day >> Ui.day ctx) |> Maybe.withDefault "") ++ "?")
    ]
