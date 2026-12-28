module Page.Admin.UserDialogs exposing (Model, Msg, Result_(..), init, openChange, openLeave, openNew, overlays, update)

{-| The three dialogs of `Page.Admin.Users`: a new person, the role and the manager of one, and
leaving the company (rule R13): who still organises meetings for others hands them to the manager or
has them cancelled before the account is closed.
-}

import Api
import Api.Admin as Admin exposing (Plan)
import Api.People as People exposing (Person)
import Context exposing (Context)
import Copy.Admin as Copy
import Copy.People
import Copy.Settings
import Discard
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.People.Hours as Hours



-- THE FORMS


type alias NewFields =
    { name : Form.Field String, email : Form.Field String, title : Form.Field String, department : Form.Field (Maybe String), site : Form.Field (Maybe String), role : Form.Field (Maybe String), manager : Form.Field String }


newForm : Form.Form () NewFields Admin.NewPerson
newForm =
    let
        make name email title department site role manager =
            { name = name, email = email, title = Maybe.withDefault "" title, department = department, site = site, role = role, manager = Maybe.withDefault "" manager }
    in
    Spec.define "new-person" NewFields make
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.People.name |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Email" |> Spec.label Copy.People.email |> Spec.required |> Spec.serverKey "email")
        |> Spec.with (Spec.text "Job title" |> Spec.label Copy.People.jobTitle |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.string "Department" |> Spec.label Copy.People.department |> Spec.required |> Spec.serverKey "department")
        |> Spec.with (Spec.choice Ids.string "Site" |> Spec.label Copy.People.site |> Spec.required |> Spec.serverKey "site")
        |> Spec.with (Spec.choice Ids.string "Role" |> Spec.label Copy.People.role |> Spec.required |> Spec.initial (Just "employee") |> Spec.serverKey "role")
        |> Spec.with (Spec.text "Manager's email" |> Spec.label Copy.managerEmail |> Spec.serverKey "manager")
        |> Spec.build


type alias ChangeFields =
    { role : Form.Field (Maybe String), manager : Form.Field String }


changeForm : Form.Form () ChangeFields { role : String, manager : Maybe String }
changeForm =
    Spec.define "change-person" ChangeFields (\role manager -> { role = role, manager = manager })
        |> Spec.with (Spec.choice Ids.string "Role" |> Spec.label Copy.People.role |> Spec.required |> Spec.serverKey "role")
        |> Spec.with (Spec.text "Manager's email" |> Spec.label Copy.managerEmail |> Spec.serverKey "manager")
        |> Spec.build


fillChange : Person -> Form.State ()
fillChange person =
    let
        f =
            Form.fields changeForm
    in
    Form.init changeForm
        |> Form.set f.role (Just person.role)
        |> Form.set f.manager person.managerEmail
        |> Form.markClean


type alias LeaveFields =
    { how : Form.Field (Maybe String), note : Form.Field String }


{-| `asks` is whether there are meetings to decide about.
-}
leaveForm : Bool -> Form.Form () LeaveFields { meetings : String, note : String }
leaveForm asks =
    Spec.define "leave-person" LeaveFields (\how note -> { meetings = Maybe.withDefault "" how, note = Maybe.withDefault "" note })
        |> Spec.with
            (Spec.choice Ids.string "What happens to the meetings"
                |> Spec.label Copy.how
                |> Spec.serverKey "meetings"
                |> Spec.rule (\how -> not asks || how /= Nothing) Copy.chooseHow
            )
        |> Spec.with (Spec.text "Note to the guests" |> Spec.label Copy.note |> Spec.serverKey "note")
        |> Spec.build



-- MODEL


type Dialog
    = New
    | Change { person : Person, elsewhere : Bool }
    | Leave { person : Person, plan : Remote Plan }


type alias Model =
    { modal : Modal.State
    , dialog : Maybe Dialog
    , new : Form.State ()
    , change : Form.State ()
    , leave : Form.State ()
    , discard : Discard.Model
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = ModalMsg Modal.Msg
    | CloseAsked
    | DiscardMsg Discard.Msg
    | NewMsg Form.Msg
    | ChangeMsg Form.Msg
    | LeaveMsg Form.Msg
    | SaveNew
    | SaveChange
    | SaveLeave
    | SavedNew Submission.Ticket (KlarApi.Reply Person)
    | SavedChange Submission.Ticket (KlarApi.Reply Person)
    | SavedLeave Submission.Ticket (KlarApi.Reply Person)
    | ShowSaved
    | GotPlan (Result Problem Plan)
    | ReadPlan
    | Told


{-| What the page does afterwards: say the text and read the list again, or end the session.
-}
type Result_
    = Quiet
    | Done String
    | Lost


init : String -> Model
init seed =
    { modal = Modal.init "user-dialog"
    , dialog = Nothing
    , new = Form.init newForm
    , change = Form.init changeForm
    , leave = Form.init (leaveForm False)
    , discard = Discard.init "user-discard"
    , keys = KlarApi.keys (seed ++ "-users")
    , openings = KlarApi.keys (seed ++ "-users-dialog")
    }


opened : String -> Dialog -> Cmd Msg -> Model -> ( Model, Cmd Msg )
opened opener dialog more model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal

        ( openings, keys ) =
            KlarApi.newKeys model.openings
    in
    ( { model | modal = modal, openings = openings, keys = keys, dialog = Just dialog }, Cmd.batch [ Cmd.map ModalMsg cmd, more ] )


openNew : String -> Model -> ( Model, Cmd Msg )
openNew opener model =
    opened opener New Cmd.none { model | new = Form.init newForm }


openChange : String -> Person -> Model -> ( Model, Cmd Msg )
openChange opener person model =
    opened opener (Change { person = person, elsewhere = False }) Cmd.none { model | change = fillChange person }


openLeave : String -> Person -> Model -> ( Model, Cmd Msg )
openLeave opener person model =
    opened opener (Leave { person = person, plan = Remote.Loading }) (Admin.plan person.email GotPlan) { model | leave = Form.init (leaveForm False) }


{-| Was anything written in the dialog on screen?
-}
isChanged : Model -> Bool
isChanged model =
    case model.dialog of
        Just New ->
            Form.isDirty model.new

        Just (Change _) ->
            Form.isDirty model.change

        Just (Leave _) ->
            Form.isDirty model.leave

        Nothing ->
            False


asksOf : Remote Plan -> Bool
asksOf plan =
    Remote.toMaybe plan |> Maybe.map (\p -> p.meetings > 0) |> Maybe.withDefault False


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Result_ )
update ctx msg model =
    let
        l =
            Context.locale ctx

        quiet ( next, cmd ) =
            ( next, cmd, Quiet )
    in
    case ( msg, model.dialog ) of
        ( ModalMsg inner, _ ) ->
            Modal.update inner model.modal |> Tuple.mapBoth (\modal -> { model | modal = modal }) (Cmd.map ModalMsg) |> quiet

        ( CloseAsked, _ ) ->
            if isChanged model then
                Discard.ask model.modal model.discard |> Tuple.mapBoth (\s -> { model | discard = s }) (Cmd.map DiscardMsg) |> quiet

            else
                Modal.close model.modal |> Tuple.mapBoth (\s -> { model | modal = s }) (Cmd.map ModalMsg) |> quiet

        ( DiscardMsg inner, _ ) ->
            case Discard.update inner model.discard of
                ( discard, _, True ) ->
                    Modal.close model.modal |> Tuple.mapBoth (\s -> { model | modal = s, discard = discard }) (Cmd.map ModalMsg) |> quiet

                ( discard, cmd, False ) ->
                    ( { model | discard = discard }, Cmd.map DiscardMsg cmd ) |> quiet

        ( NewMsg inner, _ ) ->
            Form.update newForm inner model.new |> Tuple.mapBoth (\s -> { model | new = s }) (Cmd.map NewMsg) |> quiet

        ( ChangeMsg inner, _ ) ->
            Form.update changeForm inner model.change |> Tuple.mapBoth (\s -> { model | change = s }) (Cmd.map ChangeMsg) |> quiet

        ( LeaveMsg inner, Just (Leave leaving) ) ->
            Form.update (leaveForm (asksOf leaving.plan)) inner model.leave |> Tuple.mapBoth (\s -> { model | leave = s }) (Cmd.map LeaveMsg) |> quiet

        ( SaveNew, Just New ) ->
            let
                attempt =
                    Form.submit l newForm model.new
            in
            send SavedNew (attempt.request |> Maybe.map (\r -> ( r.ticket, Admin.create r.values ))) { model | new = attempt.state }
                |> alongside (Cmd.map NewMsg attempt.cmd)
                |> quiet

        ( SaveChange, Just (Change changing) ) ->
            let
                attempt =
                    Form.submit l changeForm model.change

                request values =
                    Admin.change changing.person [ ( "role", Encode.string values.role ), ( "manager", Encode.string (Maybe.withDefault "" values.manager) ) ]
            in
            send SavedChange (attempt.request |> Maybe.map (\r -> ( r.ticket, request r.values ))) { model | change = attempt.state }
                |> alongside (Cmd.map ChangeMsg attempt.cmd)
                |> quiet

        ( SaveLeave, Just (Leave leaving) ) ->
            case leaving.plan of
                Remote.Loaded plan ->
                    let
                        attempt =
                            Form.submit l (leaveForm (plan.meetings > 0)) model.leave
                    in
                    send SavedLeave (attempt.request |> Maybe.map (\r -> ( r.ticket, Admin.offboard plan.person r.values ))) { model | leave = attempt.state }
                        |> alongside (Cmd.map LeaveMsg attempt.cmd)
                        |> quiet

                _ ->
                    ( model, Cmd.none, Quiet )

        ( SavedNew ticket reply, _ ) ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (named False Copy.created l result) newForm model.new
            in
            settled (Copy.created l) result (Cmd.map NewMsg cmd) { model | new = state, keys = keys }

        ( SavedChange ticket reply, _ ) ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                elsewhere =
                    Hours.stored People.personDecoder result

                ( state, cmd ) =
                    Form.finish ticket (named (elsewhere /= Nothing) Copy.changed l result) changeForm model.change

                next =
                    { model | change = state, keys = keys }
            in
            case elsewhere of
                Just person ->
                    ( { next | dialog = Just (Change { person = person, elsewhere = True }) }
                    , Cmd.batch [ Cmd.map ChangeMsg cmd, Klar.focus "person-elsewhere" Told ]
                    , Quiet
                    )

                Nothing ->
                    settled (Copy.changed l) result (Cmd.map ChangeMsg cmd) next

        ( SavedLeave ticket reply, Just (Leave leaving) ) ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (named False Copy.deactivated l result) (leaveForm (asksOf leaving.plan)) model.leave

                conflict =
                    case result of
                        Err failure ->
                            Remote.kind failure == Remote.conflict

                        Ok _ ->
                            False

                ( next, resultCmd, out ) =
                    settled (Copy.deactivated l) result (Cmd.map LeaveMsg cmd) { model | leave = state, keys = keys }
            in
            if conflict then
                -- The person or their meetings changed: the numbers are read again.
                ( next, Cmd.batch [ resultCmd, Admin.plan leaving.person.email GotPlan ], out )

            else
                ( next, resultCmd, out )

        ( ShowSaved, Just (Change changing) ) ->
            ( { model | change = fillChange changing.person, dialog = Just (Change { changing | elsewhere = False }) }, Cmd.map ChangeMsg (Form.focus (Form.fields changeForm).role), Quiet )

        ( GotPlan result, Just (Leave leaving) ) ->
            ( { model | dialog = Just (Leave { leaving | plan = Remote.settle leaving.plan result }) }, Cmd.none, Quiet )

        ( ReadPlan, Just (Leave leaving) ) ->
            ( { model | dialog = Just (Leave { leaving | plan = Remote.refresh leaving.plan }) }, Admin.plan leaving.person.email GotPlan, Quiet )

        _ ->
            ( model, Cmd.none, Quiet )


named : Bool -> (Locale -> String -> String) -> Locale -> Result Problem Person -> Result Submission.Error String
named told text l =
    Result.map (.name >> text l) >> Result.mapError (Hours.refused told l)


alongside : Cmd Msg -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
alongside more ( model, cmd ) =
    ( model, Cmd.batch [ cmd, more ] )


send : (Submission.Ticket -> KlarApi.Reply Person -> Msg) -> Maybe ( Submission.Ticket, Api.Write Person ) -> Model -> ( Model, Cmd Msg )
send toMsg request model =
    case request of
        Just ( ticket, write ) ->
            Api.write write (toMsg ticket) model.keys |> Tuple.mapFirst (\keys -> { model | keys = keys })

        Nothing ->
            ( model, Cmd.none )


{-| A saved dialog closes; one that was refused stays with what was written.
-}
settled : (String -> String) -> Result Problem Person -> Cmd Msg -> Model -> ( Model, Cmd Msg, Result_ )
settled text result cmd model =
    case result of
        Ok person ->
            let
                ( modal, closing ) =
                    Modal.close model.modal
            in
            ( { model | modal = modal }, Cmd.batch [ cmd, Cmd.map ModalMsg closing ], Done (text person.name) )

        Err failure ->
            ( model
            , cmd
            , if KlarApi.sessionEnded failure then
                Lost

              else
                Quiet
            )



-- VIEW


{-| `departments` and `sites` are the choices of a new person.
-}
overlays : Context -> { departments : Remote (List String), sites : Remote (List { value : String, label : String }) } -> Model -> List (Overlay Msg)
overlays ctx choices model =
    let
        l =
            Context.locale ctx

        modal title body =
            [ Modal.view ModalMsg [ Modal.settings ctx.settings, Modal.onRequestClose CloseAsked ] model.modal title body
            , Discard.view ctx model.discard |> Overlay.map DiscardMsg
            ]
    in
    case model.dialog of
        Nothing ->
            []

        Just New ->
            modal (Copy.newPerson l) [ viewNew ctx l choices model.new ]

        Just (Change changing) ->
            modal (Copy.changeTitle l changing.person.name) [ viewChange ctx l changing.elsewhere model.change ]

        Just (Leave leaving) ->
            modal (Copy.deactivateTitle l leaving.person.name)
                (RemoteView.view [ RemoteView.onRetry ReadPlan, RemoteView.settings ctx.settings, RemoteView.id "leave-plan" ]
                    leaving.plan
                    (\plan -> [ viewLeave ctx l plan model.leave ])
                )


roleOptions : Locale -> List (Select.Option String)
roleOptions l =
    List.map (\role -> Select.option role.value role.label) (Copy.People.roles l)


buttons : Context -> msg -> Form.State () -> List (Html msg) -> Html msg
buttons ctx retry state list =
    FormLayout.actions (Submission.view [ FormLayout.onRetry retry, FormLayout.settings ctx.settings ] (Form.submission state) :: list)


viewNew : Context -> Locale -> { departments : Remote (List String), sites : Remote (List { value : String, label : String }) } -> Form.State () -> Html Msg
viewNew ctx l choices state =
    let
        f =
            Form.fields newForm

        v =
            Form.bind l NewMsg newForm state
    in
    FormLayout.view [ FormLayout.id "new-person-form", FormLayout.onSubmit SaveNew, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , Form.textInput v f.name []
        , Form.textInput v f.email [ TextInput.email, TextInput.hint (Copy.emailHelp l) ]
        , Form.textInput v f.title []
        , FormLayout.grid 2
            [ Form.select v f.department (Remote.map (List.map (\name -> Select.option name name)) choices.departments) []
            , Form.select v
                f.site
                (Remote.map (List.map (\site -> Select.option site.value site.label)) choices.sites)
                (if Remote.toMaybe choices.sites == Just [] then
                    [ Select.hint (Copy.Settings.noSitesHelpDialog l) ]

                 else
                    []
                )
            ]
        , Form.select v f.role (Remote.Loaded (roleOptions l)) []
        , Form.textInput v f.manager [ TextInput.email ]
        , buttons ctx SaveNew state [ Button.view [ Button.primary, Button.submit, Button.id "new-person-save", Button.settings ctx.settings ] (Copy.add l) ]
        ]


viewChange : Context -> Locale -> Bool -> Form.State () -> Html Msg
viewChange ctx l elsewhere state =
    let
        f =
            Form.fields changeForm

        v =
            Form.bind l ChangeMsg changeForm state
    in
    FormLayout.view [ FormLayout.id "change-person-form", FormLayout.onSubmit SaveChange, FormLayout.settings ctx.settings ]
        [ if elsewhere then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.id "person-elsewhere"
                , Alert.settings ctx.settings
                , Alert.actions [ Button.view [ Button.id "person-show-saved", Button.onClick ShowSaved, Button.settings ctx.settings ] (Copy.showSaved l) ]
                ]
                (Copy.changedElsewhere l)

          else
            Html.text ""
        , Form.summary v
        , Form.select v f.role (Remote.Loaded (roleOptions l)) []
        , Form.textInput v f.manager [ TextInput.email ]
        , buttons ctx SaveChange state [ Button.view [ Button.primary, Button.submit, Button.id "change-person-save", Button.settings ctx.settings ] (Copy.save l) ]
        ]


viewLeave : Context -> Locale -> Plan -> Form.State () -> Html Msg
viewLeave ctx l plan state =
    let
        asks =
            plan.meetings > 0

        f =
            Form.fields (leaveForm asks)

        v =
            Form.bind l LeaveMsg (leaveForm asks) state

        choices =
            (case plan.manager of
                Just manager ->
                    [ Select.option "transfer" (Copy.transfer l manager) |> Select.withDescription (Copy.transferHelp l) ]

                Nothing ->
                    []
            )
                ++ [ Select.option "cancel" (Copy.cancelMeetings l) |> Select.withDescription (Copy.cancelMeetingsHelp l) ]
    in
    FormLayout.view [ FormLayout.id "leave-person-form", FormLayout.onSubmit SaveLeave, FormLayout.settings ctx.settings ]
        ((if asks then
            [ Text.paragraph (Copy.held l plan.person.name plan)
            , Form.summary v
            , if plan.manager == Nothing then
                Text.paragraph (Copy.noManager l)

              else
                Html.text ""
            , Form.radio v f.how choices []
            , Form.textArea v f.note []
            ]

          else
            [ Text.paragraph (Copy.heldNone l plan.person.name), Form.summary v ]
         )
            ++ [ buttons ctx SaveLeave state [ Button.view [ Button.danger, Button.submit, Button.id "leave-person-save", Button.settings ctx.settings ] (Copy.deactivate l) ] ]
        )
