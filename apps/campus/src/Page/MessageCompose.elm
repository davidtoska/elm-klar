module Page.MessageCompose exposing (Model, Msg, init, overlays, update, view)

{-| Compose a message to guardians (screen 31): subject, Markdown text with a preview, an optional
Norwegian version, the audience as a tree, and the live sentence from the server ("Recipients: 212
guardians; 150 Norwegian, 62 English"). Save keeps a draft; Send asks first and cannot be taken
back. A send that failed is tried again as it was, without saving the same draft first: the message may have gone
out although the answer was lost, and then the draft can no longer be saved. A draft opens here again from the list.
-}

import Api
import Api.Messages as Messages exposing (Choices, Count, Message, Node)
import Context exposing (Context)
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Overlay exposing (Overlay)
import Klar.Picking as Picking
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TreeSelect as TreeSelect
import Plural
import Route
import RouteTitle
import Ui exposing (Effect(..))


{-| `written` is the draft as this page last saved it.
-}
type alias Model =
    { draftId : Maybe Int
    , students : List Int
    , version : Int
    , subject : String
    , subjectNb : String
    , body : MarkdownEditor.State
    , bodyNb : MarkdownEditor.State
    , audience : TreeSelect.State TreeSelect.Multiple String
    , choices : Remote Choices
    , chosen : List String
    , count : Remote Count
    , counted : String
    , dialog : ConfirmDialog.State
    , sent : Maybe Message
    , busy : Bool
    , failure : Maybe Remote.Problem
    , theirs : Maybe Message
    , written : Maybe String
    , keys : KlarApi.Keys
    }


type Msg
    = GotChoices (Result Remote.Problem Choices)
    | RetryChoices
    | RetryCount
    | LoadAgain
    | Focused
    | SubjectInput String
    | SubjectNbInput String
    | BodyMsg MarkdownEditor.Msg
    | BodyNbMsg MarkdownEditor.Msg
    | TreeMsg (TreeSelect.Msg String)
    | GotCount String (Result Remote.Problem Count)
    | SaveClicked
    | SendClicked
    | DialogMsg ConfirmDialog.Msg
    | ConfirmSend
    | CancelSend
    | Saved Bool (KlarApi.Reply Message)
    | Sent (KlarApi.Reply Message)


{-| A new message, or the draft that was opened. `preset` names audience nodes to start with.
-}
init : Context -> String -> Maybe Message -> List Int -> ( Model, Cmd Msg )
init context nonce draft students =
    let
        nodes =
            draft |> Maybe.map (.row >> .audience) |> Maybe.withDefault []

        ids =
            nodes |> List.filter (\n -> n.kind /= "student") |> List.map nodeKey
    in
    ( { draftId = Maybe.map (.row >> .id) draft
      , students = students ++ (nodes |> List.filter (\n -> n.kind == "student") |> List.map .id)
      , version = draft |> Maybe.map (.row >> .version) |> Maybe.withDefault 0
      , subject = draft |> Maybe.map (.row >> .subject) |> Maybe.withDefault ""
      , subjectNb = draft |> Maybe.map .subjectNb |> Maybe.withDefault ""
      , body = MarkdownEditor.init "message-body" |> MarkdownEditor.setValue (draft |> Maybe.map .body |> Maybe.withDefault "")
      , bodyNb = MarkdownEditor.init "message-body-nb" |> MarkdownEditor.setValue (draft |> Maybe.map .bodyNb |> Maybe.withDefault "")
      , audience = TreeSelect.init "message-audience" TreeSelect.multiple
      , choices = Remote.Loading
      , chosen = ids
      , count = Remote.NotAsked
      , counted = ""
      , dialog = ConfirmDialog.init "message-send-dialog"
      , sent = Nothing
      , busy = False
      , failure = Nothing
      , theirs = Nothing
      , written = Nothing
      , keys = KlarApi.keys nonce
      }
    , loadChoices context
    )


loadChoices : Context -> Cmd Msg
loadChoices context =
    Ui.get context.settings "/api/messages/audiences" Messages.choicesDecoder GotChoices


nodeKey : Node -> String
nodeKey node =
    if node.kind == "school" then
        "school"

    else
        node.kind ++ ":" ++ String.fromInt node.id


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| The tree of what the sender may address.
-}
treeNodes : Locale -> Choices -> List (Picking.Node String)
treeNodes locale choices =
    let
        leafOf group =
            Picking.leaf Ids.string ("group:" ++ String.fromInt group.id) (text locale "Klasse " "Group " ++ group.name)
    in
    if choices.scope == "teacher" then
        List.filterMap identity
            [ if List.isEmpty choices.groups then
                Nothing

              else
                Just (Picking.branch Ids.string "homeroom" (text locale "Min kontaktlærerklasse" "My homeroom") (List.map leafOf choices.groups))
            , if List.isEmpty choices.sections then
                Nothing

              else
                Just
                    (Picking.branch Ids.string
                        "sections"
                        (text locale "Mine undervisningsgrupper" "My sections")
                        (List.map (\s -> Picking.leaf Ids.string ("section:" ++ String.fromInt s.id) s.name) choices.sections)
                    )
            ]

    else
        [ Picking.branch Ids.string
            "school"
            (text locale "Hele skolen" "Whole school")
            (List.map
                (\year ->
                    Picking.branch Ids.string
                        ("year:" ++ String.fromInt year)
                        (text locale "Trinn " "Year " ++ String.fromInt year)
                        (choices.groups |> List.filter (\g -> g.yearLevel == year) |> List.map leafOf)
                )
                choices.years
            )
        ]


labelOf : Locale -> Remote Choices -> String -> String
labelOf locale remote key =
    case Remote.toMaybe remote of
        Nothing ->
            key

        Just choices ->
            case String.split ":" key of
                [ "group", id ] ->
                    choices.groups |> List.filter (\g -> String.fromInt g.id == id) |> List.head |> Maybe.map (\g -> text locale "Klasse " "Group " ++ g.name) |> Maybe.withDefault key

                [ "section", id ] ->
                    choices.sections |> List.filter (\s -> String.fromInt s.id == id) |> List.head |> Maybe.map .name |> Maybe.withDefault key

                [ "year", id ] ->
                    text locale "Trinn " "Year " ++ id

                _ ->
                    case key of
                        "school" ->
                            text locale "Hele skolen" "Whole school"

                        "homeroom" ->
                            text locale "Min kontaktlærerklasse" "My homeroom"

                        _ ->
                            text locale "Mine undervisningsgrupper" "My sections"


{-| The chosen tree ids as audience nodes; the two teacher branches stand for all their leaves.
-}
audienceOf : Choices -> List String -> List Node
audienceOf choices keys =
    let
        one key =
            case String.split ":" key of
                [ kind, id ] ->
                    [ { kind = kind, id = String.toInt id |> Maybe.withDefault 0, label = "" } ]

                _ ->
                    case key of
                        "school" ->
                            [ { kind = "school", id = 0, label = "" } ]

                        "homeroom" ->
                            List.map (\g -> { kind = "group", id = g.id, label = "" }) choices.groups

                        _ ->
                            List.map (\s -> { kind = "section", id = s.id, label = "" }) choices.sections
    in
    List.concatMap one keys


currentAudience : Model -> List Node
currentAudience model =
    (case Remote.toMaybe model.choices of
        Just choices ->
            audienceOf choices (TreeSelect.values model.audience)

        Nothing ->
            []
    )
        ++ List.map (\id -> { kind = "student", id = id, label = "" }) model.students


askCount : Context -> Model -> ( Model, Cmd Msg )
askCount context model =
    let
        nodes =
            currentAudience model

        key =
            String.join "," (TreeSelect.values model.audience)
    in
    if List.isEmpty nodes then
        ( { model | count = Remote.NotAsked, counted = key }, Cmd.none )

    else
        ( { model | count = Remote.Loading, counted = key }
        , Api.query
            { language = Context.language context.settings
            , path = "/api/messages/audience-count"
            , body = Encode.object [ ( "audience", Encode.list (\n -> Encode.object [ ( "kind", Encode.string n.kind ), ( "id", Encode.int n.id ) ]) nodes ) ]
            , decoder = Messages.countDecoder
            , toMsg = GotCount key
            }
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        GotChoices result ->
            let
                ( choices, effect ) =
                    Ui.settle model.choices result
            in
            case choices of
                Remote.Loaded loaded ->
                    let
                        tree =
                            model.audience
                                |> TreeSelect.setNodes (treeNodes locale loaded)
                                |> TreeSelect.setValues Ids.string model.chosen

                        ( next, cmd ) =
                            askCount context { model | choices = choices, audience = tree }
                    in
                    ( next, cmd, effect )

                _ ->
                    ( { model | choices = choices }, Cmd.none, effect )

        RetryChoices ->
            ( { model | choices = Remote.refresh model.choices }, loadChoices context, NoEffect )

        RetryCount ->
            askCount context model |> (\( next, cmd ) -> ( next, cmd, NoEffect ))

        LoadAgain ->
            case model.theirs of
                Just draft ->
                    let
                        ( next, cmd ) =
                            init context "" (Just draft) []
                    in
                    ( { next | keys = model.keys }, Cmd.batch [ cmd, Klar.focus "message-subject" Focused ], NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Focused ->
            ( model, Cmd.none, NoEffect )

        SubjectInput value ->
            ( { model | subject = value }, Cmd.none, NoEffect )

        SubjectNbInput value ->
            ( { model | subjectNb = value }, Cmd.none, NoEffect )

        BodyMsg inner ->
            let
                ( body, cmd ) =
                    MarkdownEditor.update inner model.body
            in
            ( { model | body = body }, Cmd.map BodyMsg cmd, NoEffect )

        BodyNbMsg inner ->
            let
                ( body, cmd ) =
                    MarkdownEditor.update inner model.bodyNb
            in
            ( { model | bodyNb = body }, Cmd.map BodyNbMsg cmd, NoEffect )

        TreeMsg inner ->
            let
                ( tree, cmd ) =
                    TreeSelect.update inner model.audience

                moved =
                    { model | audience = tree }

                ( counted, countCmd ) =
                    if String.join "," (TreeSelect.values tree) /= model.counted then
                        askCount context moved

                    else
                        ( moved, Cmd.none )
            in
            ( counted, Cmd.batch [ Cmd.map TreeMsg cmd, countCmd ], NoEffect )

        GotCount key result ->
            if key /= model.counted then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( count, effect ) =
                        Ui.settle model.count result
                in
                ( { model | count = count }, Cmd.none, effect )

        SaveClicked ->
            save context False model

        SendClicked ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "message-send" model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        CancelSend ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        ConfirmSend ->
            let
                ( next, cmd, effect ) =
                    case model.draftId of
                        Just id ->
                            if not model.busy && model.written == Just (draftText model) then
                                send context id model

                            else
                                save context True model

                        Nothing ->
                            save context True model
            in
            ( { next | dialog = ConfirmDialog.setBusy next.dialog }, cmd, effect )

        Saved thenSend reply ->
            let
                ( settledKeys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok saved ->
                    let
                        settled =
                            { model | draftId = Just saved.row.id, version = saved.row.version, keys = settledKeys, failure = Nothing }
                    in
                    if thenSend then
                        send context saved.row.id settled

                    else
                        ( { settled | busy = False }
                        , Cmd.none
                        , GoToAnnounce (Route.href Route.Messages) (text locale "Utkastet er lagret" "Draft saved") saved.row.subject
                        )

                Err failure ->
                    failed { model | keys = settledKeys, written = Nothing } failure

        Sent reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok sent ->
                    ( { model | busy = False, sent = Just sent, keys = keys }
                    , Cmd.none
                    , GoToAnnounce (Route.href (Route.MessageDetail sent.row.id))
                        (text locale "Meldingen er sendt" "Message sent")
                        (text locale "Til " "To " ++ Plural.count locale sent.row.recipientCount { nb = ( "foresatt.", "foresatte." ), en = ( "guardian.", "guardians." ) })
                    )

                Err failure ->
                    failed { model | keys = keys } failure


failed : Model -> Remote.Problem -> ( Model, Cmd Msg, Effect )
failed model failure =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | busy = False, failure = Just failure, theirs = Api.current Messages.messageDecoder failure, dialog = dialog }
    , Cmd.map DialogMsg cmd
    , Ui.ended (Err failure)
    )


{-| The draft in the form as one text, to tell whether it is still the one that was saved.
-}
draftText : Model -> String
draftText model =
    Encode.encode 0 (draftOf 0 model)


draftOf : Int -> Model -> Encode.Value
draftOf version model =
    Messages.draftBody
        { version = version
        , subject = model.subject
        , body = MarkdownEditor.value model.body
        , subjectNb = model.subjectNb
        , bodyNb = MarkdownEditor.value model.bodyNb
        , audience = currentAudience model
        }


{-| Send the draft that was saved. Its version goes with it, so what somebody else wrote since is not sent.
-}
send : Context -> Int -> Model -> ( Model, Cmd Msg, Effect )
send context id model =
    let
        ( keys, sending ) =
            Api.write
                { language = Context.language context.settings
                , method = "POST"
                , path = "/api/messages/" ++ String.fromInt id ++ "/send"
                , body = Just (Encode.object [ ( "version", Encode.int model.version ) ])
                , decoder = Messages.messageDecoder
                , toMsg = Sent
                }
                model.keys
    in
    ( { model | busy = True, keys = keys, failure = Nothing }, sending, NoEffect )


save : Context -> Bool -> Model -> ( Model, Cmd Msg, Effect )
save context thenSend model =
    if model.busy then
        ( model, Cmd.none, NoEffect )

    else
        let
            ( method, path ) =
                case model.draftId of
                    Just id ->
                        ( "PUT", "/api/messages/" ++ String.fromInt id )

                    Nothing ->
                        ( "POST", "/api/messages" )

            ( keys, sending ) =
                Api.write
                    { language = Context.language context.settings
                    , method = method
                    , path = path
                    , body = Just (draftOf model.version model)
                    , decoder = Messages.messageDecoder
                    , toMsg = Saved thenSend
                    }
                    model.keys
        in
        ( { model | busy = True, keys = keys, failure = Nothing, written = Just (draftText model) }, sending, NoEffect )


countSentence : Locale -> Remote Count -> String
countSentence locale count =
    case count of
        Remote.Loaded c ->
            text locale
                ("Mottakere: " ++ Plural.count locale c.guardians { nb = ( "foresatt", "foresatte" ), en = ( "guardian", "guardians" ) } ++ "; " ++ Plural.count locale c.norwegian { nb = ( "norsk, ", "norske, " ), en = ( "Norwegian, ", "Norwegian, " ) } ++ Plural.count locale c.english { nb = ( "engelsk", "engelske" ), en = ( "English", "English" ) })
                ("Recipients: " ++ Plural.count locale c.guardians { nb = ( "foresatt", "foresatte" ), en = ( "guardian", "guardians" ) } ++ "; " ++ String.fromInt c.norwegian ++ " Norwegian, " ++ String.fromInt c.english ++ " English")

        Remote.Failed _ ->
            text locale "Kunne ikke telle mottakerne." "The recipients could not be counted."

        Remote.NotAsked ->
            text locale "Velg hvem som skal få meldingen." "Choose who gets the message."

        _ ->
            text locale "Teller mottakere …" "Counting recipients …"


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        field name =
            model.failure |> Maybe.andThen (Api.fieldMessage name)

        editor attrs =
            attrs ++ [ MarkdownEditor.tabbed, MarkdownEditor.rows 9, MarkdownEditor.preview [ Markdown.settings settings ], MarkdownEditor.settings settings ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.MessageNew
            , subtitle = text locale "Skriv meldingen, velg mottakerne og send. En sendt melding kan ikke endres." "Write the message, choose the recipients and send. A sent message cannot be changed."
            , back = Just ( Route.href Route.Messages, RouteTitle.title locale Route.Messages )
            , actions = []
            , badges = []
            }
        , case model.failure of
            Just failure ->
                if Remote.kind failure == Remote.validation then
                    Html.text ""

                else
                    Alert.view [ Alert.tone Theme.Danger, Alert.id "message-failure", Alert.settings settings ] (Api.reason locale failure)

            Nothing ->
                Html.text ""
        , if model.theirs == Nothing then
            Html.text ""

          else
            Ui.loadAgain settings { name = "message", onLoad = LoadAgain }
        , Layout.stack [ Layout.gap 3 ]
            [ TextInput.view
                [ TextInput.id "message-subject"
                , TextInput.label (text locale "Emne" "Subject")
                , TextInput.required
                , TextInput.value model.subject
                , TextInput.onInput SubjectInput
                , TextInput.errorMaybe (field "subject")
                , TextInput.settings settings
                ]
            , MarkdownEditor.view BodyMsg
                (editor
                    [ MarkdownEditor.label (text locale "Melding" "Message")
                    , MarkdownEditor.required
                    , MarkdownEditor.errorMaybe (field "body")
                    ]
                )
                model.body
            , if List.isEmpty model.students then
                Html.text ""

              else
                Text.secondary (text locale "Også til foresatte til " "Also to the guardians of " ++ Plural.count locale (List.length model.students) { nb = ( "valgt elev.", "valgte elever." ), en = ( "selected student.", "selected students." ) })
            , TreeSelect.view TreeMsg
                [ TreeSelect.label (text locale "Mottakere" "Audience")
                , TreeSelect.required
                , TreeSelect.remote (Remote.map (treeNodes locale) model.choices)
                , TreeSelect.onRetry RetryChoices
                , TreeSelect.valueText (labelOf locale model.choices)
                , TreeSelect.placeholder (text locale "Velg trinn, klasser eller grupper" "Choose years, groups or sections")
                , TreeSelect.errorMaybe (field "audience")
                , TreeSelect.settings settings
                ]
                model.audience
            , Alert.view [ Alert.tone Theme.Info, Alert.id "message-count", Alert.polite, Alert.settings settings ] (countSentence locale model.count)
            , case model.count of
                Remote.Failed _ ->
                    Layout.row [] [ Button.view [ Button.secondary, Button.small, Button.id "message-count-retry", Button.onClick RetryCount, Button.settings settings ] (text locale "Tell på nytt" "Count again") ]

                _ ->
                    Html.text ""
            , Text.heading (text locale "Norsk versjon (valgfri)" "Norwegian version (optional)")
            , Text.secondary (text locale "Foresatte som har norsk som språk får denne versjonen når den er skrevet." "Guardians whose language is Norwegian get this version when it is written.")
            , TextInput.view
                [ TextInput.id "message-subject-nb"
                , TextInput.label (text locale "Emne på norsk" "Subject in Norwegian")
                , TextInput.value model.subjectNb
                , TextInput.onInput SubjectNbInput
                , TextInput.errorMaybe (field "subjectNb")
                , TextInput.settings settings
                ]
            , MarkdownEditor.view BodyNbMsg
                (editor [ MarkdownEditor.label (text locale "Melding på norsk" "Message in Norwegian"), MarkdownEditor.errorMaybe (field "bodyNb") ])
                model.bodyNb
            ]
        , Layout.row [ Layout.gap 2 ]
            [ Button.view
                [ Button.primary
                , Button.id "message-send"
                , Button.onClick SendClicked
                , Button.disabled (model.busy || not (hasAudience model))
                , Button.settings settings
                ]
                (text locale "Send …" "Send …")
            , Button.view [ Button.secondary, Button.id "message-save", Button.onClick SaveClicked, Button.loading model.busy, Button.settings settings ]
                (text locale "Lagre utkast" "Save draft")
            , Button.view
                [ Button.secondary, Button.id "message-cancel", Button.href (Link.internal (Route.href Route.Messages)), Button.settings settings ]
                (text locale "Avbryt" "Cancel")
            ]
        ]


hasAudience : Model -> Bool
hasAudience model =
    not (List.isEmpty (TreeSelect.values model.audience) && List.isEmpty model.students)


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        guardians =
            model.count |> Remote.toMaybe |> Maybe.map .guardians |> Maybe.withDefault 0
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message
            (text locale
                "Meldingen går til "
                "The message goes to "
                ++ Plural.count locale guardians { nb = ( "foresatt", "foresatte" ), en = ( "guardian", "guardians" ) }
                ++ text locale " og kan ikke endres etterpå." " and cannot be changed afterwards."
            )
        , ConfirmDialog.confirmLabel (text locale "Send meldingen" "Send the message")
        , ConfirmDialog.onConfirm ConfirmSend
        , ConfirmDialog.onCancel CancelSend
        , ConfirmDialog.settings settings
        ]
        model.dialog
        (text locale "Sende meldingen?" "Send the message?")
    ]
