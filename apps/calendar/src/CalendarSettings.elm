module CalendarSettings exposing (Model, Msg(..), again, close, init, initPage, isOpen, openNew, openPage, openSettings, overlaysPage, shows, update, view, viewPage)

{-| The calendar dialog: a new calendar, or the settings of one (name, color, export)
and, for its owner, who it is shared with.

The page of a calendar (N19b) has the same form, with the time zone as well; its ids start with
"calendar-page", because the dialog can be opened on top of it.

The dialog keeps its own form. What it cannot do alone (ask for a confirmation to
delete, reload the lists, replace a list entry) it hands to `Main` as an `Out`.

-}

import Api exposing (AclRule)
import Api.EventEdit
import CalendarSettings.Sharing as Sharing
import CalendarSettings.Stop as Stop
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
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Color as Color
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Problem, Remote(..))
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Queue
import Ui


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
    , stop : Stop.Model
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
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
    | GotZones (Result Problem (List String))
    | GotColorSaved (Result Problem CalendarEntry)
    | Save
    | GotCreated (KlarApi.Reply String)
    | GotSaved (Result Problem ())
    | GotAcl (Result Problem (List AclRule))
    | ShareWithMsg (Select.Msg String)
    | ShareRole String
    | Share
    | ChangeRole AclRule String
    | AskStop Stop.Person
    | StopMsg Stop.Msg
    | Focused
    | GotShared (KlarApi.Reply ())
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
        Select.init (shareWithId ids)
    , shareRole = "reader"
    , invited = Nothing
    , problem = Nothing
    , busy = False
    , export = Nothing
    }


shareWithId : String -> String
shareWithId ids =
    if ids == dialogIds then
        "share-with"

    else
        ids ++ "-share-with"


init : String -> Model
init seed =
    { modal = Modal.init "calendar-settings"
    , form = emptyForm dialogIds
    , discard = Discard.init "calendar-discard"
    , stop = Stop.init dialogIds
    , keys = KlarApi.keys (seed ++ "-calendar-settings")
    , openings = KlarApi.keys (seed ++ "-calendar-dialog")
    }


{-| The form on the page of a calendar.
-}
initPage : String -> Model
initPage seed =
    { modal = Modal.init "calendar-page-dialog"
    , form = emptyForm pageIds
    , discard = Discard.init "calendar-page-discard"
    , stop = Stop.init pageIds
    , keys = KlarApi.keys (seed ++ "-calendar-page")
    , openings = KlarApi.keys (seed ++ "-calendar-page-dialog")
    }


{-| The same with an empty form; the keys of the writes go on.
-}
again : Model -> Model
again model =
    let
        fresh =
            initPage ""
    in
    { fresh | keys = model.keys, openings = model.openings }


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

        ( openings, keys ) =
            KlarApi.newKeys model.openings
    in
    ( { model | modal = modal, openings = openings, keys = keys, form = emptyForm dialogIds }, Cmd.map ModalMsg cmd )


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

                            ( keys, cmd ) =
                                Api.createCalendarOnce calendar GotCreated model.keys
                        in
                        ( { next | keys = keys }, cmd, [] )

        GotCreated reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.modal
                    in
                    ( { model | modal = modal, form = emptyForm form.ids, keys = keys }
                    , Cmd.map ModalMsg cmd
                    , [ Notify Theme.Success (Copy.created l (String.trim form.name)), Reload ]
                    )

                ( keys, Err problem ) ->
                    updateForm (\f -> { f | busy = False, problem = Just (Api.message l problem) }) { model | keys = keys }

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

                        -- The server answers an invitation that waits already with that one, and tells nobody again.
                        ( keys, cmd ) =
                            Api.connectionWriteAnew "collaboration/share" body (Decode.succeed ()) GotShared model.keys
                    in
                    ( { model | form = { form | busy = True, invited = Just email, problem = Nothing }, keys = keys }, cmd, [] )

                _ ->
                    updateForm (\f -> { f | problem = Just (Copy.choosePerson l) }) model

        ChangeRole rule role ->
            case form.entry of
                Just entry ->
                    ( model, Api.aclInsert entry.id { email = rule.email, role = Gcal.accessRoleFromString role } (GotAclChange << Result.map (\_ -> ())), [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        AskStop person ->
            Stop.ask person model.stop |> (\( stop, cmd ) -> ( { model | stop = stop }, Cmd.map StopMsg cmd, [] ))

        StopMsg inner ->
            case Stop.update (Maybe.map .id form.entry |> Maybe.withDefault "") inner model.stop of
                ( stop, cmd, Nothing ) ->
                    ( { model | stop = stop }, Cmd.map StopMsg cmd, [] )

                ( stop, cmd, Just person ) ->
                    ( { model | stop = stop, form = { form | acl = Remote.map (List.filter (\rule -> rule.id /= person.ruleId)) form.acl } }
                    , Cmd.batch [ Cmd.map StopMsg cmd, Klar.focus (afterStop ctx person form) Focused ]
                    , [ Notify Theme.Success (Copy.stopped l person.name), Reload ]
                    )

        Focused ->
            ( model, Cmd.none, [] )

        GotShared reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            accessChanged ctx result { model | keys = keys }

        GotAclChange result ->
            accessChanged ctx result model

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


{-| Who has access was changed, or somebody was invited: the list is asked for again.
-}
accessChanged : Context -> Result Problem () -> Model -> ( Model, Cmd Msg, List Out )
accessChanged ctx result ({ form } as model) =
    case ( result, form.entry ) of
        ( Ok (), Just entry ) ->
            ( { model | form = { form | busy = False, shareWith = Select.clear form.shareWith } }
            , Api.aclList entry.id GotAcl
            , []
            )

        ( Ok (), Nothing ) ->
            ( model, Cmd.none, [] )

        ( Err problem, _ ) ->
            updateForm (\f -> { f | busy = False, problem = Just (Api.message (Context.locale ctx) problem) }) model


{-| The button that was pressed goes with its row: the focus goes to the next person's, or else to the field
for one more.
-}
afterStop : Context -> Stop.Person -> Form -> String
afterStop ctx person form =
    Remote.withDefault [] form.acl
        |> List.map .email
        |> List.filter ((/=) ctx.user.email)
        |> Queue.onward identity { open = Nothing, answered = [ person.email ] } ((/=) person.email)
        |> Maybe.map (Stop.buttonId form.ids)
        |> Maybe.withDefault (shareWithId form.ids)


withNoOut : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
withNoOut ( model, cmd ) =
    ( model, cmd, [] )



-- VIEW


view : Context -> Model -> List (Overlay Msg)
view ctx model =
    [ viewDialog ctx model, Discard.view ctx model.discard |> Overlay.map DiscardMsg, Stop.view ctx model.stop |> Overlay.map StopMsg ]


{-| The question the page's form can ask, for `AppShell.overlays`.
-}
overlaysPage : Context -> Model -> List (Overlay Msg)
overlaysPage ctx model =
    [ Stop.view ctx model.stop |> Overlay.map StopMsg ]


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
            Sharing.view ctx { retry = GotAclChange (Ok ()), changeRole = ChangeRole, stop = AskStop, person = ShareWithMsg, role = ShareRole, share = Share } form

          else
            Html.text ""
        , Text.caption (Copy.calendarId l entry.id)
        ]
