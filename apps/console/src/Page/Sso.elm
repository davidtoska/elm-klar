module Page.Sso exposing (Model, Msg, discard, enter, init, isDirty, overlays, update, view)

{-| Single sign-on (screen 47, E7): one connection per organisation in four steps, each a card
under a `Stepper`: configure, test, activate, require. The server owns the state; the page asks
for a step and shows what comes back. When someone else changed the connection while the form is written in,
`Conflict` sets the two beside each other.
-}

import Api
import Api.Sso as Sso exposing (Connection)
import Conflict
import Context exposing (Context, Out(..))
import Copy.Sso as Texts
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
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
import Page.Sso.Draft as Draft
import Page.Sso.Parts as Parts
import Route
import Transport
import Ui


{-| The step a dialog asks about.
-}
type Question
    = Deactivate
    | Enforce
    | Relax


{-| `base` is the connection the form is written against, and the version a save carries.
-}
type alias Model =
    { tenantId : Int
    , connection : Remote Connection
    , base : Maybe Connection
    , form : Form.State ()
    , conflict : Conflict.State Connection
    , dialog : ConfirmDialog.State
    , asked : Maybe Question
    , busy : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Got Int (Result Remote.Problem Connection)
    | Retry
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Connection)
    | ConflictMsg Conflict.Msg
    | Test
    | Activate
    | Stepped (KlarApi.Reply Connection)
    | Ask Question
    | DialogMsg ConfirmDialog.Msg
    | Cancel
    | Confirm Question
    | Answered Question (KlarApi.Reply Connection)


init : Model
init =
    { tenantId = 0
    , connection = Remote.NotAsked
    , base = Nothing
    , form = Form.init (Draft.connectionForm Klar.Locale.default)
    , conflict = Conflict.init "sso-conflict"
    , dialog = ConfirmDialog.init "sso-dialog"
    , asked = Nothing
    , busy = False
    , keys = KlarApi.keys ""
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
    Transport.send (Settings.locale context.settings) (KlarApi.get (path model "") Sso.connectionDecoder) (Got model.tenantId)


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    let
        base =
            if model.tenantId == id then
                model

            else
                { init | tenantId = id, keys = KlarApi.keys "" }

        next =
            { base | connection = Remote.refresh base.connection }
    in
    ( next, fetch context next, [] )


{-| Take what the server holds. A form that is written in stays; when someone else changed what it shows, the two
are set side by side, and until the person has chosen a save carries the old version, which the server refuses.
-}
hold : Context -> String -> Connection -> Model -> Model
hold context message connection model =
    let
        locale =
            Settings.locale context.settings

        held =
            { model | connection = Remote.Loaded connection }
    in
    case ( isDirty model, model.base ) of
        ( True, Just before ) ->
            if Conflict.nothingNew (Draft.subject locale) before connection then
                { held | base = Just connection, conflict = Conflict.close model.conflict }

            else
                { held | conflict = Conflict.open before connection message model.conflict }

        _ ->
            { held | base = Just connection, form = Draft.load locale connection (Draft.ofConnection connection), conflict = Conflict.close model.conflict }


{-| The focus after an answer: the comparison when it has just opened, or the button that stands where the pressed one was.
-}
focusAfter : Model -> Model -> String -> List Out
focusAfter before after id =
    if Conflict.isOpen after.conflict && not (Conflict.isOpen before.conflict) && not (Maybe.map .enforced (Remote.toMaybe after.connection) |> Maybe.withDefault False) then
        [ FocusOn "sso-conflict" ]

    else if id == "" then
        []

    else
        [ FocusOn id ]


{-| Someone else saved first. The form is asked about only when both changed something it shows.
-}
changedFirst : Context -> Remote.Problem -> Connection -> Model -> ( Model, Cmd Msg, List Out )
changedFirst context failure latest model =
    let
        locale =
            Settings.locale context.settings

        next =
            hold context
                (Api.message locale failure)
                latest
                { model | form = Maybe.map (\base -> Draft.load locale base (Draft.written locale model.form)) model.base |> Maybe.withDefault model.form }
    in
    if latest.enforced then
        -- the form gives way while single sign-on is required
        ( next, Cmd.none, [ Notify Theme.Warning (Texts.enforcedNow locale), FocusOn "sso-relax" ] )

    else if Conflict.isOpen next.conflict then
        ( next, Cmd.none, [ FocusOn "sso-conflict" ] )

    else if isDirty next then
        update context Save next

    else
        ( next, Cmd.none, [ Notify Theme.Info (Texts.changedMeanwhile locale) ] )


failed : Locale -> Remote.Problem -> List Out
failed locale failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger (Api.message locale failure) ]


{-| Each step sets a state (active or not, required or not) or asks for a test now, so each press is a new one.
-}
post : Context -> Model -> String -> List ( String, Encode.Value ) -> (KlarApi.Reply Connection -> Msg) -> ( Model, Cmd Msg )
post context model tail body toMsg =
    let
        ( keys, request ) =
            Context.writeAnew context { method = "POST", url = path model tail, body = Just (Encode.object body) } Sso.connectionDecoder model.keys
    in
    ( { model | keys = keys }, Transport.send (Settings.locale context.settings) request toMsg )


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
            Draft.connectionForm locale
    in
    case msg of
        Got id result ->
            if id /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok connection ->
                        let
                            next =
                                hold context (Texts.compareAndChoose locale) connection model
                        in
                        ( next, Cmd.none, focusAfter model next "" )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | connection = Remote.settle model.connection (Err failure) }, Cmd.none, [] )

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
            case ( attempt.request, model.base ) of
                ( Just r, Just base ) ->
                    let
                        ( keys, request ) =
                            Context.write context
                                { method = "PUT"
                                , url = path model ""
                                , body =
                                    Just
                                        (Encode.object
                                            [ ( "entityId", Encode.string r.values.entityId )
                                            , ( "ssoUrl", Encode.string r.values.ssoUrl )
                                            , ( "certificatePem", Encode.string r.values.certificate )
                                            , ( "version", Encode.int base.version )
                                            ]
                                        )
                                }
                                Sso.connectionDecoder
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Transport.send locale request (Saved r.ticket)
                        ]
                    , []
                    )

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( next, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Texts.saved locale) result |> Result.mapError Api.toSubmission) form model.form

                settled =
                    { model | form = next, keys = keys }
            in
            case result of
                Ok connection ->
                    ( hold context "" connection { settled | form = Form.markClean next }
                    , Cmd.map FormMsg cmd
                    , [ Notify Theme.Success (Texts.saved locale) ]
                    )

                Err failure ->
                    case Api.changedMeanwhile Sso.connectionDecoder failure of
                        Just latest ->
                            changedFirst context failure latest settled

                        Nothing ->
                            ( settled
                            , Cmd.map FormMsg cmd
                            , if KlarApi.sessionEnded failure then
                                [ SessionEnded ]

                              else
                                []
                            )

        ConflictMsg inner ->
            case Conflict.update (Draft.subject locale) (Draft.written locale model.form) inner model.conflict of
                ( conflict, cmd, Just ( latest, values ) ) ->
                    ( { model | conflict = conflict, base = Just latest, form = Draft.load locale latest values }, Cmd.map ConflictMsg cmd, [ FocusOn "sso-save" ] )

                ( conflict, cmd, Nothing ) ->
                    ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [] )

        Test ->
            step context model "/test" []

        Activate ->
            step context model "/activate" [ ( "active", Encode.bool True ) ]

        Stepped reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok connection ->
                    let
                        next =
                            hold context (Texts.compareAndChoose locale) connection settled

                        before =
                            Remote.toMaybe model.connection |> Maybe.map .status
                    in
                    ( next
                    , Cmd.none
                    , focusAfter model
                        next
                        (if connection.status == "active" && before /= Just "active" then
                            -- the pressed button gives way to the one that turns it off
                            "sso-deactivate"

                         else
                            ""
                        )
                    )

                Err failure ->
                    ( settled, fetch context settled, failed locale failure )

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

        Answered question reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok connection ->
                    let
                        -- the opener is gone with the step it stood for, so the focus goes to the button in its place
                        ( closed, _, _ ) =
                            closeDialog (hold context (Texts.compareAndChoose locale) connection settled)

                        ( text, button_ ) =
                            case question of
                                Deactivate ->
                                    ( Texts.deactivated locale, "sso-activate" )

                                Enforce ->
                                    ( Texts.enforced locale, "sso-relax" )

                                Relax ->
                                    ( Texts.relaxed locale, "sso-enforce" )
                    in
                    ( closed, Cmd.none, Notify Theme.Success text :: focusAfter model closed button_ )

                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed failure settled.dialog }
                    , Cmd.none
                    , if KlarApi.sessionEnded failure then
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
                              , ConfirmDialog.body (Parts.outsideList locale connection)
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


configureCard : Context -> Model -> Bool -> Connection -> Html Msg
configureCard context model editable connection =
    let
        locale =
            Settings.locale context.settings

        f =
            Form.fields (Draft.connectionForm locale)

        v =
            Form.bind locale FormMsg (Draft.connectionForm locale) model.form
    in
    Card.view [ Card.title (Texts.configureTitle locale), Card.id "sso-configure" ]
        [ Layout.stack [ Layout.gap 4 ]
            (Parts.facts context editable connection
                ++ (if editable then
                        Conflict.view context.settings ConflictMsg (Draft.subject locale) (Draft.written locale model.form) model.conflict
                            ++ [ FormLayout.view [ FormLayout.id "sso-form", FormLayout.onSubmit Save, FormLayout.settings context.settings ]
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
                        Text.paragraph (Texts.domainsUsed locale connection.verifiedDomains) :: Parts.outsideList locale connection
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
