module CalendarSettings exposing (Model, Msg(..), close, init, initPage, isOpen, openNew, openPage, openSettings, shows, update, view, viewPage)

{-| The calendar dialog: a new calendar, or the settings of one (name, color, export)
and, for its owner, who it is shared with.

The page of a calendar (N19b) has the same form, with the time zone as well; its ids start with
"calendar-page", because the dialog can be opened on top of it.

The dialog keeps its own form. What it cannot do alone (ask for a confirmation to
delete, reload the lists, replace a list entry) it hands to `Main` as an `Out`.

-}

import Api exposing (AclRule)
import Api.EventEdit
import Context exposing (Context, Out(..))
import Copy.Calendars as Copy
import Copy.Settings
import Discard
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
import Klar.Overlay as Overlay exposing (Overlay)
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
    { ids : String
    , entry : Maybe CalendarEntry
    , name : String
    , description : String
    , color : Select.State String
    , zone : Select.State String
    , zones : List String
    , acl : Remote (List AclRule)
    , shareWith : Select.State String
    , shareRole : String
    , invited : Maybe String
    , problem : Maybe String
    , busy : Bool
    , export : Maybe String
    }


type alias Model =
    { modal : Modal.State
    , form : Form
    , discard : Discard.Model
    , writeKey : WriteKey.State
    }


type Msg
    = ModalMsg Modal.Msg
    | CloseAsked
    | DiscardMsg Discard.Msg
    | OpenNew
    | OpenSettings CalendarEntry
    | Name String
    | Description String
    | ColorMsg (Select.Msg String)
    | ZoneMsg (Select.Msg String)
    | GotZones (Result Api.Failure (List String))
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


emptyForm : String -> Form
emptyForm ids =
    { ids = ids
    , entry = Nothing
    , name = ""
    , description = ""
    , color = Select.init (ids ++ "-color")
    , zone = Select.init (ids ++ "-zone")
    , zones = []
    , acl = NotAsked
    , shareWith =
        Select.init
            (if ids == dialogIds then
                "share-with"

             else
                ids ++ "-share-with"
            )
    , shareRole = "reader"
    , invited = Nothing
    , problem = Nothing
    , busy = False
    , export = Nothing
    }


init : Model
init =
    { modal = Modal.init "calendar-settings"
    , form = emptyForm dialogIds
    , discard = Discard.init "calendar-discard"
    , writeKey = WriteKey.init "calendar-settings"
    }


{-| The form on the page of a calendar.
-}
initPage : Model
initPage =
    { modal = Modal.init "calendar-page-dialog"
    , form = emptyForm pageIds
    , discard = Discard.init "calendar-page-discard"
    , writeKey = WriteKey.init "calendar-page"
    }


dialogIds : String
dialogIds =
    "calendar"


pageIds : String
pageIds =
    "calendar-page"


{-| Does the page's form hold this calendar?
-}
shows : String -> Model -> Bool
shows id model =
    Maybe.map .id model.form.entry == Just id


openPage : CalendarEntry -> Model -> ( Model, Cmd Msg )
openPage entry model =
    let
        ( form, cmd ) =
            formOf pageIds entry
    in
    ( { model | form = { form | zone = Select.setValue (Just entry.timeZone) form.zone } }, Cmd.batch [ cmd, Api.EventEdit.zones GotZones ] )


isOpen : Model -> Bool
isOpen model =
    Modal.isOpen model.modal


{-| Has the name or the description other text than the dialog opened with?
-}
isChanged : Form -> Bool
isChanged form =
    form.name /= (Maybe.map .summary form.entry |> Maybe.withDefault "") || form.description /= (Maybe.map .description form.entry |> Maybe.withDefault "")


{-| Closes the dialog (a calendar was deleted from it).
-}
close : Model -> ( Model, Cmd Msg )
close model =
    let
        ( modal, cmd ) =
            Modal.close model.modal
    in
    ( { model | modal = modal }, Cmd.map ModalMsg cmd )


openNew : String -> Model -> ( Model, Cmd Msg )
openNew opener model =
    let
        ( modal, cmd ) =
            Modal.open opener (Modal.setInitialFocus [ "calendar-name" ] model.modal)
    in
    ( { model | modal = modal, form = emptyForm dialogIds }, Cmd.map ModalMsg cmd )


openSettings : CalendarEntry -> Model -> ( Model, Cmd Msg )
openSettings entry model =
    update_ (OpenSettings entry) model


{-| The two ways to open the dialog need nothing from the context.
-}
update_ : Msg -> Model -> ( Model, Cmd Msg )
update_ msg model =
    case msg of
        OpenNew ->
            openNew "new-calendar" model

        OpenSettings entry ->
            let
                ( modal, cmd ) =
                    Modal.open ("calendar-settings-" ++ Ui.domId entry.id) model.modal

                ( form, more ) =
                    formOf dialogIds entry
            in
            ( { model | modal = modal, form = form }, Cmd.batch [ Cmd.map ModalMsg cmd, more ] )

        _ ->
            ( model, Cmd.none )


{-| The form filled from a calendar; the owner's asks who has access.
-}
formOf : String -> CalendarEntry -> ( Form, Cmd Msg )
formOf ids entry =
    let
        empty =
            emptyForm ids

        colorId =
            Gcal.calendarColors
                |> List.filter (\( _, hex, _ ) -> hex == entry.backgroundColor)
                |> List.head
                |> Maybe.map (\( id, _, _ ) -> id)
                |> Maybe.withDefault ""

        owner =
            entry.accessRole == Owner
    in
    ( { empty
        | entry = Just entry
        , name = entry.summary
        , description = entry.description
        , color = Select.setValue (Just colorId) empty.color
        , acl =
            if owner then
                Loading

            else
                NotAsked
      }
    , if owner then
        Api.aclList entry.id GotAcl

      else
        Cmd.none
    )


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

        ZoneMsg m ->
            Select.update m form.zone
                |> (\( zone, cmd ) -> ( { model | form = { form | zone = zone } }, Cmd.map ZoneMsg cmd, [] ))

        GotZones result ->
            updateForm (\f -> { f | zones = Result.withDefault f.zones result }) model

        ModalMsg m ->
            let
                ( modal, cmd ) =
                    Modal.update m model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] )

        CloseAsked ->
            if isChanged form then
                Discard.ask model.modal model.discard |> (\( discard, cmd ) -> ( { model | discard = discard }, Cmd.map DiscardMsg cmd, [] ))

            else
                close model |> withNoOut

        DiscardMsg m ->
            case Discard.update m model.discard of
                ( discard, _, True ) ->
                    close { model | discard = discard } |> withNoOut

                ( discard, cmd, False ) ->
                    ( { model | discard = discard }, Cmd.map DiscardMsg cmd, [] )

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
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message l problem) ] )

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
                        ( next, Api.patchCalendar entry.id { summary = String.trim form.name, description = form.description, timeZone = Select.value form.zone |> Maybe.withDefault "" } GotSaved, [] )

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
            ( { model | modal = modal, form = emptyForm form.ids, writeKey = WriteKey.confirm model.writeKey }
            , Cmd.map ModalMsg cmd
            , [ Notify Theme.Success (Copy.created l (String.trim form.name)), Reload ]
            )

        GotCreated (Err problem) ->
            updateForm (\f -> { f | busy = False, problem = Just (Api.message l problem) }) model

        GotSaved (Ok ()) ->
            ( { model
                | form =
                    { form
                        | busy = False
                        , entry = Maybe.map (\entry -> { entry | summary = String.trim form.name, description = form.description }) form.entry
                        , name = String.trim form.name
                    }
              }
            , Cmd.none
            , [ Notify Theme.Success (Copy.saved l), Reload ]
            )

        GotSaved (Err problem) ->
            updateForm (\f -> { f | busy = False, problem = Just (Api.message l problem) }) model

        GotAcl result ->
            updateForm (\f -> { f | acl = Remote.fromResult result }) model

        ShareWithMsg m ->
            let
                ( shareWith, cmd ) =
                    Select.update m form.shareWith
            in
            ( { model | form = { form | shareWith = shareWith, invited = Nothing, problem = Nothing } }, Cmd.map ShareWithMsg cmd, [] )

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
                    ( { model | form = { form | busy = True, invited = Just email, problem = Nothing }, writeKey = writeKey }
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
            updateForm (\f -> { f | busy = False, problem = Just (Api.message l problem) }) model

        AskDelete entry ->
            ( model, Cmd.none, [ AskDeleteCalendar entry (form.ids ++ "-delete") ] )

        AskRemove entry ->
            ( model, Cmd.none, [ AskUnsubscribe entry (form.ids ++ "-unsubscribe") ] )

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
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message l problem) ] )


withNoOut : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
withNoOut ( model, cmd ) =
    ( model, cmd, [] )


started : Context -> WriteKey.State -> WriteKey.State
started ctx =
    WriteKey.start (Time.posixToMillis ctx.now)



-- VIEW


view : Context -> Model -> List (Overlay Msg)
view ctx model =
    [ viewDialog ctx model, Discard.view ctx model.discard |> Overlay.map DiscardMsg ]


viewDialog : Context -> Model -> Overlay Msg
viewDialog ctx model =
    let
        l =
            Context.locale ctx

        form =
            model.form
    in
    case form.entry of
        Nothing ->
            Modal.view ModalMsg
                [ Modal.settings ctx.settings
                , Modal.small
                , Modal.busy form.busy
                , Modal.onRequestClose CloseAsked
                , Modal.footer [ Button.view [ Button.settings ctx.settings, Button.primary, Button.onClick Save, Button.loading form.busy ] (Copy.createCalendar l) ]
                ]
                model.modal
                (Copy.newCalendar l)
                [ Html.form [ Attr.novalidate True, Ui.onSubmit Save ]
                    [ Layout.stack [ Layout.gap 3 ]
                        [ TextInput.view [ TextInput.settings ctx.settings, TextInput.label (Copy.name l), TextInput.id "calendar-name", TextInput.value form.name, TextInput.onInput Name, TextInput.required, TextInput.errorMaybe form.problem ]
                        , TextArea.view [ TextArea.settings ctx.settings, TextArea.label (Copy.description l), TextArea.id "calendar-description", TextArea.value form.description, TextArea.onInput Description, TextArea.rows 2 ]
                        , Text.muted (Copy.shareLater l)
                        ]
                    ]
                ]

        Just entry ->
            Modal.view ModalMsg
                [ Modal.settings ctx.settings
                , Modal.subtitle (Copy.roleText l entry.accessRole)
                , Modal.large
                , Modal.onRequestClose CloseAsked
                , Modal.footerStart (leaving ctx l form entry)
                , Modal.footer (exporting ctx l form entry)
                ]
                model.modal
                entry.summary
                [ settingsForm ctx model entry ]


{-| The page of a calendar: the same form in a card, with what the dialog has in its footer under it.
-}
viewPage : Context -> Model -> Html Msg
viewPage ctx model =
    case model.form.entry of
        Just entry ->
            let
                l =
                    Context.locale ctx
            in
            Layout.stack [ Layout.gap 5 ]
                [ settingsForm ctx model entry
                , Layout.row [ Layout.justifyBetween, Layout.wrap, Layout.gap 3 ]
                    [ Layout.row [ Layout.gap 2 ] (exporting ctx l model.form entry), Layout.row [ Layout.gap 2 ] (leaving ctx l model.form entry) ]
                ]

        Nothing ->
            Html.text ""


{-| Deleting an own calendar, or taking somebody else's off the list.
-}
leaving : Context -> Locale -> Form -> CalendarEntry -> List (Html Msg)
leaving ctx l form entry =
    if entry.accessRole == Owner && not (Context.mayWrite ctx) then
        []

    else if entry.accessRole == Owner && not entry.primary then
        [ Button.view [ Button.settings ctx.settings, Button.danger, Button.ghost, Button.icon Icon.trash, Button.onClick (AskDelete entry), Button.id (form.ids ++ "-delete") ] (Copy.deleteCalendar l) ]

    else if entry.accessRole /= Owner then
        [ Button.view [ Button.settings ctx.settings, Button.ghost, Button.onClick (AskRemove entry), Button.id (form.ids ++ "-unsubscribe") ] (Copy.removeFromList l) ]

    else
        []


exporting : Context -> Locale -> Form -> CalendarEntry -> List (Html Msg)
exporting ctx l form entry =
    case form.export of
        Just content ->
            [ Button.view [ Button.settings ctx.settings, Button.href (Link.download { fileName = Ui.domId entry.summary ++ ".ics", mimeType = "text/calendar", content = content }), Button.icon Icon.download ] (Copy.downloadIcs l) ]

        Nothing ->
            if entry.accessRole == FreeBusyReader then
                []

            else
                [ Button.view [ Button.settings ctx.settings, Button.icon Icon.download, Button.onClick (PrepareExport entry), Button.id (form.ids ++ "-export") ] (Copy.export l) ]


{-| The zone the calendar has, also while the list of zones is on its way.
-}
withOwn : String -> List String -> List String
withOwn own zones =
    if own == "" || List.member own zones then
        zones

    else
        own :: zones


settingsForm : Context -> Model -> CalendarEntry -> Html Msg
settingsForm ctx model entry =
    let
        l =
            Context.locale ctx

        form =
            model.form

        owner =
            entry.accessRole == Owner && Context.mayWrite ctx
    in
    Layout.stack [ Layout.gap 5 ]
        [ Layout.stack [ Layout.gap 3 ]
            (if owner then
                [ TextInput.view [ TextInput.settings ctx.settings, TextInput.label (Copy.name l), TextInput.id (form.ids ++ "-name"), TextInput.value form.name, TextInput.onInput Name, TextInput.errorMaybe form.problem ]
                , TextArea.view [ TextArea.settings ctx.settings, TextArea.label (Copy.description l), TextArea.id (form.ids ++ "-description"), TextArea.value form.description, TextArea.onInput Description, TextArea.rows 2 ]
                , if form.ids == pageIds then
                    Select.view ZoneMsg
                        [ Select.label (Copy.Settings.zone l)
                        , Select.options (List.map (\name -> Select.option name name) (withOwn entry.timeZone form.zones))
                        , Select.settings ctx.settings
                        ]
                        form.zone

                  else
                    Html.text ""
                , Layout.row [ Layout.justifyEnd ] [ Button.view [ Button.settings ctx.settings, Button.onClick Save, Button.loading form.busy ] (Copy.saveNameAndDescription l) ]
                ]

             else
                [ Text.paragraph
                    (if entry.accessRole == Owner then
                        Copy.roleReads l

                     else if entry.description == "" then
                        Copy.sharedWithYou l

                     else
                        entry.description
                    )
                ]
            )
        , Select.view ColorMsg
            [ Select.settings ctx.settings
            , Select.label (Copy.color l)
            , Select.hint (Copy.colorHint l)
            , Select.options
                (List.map
                    (\( id, hex, name ) ->
                        Select.option id (Copy.colorName l name)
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
            (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry (GotAclChange (Ok ())) ]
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
                                    [ ListItem.leading (Avatar.view [ Avatar.settings ctx.settings, Avatar.size Theme.Small ] label)
                                    , ListItem.secondary rule.email
                                    , ListItem.trailing
                                        (if rule.email == me then
                                            [ Badge.view [ Badge.settings ctx.settings ] (Copy.ownerYou l) ]

                                         else
                                            [ SegmentedControl.view
                                                [ SegmentedControl.settings ctx.settings
                                                , SegmentedControl.options (roleOptions l)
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
                                [ Select.settings ctx.settings
                                , Select.label (Copy.addPerson l)
                                , Select.options candidates
                                , Select.creatable String.toLower
                                , Select.placeholder (Copy.nameOrEmail l)
                                ]
                                form.shareWith
                            ]
                        , SegmentedControl.view
                            [ SegmentedControl.settings ctx.settings
                            , SegmentedControl.options (List.take 3 (roleOptions l))
                            , SegmentedControl.selected form.shareRole
                            , SegmentedControl.onChange ShareRole
                            , SegmentedControl.label (Copy.access l)
                            ]
                        , Button.view [ Button.settings ctx.settings, Button.primary, Button.icon Icon.share, Button.onClick Share, Button.loading form.busy ] (Copy.share l)
                        ]
                   , case ( form.problem, form.invited, form.busy ) of
                        ( Just problem, _, _ ) ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] problem

                        ( Nothing, Just email, False ) ->
                            Alert.view [ Alert.tone Theme.Success, Alert.compact, Alert.polite, Alert.id "share-sent", Alert.settings ctx.settings ] (Copy.invited l email)

                        _ ->
                            Html.text ""
                   ]
            )
        ]
