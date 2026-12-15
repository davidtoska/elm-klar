module CalendarSettings exposing (Model, Msg(..), close, init, isOpen, openNew, openSettings, update, view)

{-| The calendar dialog: a new calendar, or the settings of one (name, color, export)
and, for its owner, who it is shared with.

The dialog keeps its own form. What it cannot do alone (ask for a confirmation to
delete, reload the lists, replace a list entry) it hands to `Main` as an `Out`.

-}

import Api exposing (AclRule)
import Context exposing (Context, Out(..))
import Copy.Calendars as Copy
import Gcal exposing (AccessRole(..), CalendarEntry, Event)
import Html exposing (Html)
import Html.Attributes as Attr
import Ics
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Color as Color
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Problem, Remote(..))
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Time
import Ui
import WriteKey


type alias Form =
    { entry : Maybe CalendarEntry
    , name : String
    , description : String
    , color : Select.State String
    , acl : Remote (List AclRule)
    , shareWith : Select.State String
    , shareRole : String
    , problem : Maybe String
    , busy : Bool
    , export : Maybe String
    }


type alias Model =
    { modal : Modal.State
    , form : Form
    , writeKey : WriteKey.State
    }


type Msg
    = ModalMsg Modal.Msg
    | OpenNew
    | OpenSettings CalendarEntry
    | Name String
    | Description String
    | ColorMsg (Select.Msg String)
    | GotColorSaved (Result Problem CalendarEntry)
    | Save
    | GotCreated (Result Problem String)
    | GotSaved (Result Problem ())
    | GotAcl (Result Problem (List AclRule))
    | ShareWithMsg (Select.Msg String)
    | ShareRole String
    | Share
    | ChangeRole AclRule String
    | RemoveRule AclRule
    | GotAclChange (Result Problem ())
    | AskDelete CalendarEntry
    | AskRemove CalendarEntry
    | PrepareExport CalendarEntry
    | GotExport CalendarEntry (Result Problem (List Event))


emptyForm : Form
emptyForm =
    { entry = Nothing
    , name = ""
    , description = ""
    , color = Select.init "calendar-color"
    , acl = NotAsked
    , shareWith = Select.init "share-with"
    , shareRole = "reader"
    , problem = Nothing
    , busy = False
    , export = Nothing
    }


init : Model
init =
    { modal = Modal.init "calendar-settings"
    , form = emptyForm
    , writeKey = WriteKey.init "calendar-settings"
    }


isOpen : Model -> Bool
isOpen model =
    Modal.isOpen model.modal


{-| Closes the dialog (a calendar was deleted from it).
-}
close : Model -> ( Model, Cmd Msg )
close model =
    let
        ( modal, cmd ) =
            Modal.close model.modal
    in
    ( { model | modal = modal }, Cmd.map ModalMsg cmd )


openNew : Model -> ( Model, Cmd Msg )
openNew model =
    update_ OpenNew model


openSettings : CalendarEntry -> Model -> ( Model, Cmd Msg )
openSettings entry model =
    update_ (OpenSettings entry) model


{-| The two ways to open the dialog need nothing from the context.
-}
update_ : Msg -> Model -> ( Model, Cmd Msg )
update_ msg model =
    case msg of
        OpenNew ->
            let
                ( modal, cmd ) =
                    Modal.open "new-calendar" (Modal.setInitialFocus [ "calendar-name" ] model.modal)
            in
            ( { model | modal = modal, form = emptyForm }, Cmd.map ModalMsg cmd )

        OpenSettings entry ->
            let
                ( modal, cmd ) =
                    Modal.open ("calendar-settings-" ++ Ui.domId entry.id) model.modal

                colorId =
                    Gcal.calendarColors
                        |> List.filter (\( _, hex, _ ) -> hex == entry.backgroundColor)
                        |> List.head
                        |> Maybe.map (\( id, _, _ ) -> id)
                        |> Maybe.withDefault ""
            in
            ( { model
                | modal = modal
                , form =
                    { emptyForm
                        | entry = Just entry
                        , name = entry.summary
                        , description = entry.description
                        , color = Select.init "calendar-color" |> Select.setValue (Just colorId)
                        , acl =
                            if entry.accessRole == Owner then
                                Loading

                            else
                                NotAsked
                    }
              }
            , Cmd.batch
                [ Cmd.map ModalMsg cmd
                , if entry.accessRole == Owner then
                    Api.aclList entry.id GotAcl

                  else
                    Cmd.none
                ]
            )

        _ ->
            ( model, Cmd.none )


updateForm : (Form -> Form) -> Model -> ( Model, Cmd Msg, List Out )
updateForm f model =
    ( { model | form = f model.form }, Cmd.none, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx

        form =
            model.form
    in
    case msg of
        OpenNew ->
            update_ msg model |> withNoOut

        OpenSettings _ ->
            update_ msg model |> withNoOut

        ModalMsg m ->
            let
                ( modal, cmd ) =
                    Modal.update m model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] )

        Name text ->
            updateForm (\f -> { f | name = text, problem = Nothing }) model

        Description text ->
            updateForm (\f -> { f | description = text }) model

        ColorMsg m ->
            let
                ( color, cmd ) =
                    Select.update m form.color

                changed =
                    Select.value color /= Select.value form.color
            in
            ( { model | form = { form | color = color } }
            , Cmd.batch
                [ Cmd.map ColorMsg cmd
                , case ( changed, form.entry, Select.value color ) of
                    ( True, Just entry, Just colorId ) ->
                        Api.patchListEntry entry.id [ ( "colorId", Encode.string colorId ) ] GotColorSaved

                    _ ->
                        Cmd.none
                ]
            , []
            )

        GotColorSaved (Ok entry) ->
            ( model, Cmd.none, [ EntryChanged entry ] )

        GotColorSaved (Err problem) ->
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message problem) ] )

        Save ->
            if String.trim form.name == "" then
                updateForm (\f -> { f | problem = Just (Copy.giveName l) }) model

            else
                let
                    next =
                        { model | form = { form | busy = True, problem = Nothing } }
                in
                case form.entry of
                    Just entry ->
                        ( next, Api.patchCalendar entry.id { summary = String.trim form.name, description = form.description } GotSaved, [] )

                    Nothing ->
                        let
                            calendar =
                                { summary = String.trim form.name, description = form.description, timeZone = ctx.zoneName }

                            ( writeKey, key ) =
                                WriteKey.for Api.calendarsUrl (Api.calendarBody calendar) (started ctx model.writeKey)
                        in
                        ( { next | writeKey = writeKey }, Api.createCalendarOnce key calendar GotCreated, [] )

        GotCreated (Ok _) ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal
            in
            ( { model | modal = modal, form = emptyForm, writeKey = WriteKey.confirm model.writeKey }
            , Cmd.map ModalMsg cmd
            , [ Notify Theme.Success (Copy.created l (String.trim form.name)), Reload ]
            )

        GotCreated (Err problem) ->
            updateForm (\f -> { f | busy = False, problem = Just (Api.message problem) }) model

        GotSaved (Ok ()) ->
            ( { model | form = { form | busy = False } }
            , Cmd.none
            , [ Notify Theme.Success (Copy.saved l), Reload ]
            )

        GotSaved (Err problem) ->
            updateForm (\f -> { f | busy = False, problem = Just (Api.message problem) }) model

        GotAcl result ->
            updateForm (\f -> { f | acl = Remote.fromResult result }) model

        ShareWithMsg m ->
            let
                ( shareWith, cmd ) =
                    Select.update m form.shareWith
            in
            ( { model | form = { form | shareWith = shareWith, problem = Nothing } }, Cmd.map ShareWithMsg cmd, [] )

        ShareRole role ->
            updateForm (\f -> { f | shareRole = role }) model

        Share ->
            case ( form.entry, Select.value form.shareWith ) of
                ( Just entry, Just email ) ->
                    let
                        body =
                            Encode.object [ ( "calendarId", Encode.string entry.id ), ( "email", Encode.string email ), ( "role", Encode.string form.shareRole ) ]

                        ( writeKey, key ) =
                            WriteKey.for "collaboration/share" body (started ctx model.writeKey)
                    in
                    ( { model | form = { form | busy = True }, writeKey = writeKey }
                    , Api.connectionWrite key "collaboration/share" body (Decode.succeed ()) GotAclChange
                    , []
                    )

                _ ->
                    updateForm (\f -> { f | problem = Just (Copy.choosePerson l) }) model

        ChangeRole rule role ->
            case form.entry of
                Just entry ->
                    ( model, Api.aclInsert entry.id { email = rule.email, role = Gcal.accessRoleFromString role } (GotAclChange << Result.map (\_ -> ())), [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        RemoveRule rule ->
            case form.entry of
                Just entry ->
                    ( model, Api.aclDelete entry.id rule.id GotAclChange, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        GotAclChange (Ok ()) ->
            case form.entry of
                Just entry ->
                    ( { model | form = { form | busy = False, shareWith = Select.clear form.shareWith }, writeKey = WriteKey.confirm model.writeKey }
                    , Api.aclList entry.id GotAcl
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        GotAclChange (Err problem) ->
            updateForm (\f -> { f | busy = False, problem = Just (Api.message problem) }) model

        AskDelete entry ->
            ( model, Cmd.none, [ AskDeleteCalendar entry ] )

        AskRemove entry ->
            ( model, Cmd.none, [ AskUnsubscribe entry ] )

        PrepareExport entry ->
            ( model
            , Api.events
                { calendarId = entry.id
                , from = Date.fromEpochDay 0
                , to = Date.addDays 36500 ctx.today
                , zone = ctx.zoneName
                }
                (GotExport entry)
            , []
            )

        GotExport entry (Ok events) ->
            let
                text =
                    Ics.export { zoneName = ctx.zoneName, now = ctx.now, name = entry.summary } events
            in
            updateForm (\f -> { f | export = Just text }) model

        GotExport _ (Err problem) ->
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message problem) ] )


withNoOut : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
withNoOut ( model, cmd ) =
    ( model, cmd, [] )


started : Context -> WriteKey.State -> WriteKey.State
started ctx =
    WriteKey.start (Time.posixToMillis ctx.now)



-- VIEW


view : Context -> Model -> Overlay Msg
view ctx model =
    let
        l =
            Context.locale ctx

        form =
            model.form
    in
    case form.entry of
        Nothing ->
            Modal.view ModalMsg
                [ Modal.small
                , Modal.busy form.busy
                , Modal.footer [ Button.view [ Button.primary, Button.onClick Save, Button.loading form.busy ] (Copy.createCalendar l) ]
                ]
                model.modal
                (Copy.newCalendar l)
                [ Html.form [ Attr.novalidate True, Ui.onSubmit Save ]
                    [ Layout.stack [ Layout.gap 3 ]
                        [ TextInput.view [ TextInput.label (Copy.name l), TextInput.id "calendar-name", TextInput.value form.name, TextInput.onInput Name, TextInput.required, TextInput.errorMaybe form.problem ]
                        , TextArea.view [ TextArea.label (Copy.description l), TextArea.id "calendar-description", TextArea.value form.description, TextArea.onInput Description, TextArea.rows 2 ]
                        , Text.muted (Copy.shareLater l)
                        ]
                    ]
                ]

        Just entry ->
            let
                owner =
                    entry.accessRole == Owner
            in
            Modal.view ModalMsg
                [ Modal.subtitle (Copy.roleText l entry.accessRole)
                , Modal.large
                , Modal.footerStart
                    (if owner && not entry.primary then
                        [ Button.view [ Button.danger, Button.ghost, Button.icon Icon.trash, Button.onClick (AskDelete entry), Button.id "calendar-delete" ] (Copy.deleteCalendar l) ]

                     else if not owner then
                        [ Button.view [ Button.ghost, Button.onClick (AskRemove entry), Button.id "calendar-unsubscribe" ] (Copy.removeFromList l) ]

                     else
                        []
                    )
                , Modal.footer
                    [ case form.export of
                        Just content ->
                            Button.view [ Button.href (Link.download { fileName = Ui.domId entry.summary ++ ".ics", mimeType = "text/calendar", content = content }), Button.icon Icon.download ] (Copy.downloadIcs l)

                        Nothing ->
                            if entry.accessRole == FreeBusyReader then
                                Html.text ""

                            else
                                Button.view [ Button.icon Icon.download, Button.onClick (PrepareExport entry) ] (Copy.export l)
                    ]
                ]
                model.modal
                entry.summary
                [ Layout.stack [ Layout.gap 5 ]
                    [ Layout.stack [ Layout.gap 3 ]
                        (if owner then
                            [ TextInput.view [ TextInput.label (Copy.name l), TextInput.id "calendar-name", TextInput.value form.name, TextInput.onInput Name, TextInput.errorMaybe form.problem ]
                            , TextArea.view [ TextArea.label (Copy.description l), TextArea.id "calendar-description", TextArea.value form.description, TextArea.onInput Description, TextArea.rows 2 ]
                            , Layout.row [ Layout.justifyEnd ] [ Button.view [ Button.onClick Save, Button.loading form.busy ] (Copy.saveNameAndDescription l) ]
                            ]

                         else
                            [ Text.paragraph
                                (if entry.description == "" then
                                    Copy.sharedWithYou l

                                 else
                                    entry.description
                                )
                            ]
                        )
                    , Select.view ColorMsg
                        [ Select.label (Copy.color l)
                        , Select.hint (Copy.colorHint l)
                        , Select.options
                            (List.map
                                (\( id, hex, name ) ->
                                    Select.option id name
                                        |> (case Color.hex hex of
                                                Just color ->
                                                    Select.withColor color

                                                Nothing ->
                                                    identity
                                           )
                                )
                                Gcal.calendarColors
                            )
                        ]
                        form.color
                    , if owner then
                        viewSharing ctx model entry

                      else
                        Html.text ""
                    , Text.caption (Copy.calendarId l entry.id)
                    ]
                ]


roleOptions : Locale -> List (SegmentedControl.Option String)
roleOptions l =
    [ SegmentedControl.option "freeBusyReader" (Copy.roleFreeBusy l)
    , SegmentedControl.option "reader" (Copy.roleDetails l)
    , SegmentedControl.option "writer" (Copy.roleEdit l)
    , SegmentedControl.option "owner" (Copy.roleOwner l)
    ]


viewSharing : Context -> Model -> CalendarEntry -> Html Msg
viewSharing ctx model entry =
    let
        l =
            Context.locale ctx

        form =
            model.form

        me =
            ctx.user.email

        shared =
            Remote.toMaybe form.acl |> Maybe.withDefault [] |> List.map .email

        candidates =
            ctx.people
                |> List.filter (\p -> p.email /= me && not (List.member p.email shared))
                |> List.map (\p -> Select.option p.email p.name |> Select.withDescription p.email)
    in
    Card.view [ Card.title (Copy.shareWithPeople l), Card.subtitle (Copy.shareHelp l) ]
        [ Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.onRetry (OpenSettings entry) ]
                form.acl
                (\rules ->
                    [ ListItem.list [ ListItem.ariaLabel (Copy.peopleWithAccess l), ListItem.bordered ]
                        (List.map
                            (\rule ->
                                let
                                    person =
                                        List.filter (\p -> p.email == rule.email) ctx.people |> List.head

                                    label =
                                        Maybe.map .name person |> Maybe.withDefault rule.email
                                in
                                ListItem.view
                                    [ ListItem.leading (Avatar.view [ Avatar.size Theme.Small ] label)
                                    , ListItem.secondary rule.email
                                    , ListItem.trailing
                                        (if rule.email == me then
                                            [ Badge.view [] (Copy.ownerYou l) ]

                                         else
                                            [ SegmentedControl.view
                                                [ SegmentedControl.options (roleOptions l)
                                                , SegmentedControl.selected (Gcal.accessRoleToString rule.role)
                                                , SegmentedControl.onChange (ChangeRole rule)
                                                , SegmentedControl.label (Copy.accessFor l label)
                                                , SegmentedControl.labelHidden
                                                , SegmentedControl.size Theme.Small
                                                ]
                                            , Button.iconOnly [ Button.ghost, Button.small, Button.onClick (RemoveRule rule) ] Icon.close (Copy.stopSharingWith l label)
                                            ]
                                        )
                                    ]
                                    label
                            )
                            rules
                        )
                    ]
                )
                ++ [ Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
                        [ Html.div [ Attr.style "flex" "1 1 240px" ]
                            [ Select.view ShareWithMsg
                                [ Select.label (Copy.addPerson l)
                                , Select.options candidates
                                , Select.creatable String.toLower
                                , Select.placeholder (Copy.nameOrEmail l)
                                ]
                                form.shareWith
                            ]
                        , SegmentedControl.view
                            [ SegmentedControl.options (List.take 3 (roleOptions l))
                            , SegmentedControl.selected form.shareRole
                            , SegmentedControl.onChange ShareRole
                            , SegmentedControl.label (Copy.access l)
                            ]
                        , Button.view [ Button.primary, Button.icon Icon.share, Button.onClick Share, Button.loading form.busy ] (Copy.share l)
                        ]
                   , case form.problem of
                        Just problem ->
                            Alert.view [ Alert.tone Theme.Danger ] problem

                        Nothing ->
                            Html.text ""
                   ]
            )
        ]
