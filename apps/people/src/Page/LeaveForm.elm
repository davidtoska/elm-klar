module Page.LeaveForm exposing (Model, Msg, init, isDirty, update, view)

{-| Request time off (screen 12), for a new request and for changing a pending one.

  - The form asks the server for the cost after every change of type, dates or half
    days. Each question has a number; an answer with another number than the last one
    asked is dropped, so a slow reply never overwrites a newer one. The preview keeps its
    old figures while the next ones are on their way (`Remote.refresh`), so nothing in the
    form moves or loses focus.
  - The rules of `checkLeave` come back twice: as `fields` in the preview, and as the 422
    of the write, which lands on the field of the same name (both dates problems on the
    period field).
  - A type with no approval chain (sick leave) is "Register absence".

-}

import Api exposing (Failure)
import Api.Leave as Leave exposing (Detail, LeaveType, Preview)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Leave as C
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DateRangePicker as DateRangePicker
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui



-- The declaration


type alias Fields =
    { kind : Form.Field (Maybe String)
    , dates : Form.Field (Maybe ( Date, Date ))
    , halfStart : Form.Field Bool
    , halfEnd : Form.Field Bool
    , reason : Form.Field String
    }


type alias Values =
    { kind : String
    , dates : ( Date, Date )
    , halfStart : Bool
    , halfEnd : Bool
    , reason : Maybe String
    }


form : Form.Form () Fields Values
form =
    Spec.define "leave" Fields Values
        |> Spec.with (Spec.choice Ids.string "Type" |> Spec.label (\l -> C.typeWord l) |> Spec.required |> Spec.serverKey "type")
        |> Spec.with (Spec.dateRange "Period" |> Spec.label (\l -> C.periodWord l) |> Spec.required |> Spec.serverKey "dates")
        |> Spec.with (Spec.toggle "Half day at the start" |> Spec.label (\l -> C.halfStartWord l) |> Spec.serverKey "halfStart")
        |> Spec.with (Spec.toggle "Half day at the end" |> Spec.label (\l -> C.halfEndWord l) |> Spec.serverKey "halfEnd")
        |> Spec.with (Spec.text "Note" |> Spec.label (\l -> C.noteWord l) |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "reason")
        |> Spec.build


fields : Fields
fields =
    Form.fields form



-- The model


type alias Model =
    { editing : Maybe Int
    , types : Remote (List LeaveType)
    , source : Remote Detail
    , form : Form.State ()
    , preview : Remote Preview
    , asked : Maybe String
    , ticket : Int
    , writes : Api.Writes
    }


type Msg
    = FormMsg Form.Msg
    | GotTypes (Result Failure (List LeaveType))
    | GotSource (Result Failure Detail)
    | GotPreview Int (Result Failure Preview)
    | Reload
    | Save
    | Replied Submission.Ticket (Result Failure Int)


init : Context -> Maybe Int -> ( Model, Cmd Msg )
init ctx editing =
    ( { editing = editing
      , types = Remote.Loading
      , source =
            case editing of
                Just _ ->
                    Remote.Loading

                Nothing ->
                    Remote.NotAsked
      , form = Form.init form
      , preview = Remote.NotAsked
      , asked = Nothing
      , ticket = 0
      , writes = Api.noWrites
      }
    , loadAll ctx editing
    )


loadAll : Context -> Maybe Int -> Cmd Msg
loadAll ctx editing =
    Cmd.batch
        (Api.get (Ui.lang ctx) "/api/leave/types" Leave.typesDecoder GotTypes
            :: (case editing of
                    Just id ->
                        [ Api.get (Ui.lang ctx) ("/api/leave/requests/" ++ String.fromInt id) Leave.detailDecoder GotSource ]

                    Nothing ->
                        []
               )
        )


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


typeOf : Model -> Maybe LeaveType
typeOf model =
    case ( Form.get fields.kind model.form, Remote.toMaybe model.types ) of
        ( Just code, Just types ) ->
            List.filter (\t -> t.code == code) types |> List.head

        _ ->
            Nothing


{-| The request the preview would ask now: nothing until a type and both dates are set.
-}
previewPathOf : Model -> Maybe String
previewPathOf model =
    case ( Form.get fields.kind model.form, Form.get fields.dates model.form ) of
        ( Just kind, Just ( from, to ) ) ->
            let
                halves =
                    typeOf model |> Maybe.map .halfDays |> Maybe.withDefault False
            in
            Just
                (Leave.previewPath model.editing
                    { code = kind
                    , startDate = Date.toIso from
                    , endDate = Date.toIso to
                    , halfStart = halves && Form.get fields.halfStart model.form
                    , halfEnd = halves && Form.get fields.halfEnd model.form
                    , reason = ""
                    }
                )

        _ ->
            Nothing


{-| Asks the server again when what the preview depends on has changed.
-}
ask : Context -> Model -> ( Model, Cmd Msg )
ask ctx model =
    let
        wanted =
            previewPathOf model
    in
    if wanted == model.asked then
        ( model, Cmd.none )

    else
        case wanted of
            Nothing ->
                ( { model | asked = Nothing, preview = Remote.NotAsked, ticket = model.ticket + 1 }, Cmd.none )

            Just path ->
                let
                    ticket =
                        model.ticket + 1
                in
                ( { model
                    | asked = wanted
                    , ticket = ticket
                    , preview =
                        case model.preview of
                            Remote.Loaded _ ->
                                Remote.refresh model.preview

                            _ ->
                                Remote.Loading
                  }
                , Api.get (Ui.lang ctx) path Leave.previewDecoder (GotPreview ticket)
                )


fill : Detail -> Form.State () -> Form.State ()
fill d state =
    let
        r =
            d.request
    in
    state
        |> Form.set fields.kind (Just r.code)
        |> Form.set fields.dates (Maybe.map2 Tuple.pair (Date.fromIso r.startDate) (Date.fromIso r.endDate))
        |> Form.set fields.halfStart r.halfStart
        |> Form.set fields.halfEnd r.halfEnd
        |> Form.set fields.reason r.reason
        |> Form.markClean



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                ( next, askCmd ) =
                    ask ctx { model | form = state }
            in
            ( next, Cmd.batch [ Cmd.map FormMsg cmd, askCmd ], False )

        GotTypes result ->
            let
                loaded =
                    { model | types = Ui.settle model.types result }

                start =
                    case ( result, model.editing ) of
                        ( Ok _, Nothing ) ->
                            if Form.get fields.kind model.form == Nothing then
                                { loaded | form = Form.set fields.kind (Just "vacation") model.form |> Form.markClean }

                            else
                                loaded

                        _ ->
                            loaded

                ( next, cmd ) =
                    ask ctx start
            in
            ( next, cmd, Ui.expired result )

        GotSource result ->
            case result of
                Ok detail ->
                    let
                        ( next, cmd ) =
                            ask ctx { model | source = Remote.Loaded detail, form = fill detail model.form }
                    in
                    ( next, cmd, False )

                Err _ ->
                    ( { model | source = Ui.settle model.source result }, Cmd.none, Ui.expired result )

        GotPreview ticket result ->
            if ticket /= model.ticket then
                -- a late answer to a question that is no longer the form's
                ( model, Cmd.none, False )

            else
                ( { model | preview = Ui.settle model.preview result }, Cmd.none, Ui.expired result )

        Reload ->
            ( { model | types = Remote.Loading, source = Remote.toMaybe model.source |> Maybe.map (\_ -> Remote.Loading) |> Maybe.withDefault model.source, asked = Nothing }
            , loadAll ctx model.editing
            , False
            )

        Save ->
            save ctx model

        Replied ticket result ->
            let
                writes =
                    Api.settleWrite result model.writes

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> C.savedWord (Ui.lang ctx)) |> Result.mapError (fromServer >> Api.toSubmission)) form model.form
            in
            case result of
                Ok id ->
                    ( { model | form = Form.markClean state, writes = writes }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Nav.pushUrl ctx.key (Route.href (Route.LeaveRequest id)) ]
                    , False
                    )

                Err _ ->
                    ( { model | form = state, writes = writes }, Cmd.map FormMsg cmd, Ui.expired result )


{-| Both date rules of the server land on the one period field.
-}
fromServer : Failure -> Failure
fromServer failure =
    let
        rename key =
            if key == "startDate" || key == "endDate" then
                "dates"

            else
                key

        keep ( key, message ) fields_ =
            Dict.update (rename key) (\old -> Just (Maybe.withDefault message old)) fields_
    in
    { failure | fields = List.foldl keep Dict.empty (Dict.toList failure.fields |> List.sortBy Tuple.first |> List.reverse) }


save : Context -> Model -> ( Model, Cmd Msg, Bool )
save ctx model =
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
                        body model request.values

                    ( key, writes ) =
                        Api.keyFor ctx.keySeed "leave" payload model.writes

                    ( method, url ) =
                        case model.editing of
                            Just id ->
                                ( "PUT", "/api/leave/requests/" ++ String.fromInt id )

                            Nothing ->
                                ( "POST", "/api/leave/requests" )
                in
                ( { model | form = attempt.state, writes = writes }
                , Cmd.batch
                    [ Cmd.map FormMsg attempt.cmd
                    , Api.send (Ui.lang ctx) method url key payload (D.field "id" D.int) (Replied request.ticket)
                    ]
                , False
                )

            Nothing ->
                ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )


body : Model -> Values -> E.Value
body model v =
    let
        ( from, to ) =
            v.dates

        halves =
            typeOf model |> Maybe.map .halfDays |> Maybe.withDefault False

        version =
            Remote.toMaybe model.source |> Maybe.map (\d -> [ ( "version", E.int d.request.version ) ]) |> Maybe.withDefault []
    in
    E.object
        ([ ( "type", E.string v.kind )
         , ( "startDate", E.string (Date.toIso from) )
         , ( "endDate", E.string (Date.toIso to) )
         , ( "halfStart", E.bool (halves && v.halfStart) )
         , ( "halfEnd", E.bool (halves && v.halfEnd) )
         , ( "reason", E.string (Maybe.withDefault "" v.reason |> String.trim) )
         ]
            ++ version
        )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        backTo =
            case model.editing of
                Just id ->
                    Route.href (Route.LeaveRequest id)

                Nothing ->
                    Route.href Route.Leave

        registers =
            typeOf model |> Maybe.map (\t -> t.chain == "none") |> Maybe.withDefault False

        title =
            case ( model.editing, registers ) of
                ( Just _, _ ) ->
                    Ui.pick ctx "Endre fraværssøknad" "Change leave request"

                ( Nothing, True ) ->
                    Ui.pick ctx "Registrer fravær" "Register absence"

                _ ->
                    Ui.pick ctx "Søk om fravær" "Request time off"
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = backTo, label = Ui.pick ctx "Tilbake" "Back" }
            ]
            :: RemoteView.view [ RemoteView.id "leave-form", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                (Remote.map2 (\types _ -> types) model.types (sourceReady model))
                (\types -> [ formView ctx model types registers backTo ])
        )


sourceReady : Model -> Remote ()
sourceReady model =
    case model.editing of
        Just _ ->
            Remote.map (\_ -> ()) model.source

        Nothing ->
            Remote.Loaded ()


formView : Context -> Model -> List LeaveType -> Bool -> String -> Html Msg
formView ctx model types registers backTo =
    let
        lang =
            Ui.lang ctx

        v =
            Form.bind lang FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        halves =
            typeOf model |> Maybe.map .halfDays |> Maybe.withDefault False

        options =
            List.map (\t -> Select.option t.code (C.leaveTypeName lang t)) types
    in
    FormLayout.view [ FormLayout.id "leave", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.section (Ui.pick ctx "Fraværet" "The leave")
            ""
            [ Form.radio v fields.kind options []
            , Form.dateRangePicker v fields.dates [ DateRangePicker.settings ctx.settings ]
            , if halves then
                FormLayout.grid 2
                    [ Form.switch v fields.halfStart [ Switch.settings ctx.settings ]
                    , Form.switch v fields.halfEnd [ Switch.settings ctx.settings ]
                    ]

              else
                Html.text ""
            , Form.textArea v fields.reason [ TextArea.rows 3, TextArea.settings ctx.settings ]
            ]
        , previewCard ctx model
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal backTo), Button.settings ctx.settings ] (Ui.pick ctx "Avbryt" "Cancel")
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.send, Button.id "send-leave", Button.loading saving, Button.settings ctx.settings ]
                (if registers then
                    Ui.pick ctx "Registrer" "Register"

                 else
                    Ui.pick ctx "Send søknad" "Send request"
                )
            ]
        ]


{-| What the request would cost and who will see it, from the server.
-}
previewCard : Context -> Model -> Html Msg
previewCard ctx model =
    Card.view [ Card.title (Ui.pick ctx "Forhåndsvisning" "Preview"), Card.id "leave-preview" ]
        [ case model.preview of
            Remote.NotAsked ->
                Text.muted (Ui.pick ctx "Velg type og perioden for å se hva søknaden koster." "Choose the type and the period to see what the request costs.")

            Remote.Loading ->
                Text.muted (Ui.pick ctx "Regner ut ..." "Working it out ...")

            Remote.Failed problem ->
                Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ]
                    (Remote.detail (Ui.lang ctx) problem |> Maybe.withDefault (Ui.pick ctx "Forhåndsvisningen kunne ikke hentes." "The preview could not be fetched."))

            other ->
                case Remote.toMaybe other of
                    Just p ->
                        facts ctx p

                    Nothing ->
                        Html.text ""
        ]


facts : Context -> Preview -> Html Msg
facts ctx p =
    let
        lang =
            Ui.lang ctx

        problems =
            Dict.toList p.fields |> List.filter (\( k, _ ) -> k /= "reason") |> List.map Tuple.second

        daysText =
            if p.amountC == 0 then
                ""

            else
                Ui.pick ctx (daysWord lang p.amountC "arbeidsdag" "arbeidsdager") (daysWord lang p.amountC "working day" "working days")
                    ++ (if p.workDays /= "" && p.workDays /= "12345" then
                            " (" ++ Ui.pick ctx "du jobber " "you work " ++ C.weekdays lang p.workDays ++ ")"

                        else
                            ""
                       )

        row label value =
            if value == "" then
                []

            else
                [ DescriptionList.text label value ]
    in
    Layout.stack [ Layout.gap 3 ]
        (List.map (\m -> Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] m) problems
            ++ [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                    (row (Ui.pick ctx "Kostnad" "Cost") daysText
                        ++ row (Ui.pick ctx "Helligdager i perioden" "Public holidays in the period")
                            (String.join "; " (List.map (\h -> h.day ++ " " ++ Ui.pick ctx h.nameNb h.nameEn) p.holidays))
                        ++ List.concatMap (yearRow ctx) p.years
                        ++ row (Ui.pick ctx "Godkjennes av" "Approved by")
                            (if p.status == "approved" then
                                Ui.pick ctx "Registreres med en gang, ingen godkjenning trengs." "Registered at once, no approval needed."

                             else
                                String.join ", " p.approvers
                            )
                    )
               ]
            ++ (if p.needsCertificate then
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (Ui.pick ctx "Dette trenger sykmelding." "This needs a medical certificate.") ]

                else
                    []
               )
            ++ (if List.isEmpty p.coverageDays then
                    []

                else
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ]
                        (Ui.pick ctx "Avdelingen kommer under minstebemanningen disse dagene: " "The department falls under its minimum cover on: " ++ String.join ", " p.coverageDays)
                    ]
               )
            ++ [ awayView ctx p ]
        )


daysWord : Locale -> Int -> String -> String -> String
daysWord lang centidays one many =
    let
        text =
            C.amount lang centidays
                |> String.split " "
                |> List.head
                |> Maybe.withDefault ""
    in
    text
        ++ " "
        ++ (if centidays == 100 then
                one

            else
                many
           )


yearRow : Context -> Leave.YearUse -> List (DescriptionList.Item msg)
yearRow ctx u =
    let
        lang =
            Ui.lang ctx

        head =
            String.fromInt u.year
    in
    [ DescriptionList.text (Ui.pick ctx ("Saldo " ++ head) ("Balance " ++ head))
        (Ui.pick ctx "Teller mot din rett i " "Counts against your "
            ++ head
            ++ (if u.projected then
                    Ui.pick ctx " (anslått). " " entitlement (projected). "

                else
                    Ui.pick ctx ". " " entitlement. "
               )
            ++ Ui.pick ctx "Igjen etterpå: " "Left afterwards: "
            ++ C.amount lang u.afterC
        )
    ]


awayView : Context -> Preview -> Html Msg
awayView ctx p =
    if List.isEmpty p.teammates then
        Text.muted (Ui.pick ctx "Ingen i teamet er borte i perioden." "Nobody on your team is away in the period.")

    else
        Layout.row [ Layout.gap 3, Layout.alignCenter ]
            [ Avatar.group [ Avatar.settings ctx.settings ] (List.map (\a -> Avatar.entry a.name) p.teammates)
            , Text.muted
                (Ui.pick ctx "Borte samtidig: " "Away at the same time: "
                    ++ String.join ", " (List.map (\a -> a.name ++ " (" ++ a.startDate ++ " - " ++ a.endDate ++ ")") p.teammates)
                )
            ]
