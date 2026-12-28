module Page.Admin.Organization exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| The organisation (screen 25, N19b), for an administrator: the sites (a new one, and the
name, address, time zone and holiday country of each), and the defaults that apply to everybody.
-}

import Api
import Api.EventEdit
import Api.Organization as Organization exposing (Organization, Site)
import Context exposing (Context, Out(..))
import Copy.Settings as Copy
import Discard
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.Theme as Theme
import Page.People.HourRows as HourRows
import Page.People.Hours as Hours



-- THE TWO FORMS


type alias Fields =
    { speedy : Form.Field Bool, hours : Form.Field (Form.Rows HourRows.Fields) }


type alias Values =
    { speedy : Bool, hours : List HourRows.Values }


form : Form.Form () Fields Values
form =
    Spec.define "organization" Fields Values
        |> Spec.with (Spec.toggle "Speedy meetings" |> Spec.label Copy.speedy |> Spec.serverKey "speedyMeetings")
        |> Spec.with (HourRows.spec "workingHours" |> Spec.atLeast 1)
        |> Spec.build


fill : Organization -> Form.State () -> Form.State ()
fill org state =
    let
        f =
            Form.fields form
    in
    state
        |> Form.set f.speedy org.speedy
        |> Form.fillRows f.hours HourRows.put org.hours
        |> Form.markClean


type alias SiteFields =
    { name : Form.Field String, city : Form.Field String, address : Form.Field String, zone : Form.Field (Maybe String), country : Form.Field (Maybe String) }


type alias SiteValues =
    { name : String, city : Maybe String, address : Maybe String, zone : String, country : String }


siteForm : Form.Form () SiteFields SiteValues
siteForm =
    Spec.define "site" SiteFields SiteValues
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.siteName |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.text "City" |> Spec.label Copy.city |> Spec.serverKey "city")
        |> Spec.with (Spec.text "Address" |> Spec.label Copy.address |> Spec.serverKey "address")
        |> Spec.with (Spec.choice Ids.string "Time zone" |> Spec.label Copy.zone |> Spec.required |> Spec.serverKey "zone")
        |> Spec.with (Spec.choice Ids.string "Holiday country" |> Spec.label Copy.country |> Spec.required |> Spec.serverKey "country")
        |> Spec.build


siteFields : SiteFields
siteFields =
    Form.fields siteForm


fillSite : Site -> Form.State ()
fillSite site =
    Form.init siteForm
        |> Form.set siteFields.name site.name
        |> Form.set siteFields.city site.city
        |> Form.set siteFields.address site.address
        |> Form.set siteFields.zone (Just site.zone)
        |> Form.set siteFields.country (chosen site.country)
        |> Form.markClean


chosen : String -> Maybe String
chosen key =
    if key == "" then
        Nothing

    else
        Just key


{-| A site that is not made yet: without an id. It is most often on the clock of the one who makes it.
-}
newSite : String -> Site
newSite zone =
    { id = "", name = "", city = "", zone = zone, country = "", address = "", version = 0 }


isNew : Site -> Bool
isNew site =
    site.id == ""



-- MODEL


type alias Model =
    { org : Remote Organization
    , form : Form.State ()
    , elsewhere : Maybe Organization
    , siteSaved : Maybe String
    , sites : Remote (List Site)
    , zones : Remote (List String)
    , modal : Modal.State
    , discard : Discard.Model
    , editing : Maybe Site
    , siteForm : Form.State ()
    , siteElsewhere : Bool
    , keys : KlarApi.Keys
    , siteKeys : KlarApi.Keys
    , siteOpenings : KlarApi.Keys
    }


type Msg
    = GotOrg (Result Problem Organization)
    | GotSites (Result Problem (List Site))
    | GotZones (Result Problem (List String))
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Organization)
    | ShowSaved Organization
    | Edit Site
    | ModalMsg Modal.Msg
    | CloseAsked
    | DiscardMsg Discard.Msg
    | SiteFormMsg Form.Msg
    | SaveSite
    | SavedSite Submission.Ticket (KlarApi.Reply Site)
    | ShowSavedSite Site
    | SiteSavedSeen
    | Told
    | Retry


init : String -> Model
init seed =
    { org = Remote.NotAsked
    , form = Form.init form
    , elsewhere = Nothing
    , siteSaved = Nothing
    , sites = Remote.NotAsked
    , zones = Remote.NotAsked
    , modal = Modal.init "site-dialog"
    , discard = Discard.init "site-discard"
    , editing = Nothing
    , siteForm = Form.init siteForm
    , siteElsewhere = False
    , keys = KlarApi.keys (seed ++ "-organization")
    , siteKeys = KlarApi.keys (seed ++ "-site")
    , siteOpenings = KlarApi.keys (seed ++ "-site-dialog")
    }


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


enter : Model -> ( Model, Cmd Msg )
enter model =
    ( { model | org = Remote.refresh model.org, sites = Remote.refresh model.sites, zones = Remote.refresh model.zones }
    , Cmd.batch [ Organization.fetch GotOrg, Organization.sites GotSites, Api.EventEdit.zones GotZones ]
    )


settled : Result Problem a -> Remote a -> Remote a
settled result remote =
    Remote.settle remote result


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        GotOrg result ->
            let
                next =
                    { model | org = settled result model.org }
            in
            case result of
                Ok org ->
                    ( if isDirty model then
                        next

                      else
                        { next | form = fill org model.form, elsewhere = Nothing }
                    , Cmd.none
                    , []
                    )

                Err failure ->
                    ( next, Cmd.none, lost failure )

        GotSites result ->
            ( { model | sites = settled result model.sites }, Cmd.none, [] )

        GotZones result ->
            ( { model | zones = settled result model.zones }, Cmd.none, [] )

        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, [] ))

        Save ->
            let
                attempt =
                    Form.submit l form model.form
            in
            case ( attempt.request, Remote.toMaybe model.org ) of
                ( Just request, Just org ) ->
                    let
                        ( keys, cmd ) =
                            Api.write
                                (Organization.save { hours = List.map HourRows.hourOf request.values.hours, speedy = request.values.speedy, version = org.version })
                                (Saved request.ticket)
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                elsewhere =
                    Hours.stored Organization.decoder result

                ( state, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Copy.saved l) result |> Result.mapError (Hours.refused (elsewhere /= Nothing) l)) form model.form

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok org ->
                    ( { next | org = Remote.Loaded org, elsewhere = Nothing }, Cmd.map FormMsg cmd, [ SettingsChanged ] )

                Err failure ->
                    case elsewhere of
                        Just org ->
                            ( { next | org = Remote.Loaded org, elsewhere = Just org }, Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "organization-elsewhere" Told ], [] )

                        Nothing ->
                            ( next, Cmd.map FormMsg cmd, lost failure )

        ShowSaved org ->
            ( { model | form = fill org (Form.init form), elsewhere = Nothing }, Cmd.map FormMsg (Form.focus (Form.fields form).speedy), [] )

        Edit site ->
            let
                ( modal, cmd ) =
                    Modal.open (editId site) model.modal

                ( openings, keys ) =
                    KlarApi.newKeys model.siteOpenings
            in
            ( { model | siteOpenings = openings, siteKeys = keys, modal = modal, editing = Just site, siteForm = fillSite site, siteElsewhere = False, siteSaved = Nothing }, Cmd.map ModalMsg cmd, [] )

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] ))

        CloseAsked ->
            if Form.isDirty model.siteForm then
                Discard.ask model.modal model.discard |> (\( discard, cmd ) -> ( { model | discard = discard }, Cmd.map DiscardMsg cmd, [] ))

            else
                Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] ))

        DiscardMsg inner ->
            case Discard.update inner model.discard of
                ( discard, _, True ) ->
                    Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal, discard = discard }, Cmd.map ModalMsg cmd, [] ))

                ( discard, cmd, False ) ->
                    ( { model | discard = discard }, Cmd.map DiscardMsg cmd, [] )

        SiteFormMsg inner ->
            Form.update siteForm inner model.siteForm |> (\( state, cmd ) -> ( { model | siteForm = state }, Cmd.map SiteFormMsg cmd, [] ))

        SaveSite ->
            let
                attempt =
                    Form.submit l siteForm model.siteForm
            in
            case ( attempt.request, model.editing ) of
                ( Just request, Just site ) ->
                    let
                        ( keys, cmd ) =
                            Api.write
                                ((if isNew site then
                                    Organization.addSite

                                  else
                                    Organization.saveSite
                                 )
                                    (typed request.values site)
                                )
                                (SavedSite request.ticket)
                                model.siteKeys
                    in
                    ( { model | siteForm = attempt.state, siteKeys = keys }, Cmd.batch [ Cmd.map SiteFormMsg attempt.cmd, cmd ], [] )

                _ ->
                    ( { model | siteForm = attempt.state }, Cmd.map SiteFormMsg attempt.cmd, [] )

        SavedSite ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.siteKeys

                elsewhere =
                    Hours.stored Organization.siteDecoder result

                ( state, cmd ) =
                    Form.finish ticket (Result.map (\site -> Copy.siteSaved l site.name) result |> Result.mapError (Hours.refused (elsewhere /= Nothing) l)) siteForm model.siteForm

                next =
                    { model | siteForm = state, siteKeys = keys }
            in
            case result of
                Ok site ->
                    let
                        ( modal, closing ) =
                            Modal.close model.modal
                    in
                    ( { next | modal = modal, siteSaved = Just site.name } |> replace site
                    , Cmd.batch [ Cmd.map SiteFormMsg cmd, Cmd.map ModalMsg closing ]
                    , [ SettingsChanged ]
                    )

                Err failure ->
                    case elsewhere of
                        Just site ->
                            ( { next | editing = Just site, siteElsewhere = True } |> replace site, Cmd.batch [ Cmd.map SiteFormMsg cmd, Klar.focus "site-elsewhere" Told ], [] )

                        Nothing ->
                            ( next, Cmd.map SiteFormMsg cmd, lost failure )

        ShowSavedSite site ->
            ( { model | siteForm = fillSite site, siteElsewhere = False }, Cmd.map SiteFormMsg (Form.focus siteFields.zone), [] )

        SiteSavedSeen ->
            ( { model | siteSaved = Nothing }, Cmd.none, [] )

        Told ->
            ( model, Cmd.none, [] )

        Retry ->
            enter model |> (\( next, cmd ) -> ( next, cmd, [] ))


typed : SiteValues -> Site -> Site
typed values site =
    { site
        | name = values.name
        , city = Maybe.withDefault "" values.city
        , address = Maybe.withDefault "" values.address
        , zone = values.zone
        , country = values.country
    }


{-| In the list by its name, a new one among them.
-}
replace : Site -> Model -> Model
replace site model =
    { model | sites = Remote.map (List.filter (\s -> s.id /= site.id) >> (::) site >> List.sortBy (.name >> String.toLower)) model.sites }


lost : Problem -> List Out
lost failure =
    if KlarApi.sessionEnded failure then
        [ SessionLost ]

    else
        []


{-| The button that opened the dialog gets the focus back.
-}
editId : Site -> String
editId site =
    if isNew site then
        newSiteId

    else
        "site-edit-" ++ site.id


newSiteId : String
newSiteId =
    "site-new"



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx

        remote id =
            [ RemoteView.onRetry Retry, RemoteView.settings ctx.settings, RemoteView.id id ]
    in
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view [ PageHeader.title (Copy.organization l), PageHeader.subtitle (Copy.organizationSubtitle l) ]
        , Card.view
            [ Card.title (Copy.sites l)
            , Card.subtitle (Copy.siteHelp l)
            , Card.headingLevel 2
            , Card.actions [ Button.view [ Button.id newSiteId, Button.icon Icon.plus, Button.onClick (Edit (newSite ctx.zoneName)), Button.settings ctx.settings ] (Copy.addSite l) ]
            ]
            (RemoteView.view (remote "organization-sites")
                model.sites
                (\sites ->
                    [ siteNotice ctx l model
                    , if List.isEmpty sites then
                        EmptyState.view [ EmptyState.compact, EmptyState.headingLevel 3, EmptyState.icon Icon.building, EmptyState.title (Copy.noSites l), EmptyState.description (Copy.noSitesHelp l), EmptyState.settings ctx.settings ]

                      else
                        ListItem.list [ ListItem.ariaLabel (Copy.sites l), ListItem.settings ctx.settings ] (List.map (siteRow ctx l) sites)
                    ]
                )
            )
        , Card.view [ Card.title (Copy.defaults l), Card.subtitle (Copy.defaultsHelp l), Card.headingLevel 2 ]
            (RemoteView.view (remote "organization-defaults") model.org (\_ -> [ defaults ctx l model ]))
        ]


{-| On the page and not as a toast: a toast in the corner covers the Save button of the defaults.
-}
siteNotice : Context -> Locale -> Model -> Html Msg
siteNotice ctx l model =
    case model.siteSaved of
        Just name ->
            Alert.view [ Alert.tone Theme.Success, Alert.compact, Alert.polite, Alert.id "site-saved", Alert.onDismiss SiteSavedSeen, Alert.settings ctx.settings ] (Copy.siteSaved l name)

        Nothing ->
            Html.text ""


siteRow : Context -> Locale -> Site -> Html Msg
siteRow ctx l site =
    ListItem.view
        [ ListItem.icon Icon.building
        , ListItem.secondary (String.join " · " (List.filter ((/=) "") [ Copy.countryLabel l site.country, site.zone, site.address ]))
        , ListItem.trailing [ Button.iconOnly [ Button.ghost, Button.id (editId site), Button.onClick (Edit site), Button.settings ctx.settings ] Icon.edit (Copy.editSite l site.name) ]
        ]
        site.name


defaults : Context -> Locale -> Model -> Html Msg
defaults ctx l model =
    let
        f =
            Form.fields form

        v =
            Form.bind l FormMsg form model.form
    in
    FormLayout.view [ FormLayout.id "organization-form", FormLayout.onSubmit Save, FormLayout.settings ctx.settings ]
        ([ case model.elsewhere of
            Just org ->
                Alert.view
                    [ Alert.tone Theme.Warning
                    , Alert.id "organization-elsewhere"
                    , Alert.settings ctx.settings
                    , Alert.actions [ Button.view [ Button.id "organization-show-saved", Button.onClick (ShowSaved org), Button.settings ctx.settings ] (Copy.showSaved l) ]
                    ]
                    (Copy.changedElsewhere l)

            Nothing ->
                Html.text ""
         , Form.summary v
         , Form.switch v f.speedy [ Switch.hint (Copy.speedyHelp l) ]
         , Text.heading (Copy.companyHours l)
         ]
            ++ HourRows.view ctx v f.hours model.form
            ++ [ FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                    , Button.view [ Button.primary, Button.submit, Button.id "organization-save", Button.settings ctx.settings ] (Copy.save l)
                    ]
               ]
        )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model.editing of
        Nothing ->
            []

        Just site ->
            let
                l =
                    Context.locale ctx

                v =
                    Form.bind l SiteFormMsg siteForm model.siteForm
            in
            [ Modal.view ModalMsg
                [ Modal.settings ctx.settings, Modal.onRequestClose CloseAsked ]
                model.modal
                (if isNew site then
                    Copy.addSite l

                 else
                    Copy.editSite l site.name
                )
                [ FormLayout.view [ FormLayout.id "site-form", FormLayout.onSubmit SaveSite, FormLayout.settings ctx.settings ]
                    [ if model.siteElsewhere then
                        Alert.view
                            [ Alert.tone Theme.Warning
                            , Alert.id "site-elsewhere"
                            , Alert.settings ctx.settings
                            , Alert.actions [ Button.view [ Button.id "site-show-saved", Button.onClick (ShowSavedSite site), Button.settings ctx.settings ] (Copy.showSaved l) ]
                            ]
                            (Copy.changedElsewhere l)

                      else
                        Html.text ""
                    , Form.summary v
                    , Form.textInput v siteFields.name []
                    , FormLayout.grid 2 [ Form.textInput v siteFields.city [], Form.textInput v siteFields.address [] ]
                    , Form.select v siteFields.zone (Remote.map (List.map (\name -> Select.option name name)) model.zones) []
                    , Form.select v siteFields.country (Remote.Loaded (List.map (\code -> Select.option code (Copy.countryLabel l code)) [ "NO", "SE", "GB", "US" ])) [ Select.hint (Copy.siteHelp l) ]
                    , FormLayout.actions
                        [ Submission.view [ FormLayout.onRetry SaveSite, FormLayout.settings ctx.settings ] (Form.submission model.siteForm)
                        , Button.view [ Button.primary, Button.submit, Button.id "site-save", Button.settings ctx.settings ] (Copy.save l)
                        ]
                    ]
                ]
            , Discard.view ctx model.discard |> Overlay.map DiscardMsg
            ]
