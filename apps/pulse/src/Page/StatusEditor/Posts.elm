module Page.StatusEditor.Posts exposing (Event(..), Model, Msg, init, isOpen, shown, update, view, viewDialog)

{-| The posts of the status page editor (screen 25): the open and planned ones, a new post for an incident or a
maintenance, and an update to one. A post is published at once; it is not part of the draft of the page.
-}

import Api.Status as Status exposing (Page, Post)
import Context exposing (Context)
import Copy.Incidents as Incidents
import Copy.Status as Names
import Copy.StatusEditor as Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DateTimePicker as DateTimePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Validate as Validate
import Page.PublicStatus as PublicStatus
import Route
import Time
import Ui.Signals as Signals



-- A NEW POST


type alias NewFields =
    { kind : Form.Field (Maybe String)
    , title : Form.Field String
    , components : Form.Field (List Int)
    , state : Form.Field (Maybe String)
    , impact : Form.Field (Maybe String)
    , startsAt : Form.Field (Maybe DateTimePicker.DateTime)
    , endsAt : Form.Field (Maybe DateTimePicker.DateTime)
    , body : Form.Field String
    }


type alias NewValues =
    { kind : String
    , title : String
    , components : List Int
    , state : Maybe String
    , impact : Maybe String
    , startsAt : Maybe DateTimePicker.DateTime
    , endsAt : Maybe DateTimePicker.DateTime
    , body : String
    }


newForm : Form.Form () NewFields NewValues
newForm =
    Spec.define "status-post" NewFields NewValues
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.label Copy.kindLabel |> Spec.required |> Spec.initial (Just "incident") |> Spec.serverKey "kind")
        |> Spec.with (Spec.text "Title" |> Spec.label Copy.titleLabel |> Spec.required |> Spec.rules [ Validate.minLength 3, Validate.maxLength 140 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choices Ids.int "Components" |> Spec.label Copy.componentsLabel |> Spec.atLeast 1 |> Spec.serverKey "componentIds")
        |> Spec.with (Spec.choice Ids.string "Status" |> Spec.label Names.stateLabel |> Spec.initial (Just "investigating") |> Spec.serverKey "state")
        |> Spec.with (Spec.choice Ids.string "Impact" |> Spec.label Names.impactLabel |> Spec.initial (Just "degraded") |> Spec.serverKey "impact")
        |> Spec.with (Spec.dateTime "Starts" |> Spec.label Copy.startsLabel |> Spec.serverKey "startsAt")
        |> Spec.with (Spec.dateTime "Ends" |> Spec.label Copy.endsLabel |> Spec.serverKey "endsAt")
        |> Spec.with (Spec.text "Text" |> Spec.label Copy.bodyLabel |> Spec.required |> Spec.rules [ Validate.maxLength 2000 ] |> Spec.serverKey "body")
        |> Spec.shownWhen isIncident .state
        |> Spec.requiredWhen isIncident .state
        |> Spec.shownWhen isIncident .impact
        |> Spec.requiredWhen isIncident .impact
        |> Spec.shownWhen isMaintenance .startsAt
        |> Spec.requiredWhen isMaintenance .startsAt
        |> Spec.shownWhen isMaintenance .endsAt
        |> Spec.requiredWhen isMaintenance .endsAt
        |> Spec.build


isMaintenance : NewFields -> Form.State () -> Bool
isMaintenance handles state =
    Form.get handles.kind state == Just "maintenance"


isIncident : NewFields -> Form.State () -> Bool
isIncident handles state =
    not (isMaintenance handles state)


new : NewFields
new =
    Form.fields newForm



-- AN UPDATE


type alias UpdateFields =
    { state : Form.Field (Maybe String), impact : Form.Field (Maybe String), body : Form.Field String }


type alias UpdateValues =
    { state : String, impact : Maybe String, body : String }


updateForm : Form.Form () UpdateFields UpdateValues
updateForm =
    Spec.define "status-update" UpdateFields UpdateValues
        |> Spec.with (Spec.choice Ids.string "Status" |> Spec.label Names.stateLabel |> Spec.required |> Spec.serverKey "state")
        |> Spec.with (Spec.choice Ids.string "Impact" |> Spec.label Names.impactLabel |> Spec.serverKey "impact")
        |> Spec.with (Spec.text "Text" |> Spec.label Copy.bodyLabel |> Spec.required |> Spec.rules [ Validate.maxLength 2000 ] |> Spec.serverKey "body")
        |> Spec.build


change : UpdateFields
change =
    Form.fields updateForm



-- MODEL


type alias Model =
    { dialog : Modal.State
    , target : Maybe Post
    , new : Form.State ()
    , change : Form.State ()
    , keys : KlarApi.Keys
    }


type Msg
    = DialogMsg Modal.Msg
    | NewMsg Form.Msg
    | ChangeMsg Form.Msg
    | OpenNew
    | OpenUpdate Post
    | Close
    | Publish
    | Published Submission.Ticket (KlarApi.Reply Post)


type Event
    = NoEvent
    | Posted
    | SessionOver


init : String -> Model
init seed =
    { dialog = Modal.init "status-post-dialog", target = Nothing, new = Form.init newForm, change = Form.init updateForm, keys = KlarApi.keys (seed ++ "-posts") }


isOpen : Model -> Bool
isOpen model =
    Modal.isOpen model.dialog


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Event )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        DialogMsg inner ->
            Modal.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEvent ))

        NewMsg inner ->
            Form.update newForm inner model.new |> (\( state, cmd ) -> ( { model | new = state }, Cmd.map NewMsg cmd, NoEvent ))

        ChangeMsg inner ->
            Form.update updateForm inner model.change |> (\( state, cmd ) -> ( { model | change = state }, Cmd.map ChangeMsg cmd, NoEvent ))

        OpenNew ->
            let
                hour count =
                    Time.millisToPosix (Time.posixToMillis (Signals.nowOf ctx.settings) + count * 3600000)
                        |> DateTimePicker.fromPosix (Settings.zone ctx.settings)
                        |> Just
            in
            open ctx
                "new-status-post"
                { model
                    | target = Nothing
                    , new = Form.init newForm |> Form.set new.startsAt (hour 24) |> Form.set new.endsAt (hour 26) |> Form.markClean
                }

        OpenUpdate post ->
            open ctx
                (updateId post)
                { model
                    | target = Just post
                    , change =
                        Form.init updateForm
                            |> Form.set change.state (Just post.state)
                            |> Form.set change.impact
                                (if post.kind == "maintenance" then
                                    Nothing

                                 else
                                    Just post.impact
                                )
                            |> Form.markClean
                }

        Close ->
            Modal.close model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEvent ))

        Publish ->
            case model.target of
                Nothing ->
                    let
                        attempt =
                            Form.submit l newForm model.new

                        send request =
                            Status.createPost l (toPost ctx request.values) (Published request.ticket)

                        ( keys, cmd ) =
                            attempt.request |> Maybe.map (\request -> send request model.keys) |> Maybe.withDefault ( model.keys, Cmd.none )
                    in
                    ( { model | new = attempt.state, keys = keys }, Cmd.batch [ Cmd.map NewMsg attempt.cmd, cmd ], NoEvent )

                Just post ->
                    let
                        attempt =
                            Form.submit l updateForm model.change

                        send request =
                            Status.addUpdate l post.id { state = request.values.state, impact = request.values.impact, body = request.values.body } (Published request.ticket)

                        ( keys, cmd ) =
                            attempt.request |> Maybe.map (\request -> send request model.keys) |> Maybe.withDefault ( model.keys, Cmd.none )
                    in
                    ( { model | change = attempt.state, keys = keys }, Cmd.batch [ Cmd.map ChangeMsg attempt.cmd, cmd ], NoEvent )

        Published ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                answer =
                    Result.map (always (Copy.published l)) result |> Result.mapError KlarApi.submissionError

                ( finished, cmd ) =
                    if model.target == Nothing then
                        Form.finish ticket answer newForm model.new |> (\( state, c ) -> ( { model | new = state, keys = keys }, Cmd.map NewMsg c ))

                    else
                        Form.finish ticket answer updateForm model.change |> (\( state, c ) -> ( { model | change = state, keys = keys }, Cmd.map ChangeMsg c ))
            in
            case result of
                Ok _ ->
                    Modal.close finished.dialog |> (\( dialog, more ) -> ( { finished | dialog = dialog }, Cmd.batch [ cmd, Cmd.map DialogMsg more ], Posted ))

                Err failure ->
                    ( finished
                    , cmd
                    , if KlarApi.sessionEnded failure then
                        SessionOver

                      else
                        NoEvent
                    )


open : Context -> String -> Model -> ( Model, Cmd Msg, Event )
open ctx opener model =
    Modal.open opener model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog, keys = KlarApi.keys (ctx.keySeed ++ "-posts") }, Cmd.map DialogMsg cmd, NoEvent ))


toPost : Context -> NewValues -> Status.NewPost
toPost ctx v =
    let
        zone =
            Settings.zone ctx.settings
    in
    { kind = v.kind
    , title = v.title
    , components = v.components
    , state = v.state
    , impact = v.impact
    , startsAt = Maybe.map (DateTimePicker.toPosix zone) v.startsAt
    , endsAt = Maybe.map (DateTimePicker.toPosix zone) v.endsAt
    , body = v.body
    }


updateId : Post -> String
updateId post =
    "update-post-" ++ String.fromInt post.id



-- VIEW


{-| The posts on the page now and those that are planned.
-}
shown : Page -> List Post
shown page =
    page.active ++ page.scheduled


view : Context -> Page -> Html Msg
view ctx page =
    let
        l =
            Settings.locale ctx.settings

        posts =
            shown page
    in
    Card.view
        [ Card.title (Copy.postsHeading l)
        , Card.headingLevel 2
        , Card.id "status-posts"
        , Card.actions [ Button.view [ Button.icon Icon.plus, Button.id "new-status-post", Button.onClick OpenNew, Button.settings ctx.settings ] (Copy.newPost l) ]
        ]
        (if List.isEmpty posts then
            [ Text.muted (Copy.noPosts l) ]

         else
            [ Layout.stack [ Layout.gap 4 ] (List.map (postView ctx) posts) ]
        )


postView : Context -> Post -> Html Msg
postView ctx post =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.row [ Layout.gap 3, Layout.wrap, Layout.justifyBetween, Layout.alignCenter ]
        [ Layout.stack [ Layout.gap 1 ]
            [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
                [ Html.strong [] [ Html.text post.title ]
                , Badge.view [ Badge.tone (PublicStatus.tone post.state), Badge.settings ctx.settings ] (Names.stateName l post.state)
                , case post.incident of
                    Just number ->
                        Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Incident number))) (Incidents.label number)

                    Nothing ->
                        Html.text ""
                ]
            , Text.caption (String.join " · " (String.join ", " post.components :: times ctx l post))
            ]
        , Button.view [ Button.small, Button.id (updateId post), Button.onClick (OpenUpdate post), Button.settings ctx.settings ] (Copy.addUpdate l)
        ]


times : Context -> Locale -> Post -> List String
times ctx l post =
    let
        text =
            Settings.dateTime ctx.settings
    in
    case ( post.kind, post.endsAt ) of
        ( "maintenance", Just ends ) ->
            [ text post.startsAt ++ " – " ++ text ends ]

        _ ->
            List.head post.updates |> Maybe.map (\u -> [ Copy.lastUpdate l (text u.at) ]) |> Maybe.withDefault []


viewDialog : Context -> Maybe Page -> Model -> Overlay Msg
viewDialog ctx page model =
    let
        l =
            Settings.locale ctx.settings
    in
    Modal.view DialogMsg
        [ Modal.large, Modal.onRequestClose Close, Modal.settings ctx.settings ]
        model.dialog
        (Maybe.map (.title >> Copy.updateTitle l) model.target |> Maybe.withDefault (Copy.newPost l))
        (case model.target of
            Nothing ->
                [ newView ctx page model.new ]

            Just post ->
                [ changeView ctx post model.change ]
        )


newView : Context -> Maybe Page -> Form.State () -> Html Msg
newView ctx page state =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l NewMsg newForm state

        components =
            Maybe.map .components page |> Maybe.withDefault [] |> List.map (\c -> Select.option c.id c.name)
    in
    form ctx
        (Form.submission state)
        [ Form.summary v
        , Form.segmented v new.kind (List.map (\k -> Select.option k (Copy.kindName l k)) [ "incident", "maintenance" ]) []
        , FormLayout.grid 2
            [ FormLayout.fullRow (Form.textInput v new.title [])
            , FormLayout.fullRow (Form.multiSelect v new.components (Remote.Loaded components) [])
            , Form.select v new.state (Remote.Loaded (states l "incident")) []
            , Form.select v new.impact (Remote.Loaded (impacts l)) []
            , Form.dateTimePicker v new.startsAt [ DateTimePicker.settings ctx.settings ]
            , Form.dateTimePicker v new.endsAt [ DateTimePicker.settings ctx.settings ]
            , FormLayout.fullRow (Form.textArea v new.body [ TextArea.rows 4 ])
            ]
        ]


changeView : Context -> Post -> Form.State () -> Html Msg
changeView ctx post state =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l ChangeMsg updateForm state
    in
    form ctx
        (Form.submission state)
        [ Form.summary v
        , FormLayout.grid 2
            (Form.select v change.state (Remote.Loaded (states l post.kind)) []
                :: (if post.kind == "maintenance" then
                        []

                    else
                        [ Form.select v change.impact (Remote.Loaded (impacts l)) [] ]
                   )
                ++ [ FormLayout.fullRow (Form.textArea v change.body [ TextArea.rows 4 ]) ]
            )
        ]


form : Context -> Submission.State -> List (Html Msg) -> Html Msg
form ctx submission content =
    let
        l =
            Settings.locale ctx.settings

        saving =
            Submission.status submission == FormLayout.Submitting
    in
    FormLayout.view [ FormLayout.id "status-post-form", FormLayout.onSubmit Publish, FormLayout.saving saving ]
        (content
            ++ [ FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Publish, FormLayout.settings ctx.settings ] submission
                    , Layout.spacer
                    , Button.view [ Button.onClick Close, Button.settings ctx.settings ] (Copy.cancel l)
                    , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "status-post-publish", Button.settings ctx.settings ] (Copy.publish l)
                    ]
               ]
        )


states : Locale -> String -> List (Select.Option String)
states l kind =
    List.map (\s -> Select.option s (Names.stateName l s))
        (if kind == "maintenance" then
            [ "scheduled", "in_progress", "completed" ]

         else
            [ "investigating", "identified", "monitoring", "resolved" ]
        )


impacts : Locale -> List (Select.Option String)
impacts l =
    List.map (\i -> Select.option i (Names.impactName l i)) [ "none", "degraded", "partial", "major" ]
