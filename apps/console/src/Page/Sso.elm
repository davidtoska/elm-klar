module Page.Sso exposing (Model, Msg, Values, connectionForm, discard, enter, fillValues, init, isDirty, overlays, update, view)

{-| Single sign-on (screen 47, E7): one connection per organisation in four steps, each a card
under a `Stepper`: configure, test, activate, require. The server owns the state; the page asks
for a step and shows what comes back.
-}

import Api
import Api.Sso as Sso exposing (Connection)
import Context exposing (Context, Out(..))
import Copy.Sso as Texts
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Route
import Ui


type alias Fields =
    { entityId : Form.Field String
    , ssoUrl : Form.Field String
    , certificate : Form.Field String
    }


type alias Values =
    { entityId : String
    , ssoUrl : String
    , certificate : String
    }


connectionForm : Locale -> Form.Form () Fields Values
connectionForm locale =
    Spec.define "sso" Fields Values
        |> Spec.with (Spec.text (Texts.entityId locale) |> Spec.required |> Spec.hint Texts.entityIdHint |> Spec.serverKey "entityId")
        |> Spec.with (Spec.text (Texts.ssoUrl locale) |> Spec.required |> Spec.serverKey "ssoUrl")
        |> Spec.with (Spec.text (Texts.certificate locale) |> Spec.required |> Spec.hint Texts.certificateHint |> Spec.serverKey "certificatePem")
        |> Spec.build


{-| A record written into the form (also for the round-trip test).
-}
fillValues : Locale -> Values -> Form.State () -> Form.State ()
fillValues locale v state =
    let
        f =
            Form.fields (connectionForm locale)
    in
    state
        |> Form.set f.entityId v.entityId
        |> Form.set f.ssoUrl v.ssoUrl
        |> Form.set f.certificate v.certificate


{-| The step a dialog asks about.
-}
type Question
    = Deactivate
    | Enforce
    | Relax


type alias Model =
    { tenantId : Int
    , connection : Remote Connection
    , form : Form.State ()
    , dialog : ConfirmDialog.State
    , asked : Maybe Question
    , busy : Bool
    , keys : Api.Keys
    }


type Msg
    = Got Int (Result Api.Failure Connection)
    | Retry
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Connection)
    | Test
    | Activate
    | Stepped (Result Api.Failure Connection)
    | Ask Question
    | DialogMsg ConfirmDialog.Msg
    | Cancel
    | Confirm Question
    | Answered Question (Result Api.Failure Connection)


init : Model
init =
    { tenantId = 0
    , connection = Remote.NotAsked
    , form = Form.init (connectionForm Klar.Locale.default)
    , dialog = ConfirmDialog.init "sso-dialog"
    , asked = Nothing
    , busy = False
    , keys = Api.initKeys
    }


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


discard : Model -> Model
discard _ =
    init


path : Model -> String -> String
path model tail =
    "/api/tenants/" ++ String.fromInt model.tenantId ++ "/sso" ++ tail


fetch : Context -> Model -> Cmd Msg
fetch context model =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path model ""
        , key = ""
        , body = Nothing
        , decoder = Sso.connectionDecoder
        , toMsg = Got model.tenantId
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    let
        base =
            if model.tenantId == id then
                model

            else
                { init | tenantId = id, keys = Api.initKeys }

        next =
            { base | connection = Remote.refresh base.connection }
    in
    ( next, fetch context next, [] )


{-| Take what the server holds. An open draft is kept: the next save sends it with the new version.
-}
hold : Context -> Connection -> Model -> Model
hold context connection model =
    let
        locale =
            Settings.locale context.settings
    in
    { model
        | connection = Remote.Loaded connection
        , form =
            if isDirty model then
                model.form

            else
                Form.init (connectionForm locale)
                    |> fillValues locale { entityId = connection.entityId, ssoUrl = connection.ssoUrl, certificate = connection.certificatePem }
                    |> Form.markClean
    }


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


post : Context -> Model -> String -> List ( String, Encode.Value ) -> (Result Api.Failure Connection -> Msg) -> ( Model, Cmd Msg )
post context model tail body toMsg =
    let
        ( key, keys ) =
            Api.takeKey context.keySeed model.keys
    in
    ( { model | keys = keys }
    , Api.request
        { locale = Settings.locale context.settings
        , method = "POST"
        , path = path model tail
        , key = key
        , body = Just (Encode.object body)
        , decoder = Sso.connectionDecoder
        , toMsg = toMsg
        }
    )


step : Context -> Model -> String -> List ( String, Encode.Value ) -> ( Model, Cmd Msg, List Out )
step context model tail body =
    if model.busy then
        ( model, Cmd.none, [] )

    else
        post context { model | busy = True } tail body Stepped
            |> (\( next, cmd ) -> ( next, cmd, [] ))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        form =
            connectionForm locale
    in
    case msg of
        Got id result ->
            if id /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok connection ->
                        ( hold context connection model, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | connection = Remote.settle model.connection (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | connection = Remote.refresh model.connection }, fetch context model, [] )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = next }, Cmd.map FormMsg cmd, [] )

        Save ->
            let
                attempt =
                    Form.submit locale form model.form
            in
            case ( attempt.request, Remote.toMaybe model.connection ) of
                ( Just r, Just connection ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey context.keySeed model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.request
                            { locale = locale
                            , method = "PUT"
                            , path = path model ""
                            , key = key
                            , body =
                                Just
                                    (Encode.object
                                        [ ( "entityId", Encode.string r.values.entityId )
                                        , ( "ssoUrl", Encode.string r.values.ssoUrl )
                                        , ( "certificatePem", Encode.string r.values.certificate )
                                        , ( "version", Encode.int connection.version )
                                        ]
                                    )
                            , decoder = Sso.connectionDecoder
                            , toMsg = Saved r.ticket
                            }
                        ]
                    , []
                    )

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Texts.saved locale) result |> Result.mapError Api.toSubmission) form model.form

                settled =
                    { model | form = next, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok connection ->
                    ( hold context connection { settled | form = Form.markClean next }
                    , Cmd.map FormMsg cmd
                    , [ Notify Theme.Success (Texts.saved locale) ]
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( settled, Cmd.map FormMsg cmd, [ SessionEnded ] )

                    else if failure.status == 409 then
                        -- the facts beside the form show the newer version, the draft stays
                        ( settled, Cmd.batch [ Cmd.map FormMsg cmd, fetch context settled ], [] )

                    else
                        ( settled, Cmd.map FormMsg cmd, [] )

        Test ->
            step context model "/test" []

        Activate ->
            step context model "/activate" [ ( "active", Encode.bool True ) ]

        Stepped result ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok connection ->
                    ( hold context connection settled, Cmd.none, [] )

                Err failure ->
                    ( settled, fetch context settled, failed failure )

        Ask question ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open (openerOf question) model.dialog
            in
            ( { model | dialog = dialog, asked = Just question }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                closeDialog model

        Confirm question ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                let
                    ( tail, body ) =
                        case question of
                            Deactivate ->
                                ( "/activate", [ ( "active", Encode.bool False ) ] )

                            Enforce ->
                                ( "/enforce", [ ( "enforced", Encode.bool True ) ] )

                            Relax ->
                                ( "/enforce", [ ( "enforced", Encode.bool False ) ] )

                    ( next, cmd ) =
                        post context { model | dialog = ConfirmDialog.setBusy model.dialog } tail body (Answered question)
                in
                ( next, cmd, [] )

        Answered question result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok connection ->
                    let
                        ( closed, cmd, _ ) =
                            closeDialog (hold context connection settled)

                        text =
                            case question of
                                Deactivate ->
                                    Texts.deactivated locale

                                Enforce ->
                                    Texts.enforced locale

                                Relax ->
                                    Texts.relaxed locale
                    in
                    ( closed, cmd, [ Notify Theme.Success text ] )

                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) settled.dialog }
                    , Cmd.none
                    , if failure.status == 401 then
                        [ SessionEnded ]

                      else
                        []
                    )


openerOf : Question -> String
openerOf question =
    case question of
        Deactivate ->
            "sso-deactivate"

        Enforce ->
            "sso-enforce"

        Relax ->
            "sso-relax"


closeDialog : Model -> ( Model, Cmd Msg, List Out )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, asked = Nothing }, Cmd.map DialogMsg cmd, [] )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    case ( model.asked, Remote.toMaybe model.connection ) of
        ( Just question, Just connection ) ->
            let
                ( title, texts, label ) =
                    case question of
                        Deactivate ->
                            ( Texts.deactivateQuestion locale, [ ConfirmDialog.message (Texts.deactivateMessage locale) ], Texts.deactivate locale )

                        Enforce ->
                            ( Texts.enforceQuestion locale
                            , [ ConfirmDialog.message (Texts.enforceMessage locale)
                              , ConfirmDialog.consequences [ Texts.ownersKeep locale, Texts.sessionsStay locale ]
                              , ConfirmDialog.body (outsideList locale connection)
                              ]
                            , Texts.enforce locale
                            )

                        Relax ->
                            ( Texts.relaxQuestion locale, [ ConfirmDialog.message (Texts.relaxMessage locale) ], Texts.relax locale )
            in
            [ ConfirmDialog.view DialogMsg
                (texts
                    ++ [ ConfirmDialog.tone Theme.Warning
                       , ConfirmDialog.confirmLabel label
                       , ConfirmDialog.onConfirm (Confirm question)
                       , ConfirmDialog.onCancel Cancel
                       , ConfirmDialog.settings context.settings
                       ]
                )
                model.dialog
                title
            ]

        _ ->
            []


{-| Who has an address outside the verified domains, at most five by name.
-}
outsideList : Locale -> Connection -> List (Html msg)
outsideList locale connection =
    let
        shown =
            List.take 5 connection.outside.members

        more =
            connection.outside.count - List.length shown
    in
    Text.paragraph (Texts.outside locale connection.outside.count)
        :: List.map (\person -> Text.caption (person.name ++ " · " ++ person.email)) shown
        ++ (if more > 0 then
                [ Text.caption (Texts.outsideMore locale more) ]

            else
                []
           )


certificateTone : String -> Theme.Tone
certificateTone state =
    case state of
        "valid" ->
            Theme.Success

        "expiring" ->
            Theme.Warning

        _ ->
            Theme.Danger


{-| What is saved. With the form under it, only what the form does not show, the certificate;
a changed draft can be compared with the saved values.
-}
facts : Context -> Bool -> Connection -> List (Html Msg)
facts context editable connection =
    let
        locale =
            Settings.locale context.settings
    in
    if connection.status == "none" then
        []

    else
        [ DescriptionList.view [ DescriptionList.labelBeside, DescriptionList.settings context.settings ]
            ((if editable then
                []

              else
                [ DescriptionList.text (Texts.entityId locale) connection.entityId
                , DescriptionList.text (Texts.ssoUrl locale) connection.ssoUrl
                ]
             )
                ++ (case connection.certificate of
                        Just certificate ->
                            [ DescriptionList.text (Texts.subject locale) certificate.subject
                            , DescriptionList.text (Texts.fingerprint locale) certificate.fingerprint
                            , DescriptionList.text (Texts.validFrom locale) (Settings.dateTime context.settings certificate.notBeforeAt)
                            , DescriptionList.html (Texts.expires locale)
                                (Layout.row [ Layout.gap 2, Layout.wrap ]
                                    [ Text.text (Settings.dateTime context.settings certificate.notAfterAt)
                                    , Badge.status (certificateTone certificate.state) (Texts.certificateState locale certificate.state)
                                    ]
                                )
                            ]

                        Nothing ->
                            []
                   )
            )
        ]


configureCard : Context -> Model -> Bool -> Connection -> Html Msg
configureCard context model editable connection =
    let
        locale =
            Settings.locale context.settings

        f =
            Form.fields (connectionForm locale)

        v =
            Form.bind locale FormMsg (connectionForm locale) model.form
    in
    Card.view [ Card.title (Texts.configureTitle locale), Card.id "sso-configure" ]
        [ Layout.stack [ Layout.gap 4 ]
            (facts context (editable && not (isDirty model)) connection
                ++ (if editable then
                        [ FormLayout.view [ FormLayout.id "sso-form", FormLayout.onSubmit Save, FormLayout.settings context.settings ]
                            [ Text.secondary (Texts.configureIntro locale)
                            , Form.summary v
                            , Form.textInput v f.entityId []
                            , Form.textInput v f.ssoUrl []
                            , Form.textArea v f.certificate [ TextArea.rows 5, TextArea.verbatim ]
                            , FormLayout.actions
                                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings context.settings ] (Form.submission model.form)
                                , Button.view [ Button.primary, Button.submit, Button.id "sso-save", Button.settings context.settings ] (Texts.save locale)
                                ]
                            ]
                        ]

                    else
                        []
                   )
            )
        ]


resultTone : String -> Theme.Tone
resultTone result =
    case result of
        "passed" ->
            Theme.Success

        "expiring" ->
            Theme.Warning

        _ ->
            Theme.Danger


testCard : Context -> Model -> Bool -> Connection -> Html Msg
testCard context model manage connection =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.testTitle locale), Card.id "sso-test-card" ]
        [ Layout.stack [ Layout.gap 3 ]
            ([ Text.secondary (Texts.testIntro locale)
             , case connection.lastTestAt of
                Just at ->
                    Alert.view
                        [ Alert.tone (resultTone connection.lastTestResult)
                        , Alert.polite
                        , Alert.title (Texts.testResult locale connection.lastTestResult)
                        , Alert.settings context.settings
                        ]
                        (Texts.lastTest locale (Settings.dateTime context.settings at))

                Nothing ->
                    Text.caption (Texts.neverTested locale)
             ]
                ++ button context manage [ Button.secondary, Button.id "sso-test", Button.loading model.busy, Button.disabled (connection.status == "none"), Button.onClick Test ] (Texts.runTest locale)
            )
        ]


{-| One button of a step, in a row so it keeps its own width; nothing for a person who may only look.
-}
button : Context -> Bool -> List (Button.Attribute Msg) -> String -> List (Html Msg)
button context manage attributes label =
    if manage then
        [ Layout.row [] [ Button.view (attributes ++ [ Button.settings context.settings ]) label ] ]

    else
        []


activateCard : Context -> Model -> Bool -> Connection -> Html Msg
activateCard context model manage connection =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.activateTitle locale), Card.id "sso-activate-card" ]
        [ Layout.stack [ Layout.gap 3 ]
            ((if connection.enforced then
                []

              else
                [ Text.secondary (Texts.activateIntro locale) ]
             )
                ++ (if connection.status == "active" then
                        [ Text.paragraph (Texts.active locale)
                        , DescriptionList.view [ DescriptionList.labelBeside, DescriptionList.settings context.settings ]
                            [ DescriptionList.text (Texts.openProvider locale) (context.origin ++ Route.href (Route.SsoLogin connection.slug)) ]
                        ]
                            ++ button context (manage && not connection.enforced) [ Button.secondary, Button.id "sso-deactivate", Button.onClick (Ask Deactivate) ] (Texts.deactivate locale)

                    else
                        button context manage [ Button.primary, Button.id "sso-activate", Button.loading model.busy, Button.disabled (connection.status /= "tested"), Button.onClick Activate ] (Texts.activate locale)
                   )
            )
        ]


enforceCard : Context -> Bool -> Connection -> Html Msg
enforceCard context manage connection =
    let
        locale =
            Settings.locale context.settings

        ready =
            connection.status == "active" && not (List.isEmpty connection.verifiedDomains)
    in
    Card.view [ Card.title (Texts.enforceTitle locale), Card.id "sso-enforce-card" ]
        [ Layout.stack [ Layout.gap 3 ]
            (Text.secondary (Texts.enforceIntro locale)
                :: (if List.isEmpty connection.verifiedDomains then
                        [ Text.paragraph (Texts.noDomains locale) ]

                    else
                        Text.paragraph (Texts.domainsUsed locale connection.verifiedDomains) :: outsideList locale connection
                   )
                ++ (if connection.enforced then
                        button context manage [ Button.secondary, Button.id "sso-relax", Button.onClick (Ask Relax) ] (Texts.relax locale)

                    else
                        button context manage [ Button.primary, Button.id "sso-enforce", Button.disabled (not ready), Button.onClick (Ask Enforce) ] (Texts.enforce locale)
                   )
            )
        ]


{-| How many steps are done, which is the index of the one to do next.
-}
done : Connection -> Int
done connection =
    if connection.enforced then
        4

    else
        case connection.status of
            "active" ->
                3

            "tested" ->
                2

            "draft" ->
                1

            _ ->
                0


content : Context -> Model -> Connection -> List (Html Msg)
content context model connection =
    let
        locale =
            Settings.locale context.settings

        manage =
            Context.canInTenant context "sso.manage"

        notices =
            (if connection.enforced then
                [ Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings context.settings ] (Texts.enforcedNow locale) ]

             else
                []
            )
                ++ (if manage then
                        []

                    else
                        [ Alert.view [ Alert.tone Theme.Info, Alert.settings context.settings ] (Texts.notManaged locale) ]
                   )
    in
    if not connection.included then
        [ Alert.view
            [ Alert.tone Theme.Info
            , Alert.id "sso-not-included"
            , Alert.actions [ Button.view [ Button.secondary, Button.id "sso-plans", Button.href (Link.internal (Route.href Route.Plans)), Button.settings context.settings ] (Texts.seePlans locale) ]
            , Alert.settings context.settings
            ]
            (Texts.notIncluded locale)
        ]

    else
        notices
            ++ [ Stepper.view [ Stepper.current (done connection), Stepper.ariaLabel (Texts.title locale), Stepper.settings context.settings ]
                    (List.map Stepper.step (Texts.steps locale))
               , configureCard context model (manage && not connection.enforced) connection
               , testCard context model manage connection
               , activateCard context model manage connection
               , enforceCard context manage connection
               ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Texts.title locale, subtitle = Texts.intro locale, actions = [ Button.view [ Button.secondary, Button.href (Link.internal (Route.href (Route.TenantSecurity model.tenantId))), Button.settings context.settings ] (Texts.backToSecurity locale) ] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.connection (content context model))
    }
