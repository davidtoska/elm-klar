module Page.PostmortemForm exposing (Model, Msg, Values, fill, form, init, isDirty, update, view)

{-| Screen 20: the editor of a draft (`/postmortems/:id/edit`). The document in a Markdown editor beside its
preview, with a tool that inserts the incident's timeline; the root cause; and the action items as rows. A
save sends the version it was loaded at, and a 409 offers the other version.
-}

import Api
import Api.Postmortems as Postmortems exposing (Detail)
import Context exposing (Context, Out(..))
import Copy.Incidents as Incidents
import Copy.Postmortems as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Teams



-- THE DECLARATION


{-| One action item. `key` is the id of an item the server has; the row shows no control for it, so it is declared last:
a row that is added or removed gives the focus to the first declared field.
-}
type alias Item =
    { title : String, owner : Int, due : Date, priority : String, key : Maybe String }


type alias ItemFields =
    { title : Form.Field String
    , owner : Form.Field (Maybe Int)
    , due : Form.Field (Maybe Date)
    , priority : Form.Field (Maybe String)
    , key : Form.Field String
    }


type alias Fields =
    { rootCause : Form.Field (Maybe String)
    , body : Form.Field String
    , items : Form.Field (Form.Rows ItemFields)
    }


type alias Values =
    { rootCause : String, body : String, items : List Item }


itemForm : Form.Form () ItemFields Item
itemForm =
    Spec.define "item" ItemFields Item
        |> Spec.with (Spec.text "Action item" |> Spec.label Copy.whatLabel |> Spec.required |> Spec.rules [ Validate.minLength 3, Validate.maxLength 200 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.int "Owner" |> Spec.label Copy.ownerColumn |> Spec.required |> Spec.serverKey "ownerId")
        |> Spec.with (Spec.date "Due" |> Spec.label Copy.dueColumn |> Spec.required |> Spec.serverKey "due")
        |> Spec.with (Spec.choice Ids.string "Priority" |> Spec.label Copy.priorityColumn |> Spec.initial (Just "medium") |> Spec.required |> Spec.serverKey "priority")
        |> Spec.with (Spec.text "Key" |> Spec.serverKey "id")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "postmortem" Fields Values
        |> Spec.with (Spec.choice Ids.string "Root cause" |> Spec.label Copy.causeColumn |> Spec.required |> Spec.serverKey "rootCause")
        |> Spec.with (Spec.text "Document" |> Spec.label Copy.bodyLabel |> Spec.required |> Spec.rules [ Validate.maxLength 50000 ] |> Spec.serverKey "body")
        |> Spec.with (Spec.rows { label = "Action items", item = Copy.itemRow } itemForm |> Spec.label Copy.items |> Spec.atMost 30 |> Spec.serverKey "actionItems")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| Loads a record into the form; `Form.Check.roundTrip` proves it against `form`.
-}
fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.rootCause (Just v.rootCause)
        |> Form.set fields.body v.body
        |> Form.fillRows fields.items fillItem v.items


fillItem : Item -> ItemFields -> Form.State () -> Form.State ()
fillItem item f state =
    state
        |> Form.set f.key (Maybe.withDefault "" item.key)
        |> Form.set f.title item.title
        |> Form.set f.owner (Just item.owner)
        |> Form.set f.due (Just item.due)
        |> Form.set f.priority (Just item.priority)


fromDetail : Detail -> Values
fromDetail d =
    { rootCause = d.row.rootCause
    , body = String.trimRight d.body
    , items =
        List.filterMap
            (\i -> Date.fromIso i.due |> Maybe.map (\due -> { key = Just (String.fromInt i.id), title = i.title, owner = i.owner.id, due = due, priority = i.priority }))
            d.items
    }



-- THE MODEL


type alias Model =
    { id : Int
    , form : Form.State ()
    , loaded : Remote Detail
    , people : Remote (List (Select.Option Int))
    , keys : KlarApi.Keys
    , theirs : Maybe Detail
    }


type Msg
    = FormMsg Form.Msg
    | Got Int (Result Remote.Problem Detail)
    | GotPeople (Result Remote.Problem (List (Select.Option Int)))
    | RetryPeople
    | Retry
    | Save
    | Replied Submission.Ticket (KlarApi.Reply Detail)
    | UseTheirs
    | Focused
    | Cancel


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx id =
    let
        l =
            Settings.locale ctx.settings
    in
    ( { id = id, form = Form.init form, loaded = Remote.Loading, people = Remote.Loading, keys = KlarApi.keys ctx.keySeed, theirs = Nothing }
    , Cmd.batch [ Postmortems.load l id (Got id), Postmortems.activePeople l GotPeople ]
    , []
    )


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


put : Detail -> Model -> Model
put d model =
    { model | loaded = Remote.Loaded d, form = Form.init form |> fill (fromDetail d) |> Form.markClean, theirs = Nothing }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        Got id result ->
            case ( result, id == model.id ) of
                ( _, False ) ->
                    ( model, Cmd.none, [] )

                ( Ok d, True ) ->
                    ( put d model, Cmd.none, [] )

                ( Err failure, True ) ->
                    ( { model | loaded = Remote.Failed failure }, Cmd.none, ended failure )

        GotPeople result ->
            case Api.settle model.people result of
                ( people, over ) ->
                    ( { model | people = people }
                    , Cmd.none
                    , if over then
                        [ SessionEnded ]

                      else
                        []
                    )

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, Postmortems.activePeople l GotPeople, [] )

        Retry ->
            ( { model | loaded = Remote.Loading }, Postmortems.load l model.id (Got model.id), [] )

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                version =
                    Remote.toMaybe model.loaded |> Maybe.map (.row >> .version) |> Maybe.withDefault 0

                send request =
                    Postmortems.save l
                        { id = model.id, version = version }
                        { body = request.values.body
                        , rootCause = request.values.rootCause
                        , items =
                            List.map
                                (\i -> { id = Maybe.andThen String.toInt i.key, title = i.title, owner = i.owner, due = Date.toIso i.due, priority = i.priority })
                                request.values.items
                        }
                        (Replied request.ticket)

                ( keys, cmd ) =
                    attempt.request |> Maybe.map (\request -> send request model.keys) |> Maybe.withDefault ( model.keys, Cmd.none )
            in
            ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

        Replied ticket reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> replied l ticket result { model | keys = keys })

        UseTheirs ->
            ( Maybe.map (\d -> put d model) model.theirs |> Maybe.withDefault model, Form.focus fields.rootCause |> Cmd.map FormMsg, [] )

        Focused ->
            ( model, Cmd.none, [] )

        Cancel ->
            ( model, Cmd.none, [ Go (Route.Postmortem model.id) ] )


replied : Locale -> Submission.Ticket -> Result Remote.Problem Detail -> Model -> ( Model, Cmd Msg, List Out )
replied l ticket result model =
    case result of
        Ok _ ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok (Copy.saved l)) form model.form
            in
            ( { model | form = state, theirs = Nothing }
            , Cmd.map FormMsg cmd
            , [ Notify Theme.Success (Copy.saved l), Go (Route.Postmortem model.id) ]
            )

        Err failure ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (KlarApi.submissionError failure)) form model.form

                theirs =
                    Remote.extension "current" Postmortems.detailDecoder failure
            in
            ( { model | form = state, theirs = theirs }
            , Cmd.batch [ Cmd.map FormMsg cmd, Teams.showConflict "postmortem-conflict" Focused theirs ]
            , ended failure
            )


ended : Remote.Problem -> List Out
ended failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []



-- THE VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.editTitle l)
            , PageHeader.subtitle (Remote.toMaybe model.loaded |> Maybe.map (\d -> Incidents.label d.row.number ++ " " ++ d.row.title) |> Maybe.withDefault "")
            , PageHeader.backLink { href = Route.href (Route.Postmortem model.id), label = Copy.backToOne l }
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "postmortem-form-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.loaded
                (\d ->
                    if d.row.status == "draft" then
                        [ conflict ctx model, formView ctx model d ]

                    else
                        [ Alert.view
                            [ Alert.tone Theme.Info
                            , Alert.id "postmortem-not-draft"
                            , Alert.actions [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Postmortem model.id))) (Copy.backToOne l) ]
                            , Alert.settings ctx.settings
                            ]
                            (Copy.notDraft l)
                        ]
                )
            )
    , overlays = []
    }


conflict : Context -> Model -> Html Msg
conflict ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    if model.theirs == Nothing then
        Html.text ""

    else
        Alert.view
            [ Alert.tone Theme.Warning
            , Alert.id "postmortem-conflict"
            , Alert.actions [ Button.view [ Button.small, Button.id "postmortem-use-theirs", Button.onClick UseTheirs, Button.settings ctx.settings ] (Copy.useTheirs l) ]
            , Alert.settings ctx.settings
            ]
            (Copy.conflictBody l)


formView : Context -> Model -> Detail -> Html Msg
formView ctx model d =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        causes =
            List.map (\c -> Select.option c (Copy.causeName l c)) [ "deploy", "capacity", "dependency", "config", "external", "unknown" ]
    in
    FormLayout.view [ FormLayout.id "postmortem-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.grid 2 [ Form.select v fields.rootCause (Remote.Loaded causes) [] ]
        , Form.markdownEditor v
            fields.body
            [ MarkdownEditor.rows 24
            , MarkdownEditor.settings ctx.settings
            , MarkdownEditor.toolbar
                [ MarkdownEditor.bold
                , MarkdownEditor.italic
                , MarkdownEditor.heading
                , MarkdownEditor.separator
                , MarkdownEditor.bulletList
                , MarkdownEditor.numberedList
                , MarkdownEditor.taskList
                , MarkdownEditor.quote
                , MarkdownEditor.link
                , MarkdownEditor.separator
                , MarkdownEditor.insertTool { label = Copy.insertTimeline l, icon = Icon.clock, text = "\n" ++ d.timeline ++ "\n" }
                ]
            ]
        , FormLayout.section (Copy.items l)
            (Copy.itemsHint l)
            (List.indexedMap (itemView ctx v model) (Form.rowFields fields.items model.form)
                ++ [ Form.addRow v fields.items [] (Copy.addItem l) ]
            )
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ if model.theirs == Nothing then
                Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)

              else
                -- the notice above the form says it, with the choice
                Html.text ""
            , Layout.spacer
            , Button.view [ Button.onClick Cancel, Button.settings ctx.settings ] (Copy.cancel l)
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "postmortem-save", Button.settings ctx.settings ] (Copy.save l)
            ]
        ]


itemView : Context -> Form.View Msg -> Model -> Int -> ItemFields -> Html Msg
itemView ctx v model index row =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view []
        [ Layout.stack [ Layout.gap 3 ]
            [ Form.textInput v row.title []
            , FormLayout.grid 3
                [ Form.select v row.owner model.people [ Select.onRetry RetryPeople ]
                , Form.datePicker v row.due []
                , Form.select v row.priority (Remote.Loaded (List.map (\p -> Select.option p (Copy.priorityName l p)) [ "high", "medium", "low" ])) []
                ]
            , Form.removeRow v fields.items index [ Button.secondary ]
            ]
        ]
