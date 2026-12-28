module Page.InviteMembers exposing (Model, Msg, enter, init, isDirty, update, view)

{-| Invite members: rows of email and role (`Spec.rows`), several addresses pasted into one email
field become rows, the server answers every row problem at once (`invitations.2.email`), and
after sending the page lists the new invitations with their links, which exist only now.
-}

import Api
import Api.Invitations as Invitations exposing (Created, Offer)
import Context exposing (Context, Out(..))
import Copy
import Copy.Invitations as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.CopyField as CopyField
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Validate as Validate
import Ports
import Route
import Transport
import Ui


type alias RowFields =
    { email : Form.Field String
    , role : Form.Field (Maybe Int)
    }


type alias RowValues =
    { email : String
    , role : Int
    }


type alias Fields =
    { invitations : Form.Field (Form.Rows RowFields) }


type alias Values =
    { invitations : List RowValues }


{-| The system role Member, which every new row starts with (the five system roles have the
ids 1 to 5).
-}
memberRole : Int
memberRole =
    5


rowForm : Locale -> Form.Form () RowFields RowValues
rowForm locale =
    Spec.define "invitation" RowFields RowValues
        |> Spec.with (Spec.text (Texts.emailLabel locale) |> Spec.required |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.choice Ids.int (Texts.roleLabel locale) |> Spec.required |> Spec.initial (Just memberRole) |> Spec.serverKey "roleId")
        |> Spec.build


inviteForm : Locale -> Form.Form () Fields Values
inviteForm locale =
    Spec.define "invite" Fields Values
        |> Spec.with
            (Spec.rows { label = Texts.rowGroup locale, item = Texts.rowItem } (rowForm locale)
                |> Spec.atLeast 1
                |> Spec.atMost 50
                |> Spec.serverKey "invitations"
            )
        |> Spec.build


fieldsOf : Locale -> Fields
fieldsOf locale =
    Form.fields (inviteForm locale)


type alias Model =
    { tenantId : Int
    , form : Form.State ()
    , offer : Remote Offer
    , created : Maybe Created
    , links : Dict Int CopyField.State
    , keys : KlarApi.Keys
    }


type Msg
    = GotOffer Int (Result Remote.Problem Offer)
    | FormMsg Form.Msg
    | Send
    | Sent Submission.Ticket (KlarApi.Reply Created)
    | LinkMsg Int CopyField.Msg
    | Ignored


init : Model
init =
    { tenantId = 0
    , form = Form.init (inviteForm Klar.Locale.default)
    , offer = Remote.NotAsked
    , created = Nothing
    , links = Dict.empty
    , keys = KlarApi.keys ""
    }


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/invitations"


{-| Every visit starts with an empty form and asks again what the plan offers.
-}
enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        locale =
            Settings.locale context.settings

        keys =
            if model.tenantId == tenantId then
                model.keys

            else
                KlarApi.keys ""
    in
    ( { init | tenantId = tenantId, keys = keys, form = Form.init (inviteForm locale), offer = Remote.refresh Remote.NotAsked }
    , Transport.send locale (KlarApi.get (path tenantId ++ "/options") Invitations.offerDecoder) (GotOffer tenantId)
    , []
    )


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| Several addresses typed or pasted into one field (separated by commas, semicolons, spaces or
line breaks) become one row each, with the role of the row they came from.
-}
splitRows : Locale -> Form.State () -> Form.State ()
splitRows locale state =
    let
        f =
            fieldsOf locale

        parts text =
            String.split "," text
                |> List.concatMap (String.split ";")
                |> List.concatMap String.words
                |> List.filter (\piece -> piece /= "")

        expanded =
            Form.rowFields f.invitations state
                |> List.concatMap
                    (\row ->
                        let
                            pieces =
                                parts (Form.get row.email state)
                        in
                        if List.length pieces > 1 then
                            List.map (\piece -> ( piece, Form.get row.role state )) pieces

                        else
                            [ ( Form.get row.email state, Form.get row.role state ) ]
                    )
    in
    if List.length expanded > List.length (Form.rowFields f.invitations state) then
        Form.fillRows f.invitations
            (\( email, role ) row -> Form.set row.email email >> Form.set row.role role)
            expanded
            state

    else
        state


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        form =
            inviteForm locale
    in
    case msg of
        GotOffer tenantId result ->
            if tenantId /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | offer = Remote.settle model.offer (Err failure) }, Cmd.none, [] )

                    Ok offer ->
                        ( { model | offer = Remote.settle model.offer (Ok offer) }, Cmd.none, [] )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = splitRows locale next }, Cmd.map FormMsg cmd, [] )

        Send ->
            let
                attempt =
                    Form.submit locale form model.form
            in
            case attempt.request of
                Just r ->
                    let
                        ( keys, request ) =
                            Context.write context
                                { method = "POST"
                                , url = path model.tenantId
                                , body = Just (Invitations.createBody (List.map (\row -> { email = row.email, roleId = row.role }) r.values.invitations))
                                }
                                Invitations.createdDecoder
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Transport.send locale request (Sent r.ticket)
                        ]
                    , []
                    )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Sent ticket reply ->
            let
                ( keys, answer ) =
                    KlarApi.settle reply model.keys

                result =
                    Api.secretLost (Texts.linksLost locale) answer

                ( next, cmd ) =
                    Form.finish ticket (Result.map (\created -> Texts.invitedOk locale (List.length created.items)) result |> Result.mapError Api.toSubmission) form model.form

                settled =
                    { model | form = next, keys = keys }
            in
            case result of
                Err failure ->
                    ( settled
                    , Cmd.map FormMsg cmd
                    , if KlarApi.sessionEnded failure then
                        [ SessionEnded ]

                      else
                        []
                    )

                Ok created ->
                    ( { settled | form = Form.markClean next, created = Just created }
                    , Cmd.map FormMsg cmd
                    , [ Notify Theme.Success (Texts.invitedOk locale (List.length created.items)) ]
                    )

        LinkMsg id inner ->
            let
                ( field, cmd ) =
                    CopyField.update Ports.copyToClipboard inner (linkField model id)
            in
            ( { model | links = Dict.insert id field model.links }, Cmd.map (LinkMsg id) cmd, [] )

        Ignored ->
            ( model, Cmd.none, [] )


{-| The copy field of one new invitation's link.
-}
linkField : Model -> Int -> CopyField.State
linkField model id =
    Dict.get id model.links |> Maybe.withDefault (CopyField.init ("invite-link-" ++ String.fromInt id))


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader
            { title = Copy.inviteMembers locale
            , subtitle = Texts.inviteIntro locale
            , actions = [ backButton context model.tenantId ]
            }
    , body =
        case model.created of
            Just created ->
                createdView context model created

            Nothing ->
                formView context model
    }


backButton : Context -> Int -> Html msg
backButton context tenantId =
    Button.view
        [ Button.secondary
        , Button.id "invite-back"
        , Button.href (Link.internal (Route.href (Route.TenantInvitations tenantId)))
        , Button.settings context.settings
        ]
        (Texts.back (Settings.locale context.settings))


seatLine : Context -> Offer -> String
seatLine context offer =
    let
        locale =
            Settings.locale context.settings

        price =
            Money.currency offer.currency
                |> Maybe.andThen (\c -> Money.fromMinor c offer.seatMinor)
                |> Maybe.map (Money.toString locale)
                |> Maybe.withDefault ""
    in
    if offer.seatsLeft >= 0 then
        Texts.seatsLeft locale offer.seatsLeft price

    else
        Texts.seatsOver locale offer.seatsLeft price


formView : Context -> Model -> Html Msg
formView context model =
    let
        locale =
            Settings.locale context.settings

        f =
            fieldsOf locale

        v =
            Form.bind locale FormMsg (inviteForm locale) model.form

        roleOptions =
            case Remote.toMaybe model.offer of
                Just offer ->
                    Remote.Loaded (List.map (\r -> Select.option r.id (Copy.tenantRoleName locale r.name)) offer.roles)

                Nothing ->
                    model.offer |> Remote.map (\_ -> [])

        row position fieldsOfRow =
            Layout.row [ Layout.gap 2, Layout.alignEnd ]
                [ -- the fields are lined up at the top, so an error under one leaves the other where it is
                  Layout.row [ Layout.gap 2, Layout.alignStart, Layout.grow ]
                    [ Layout.stack [ Layout.grow ] [ Form.textInput v fieldsOfRow.email [] ]
                    , Form.select v fieldsOfRow.role roleOptions []
                    ]
                , Form.removeRow v f.invitations position []
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        [ case Remote.toMaybe model.offer of
            Just offer ->
                Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.id "invite-seats", Alert.settings context.settings ] (seatLine context offer)

            Nothing ->
                Html.text ""
        , FormLayout.view [ FormLayout.id "invite-form", FormLayout.onSubmit Send, FormLayout.settings context.settings ]
            [ FormLayout.requiredNote [ FormLayout.settings context.settings ]
            , Form.summary v
            , Layout.stack [ Layout.gap 3 ] (List.indexedMap row (Form.rowFields f.invitations model.form))
            , Form.addRow v f.invitations [] (Texts.addRow locale)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Send, FormLayout.settings context.settings ] (Form.submission model.form)
                , Button.view [ Button.primary, Button.submit, Button.id "invite-send", Button.settings context.settings ] (Texts.inviteSend locale)
                ]
            ]
        ]


createdView : Context -> Model -> Created -> Html Msg
createdView context model created =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ Alert.view [ Alert.tone Theme.Success, Alert.title (Texts.createdTitle locale), Alert.id "invite-created", Alert.settings context.settings ] (Texts.createdIntro locale)
        , Layout.stack [ Layout.gap 3 ]
            (List.map
                (\invitation ->
                    Layout.stack [ Layout.gap 1 ]
                        [ Text.strong invitation.email
                        , CopyField.view (LinkMsg invitation.id)
                            [ CopyField.label (Texts.copyLinkTitle locale invitation.email), CopyField.labelHidden, CopyField.settings context.settings ]
                            (context.origin ++ Maybe.withDefault "" invitation.acceptLink)
                            (linkField model invitation.id)
                        ]
                )
                created.items
            )
        , Text.caption (Texts.copyLinkHint locale)
        ]
