module Shell.Palette exposing (Action(..), Model, Msg, init, open, overlay, remember, shortcutKeys, update)

{-| The command palette (Ctrl+K): navigation and actions by permission, the records the search
finds (`CommandPalette.remote`, asked when the typing pauses and answered only if the text is
still the palette's), and the records opened last. A pasted organisation number, slug or email
gives an exact "Go to" hit that comes first, so one Enter lands on it.
-}

import Api.Search as Search exposing (Hit)
import Context exposing (Context, Out(..))
import Copy.Shell as Texts
import Klar.Api as KlarApi
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Locale as Locale
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Navigation
import Route exposing (Route)


type alias Model =
    { state : CommandPalette.State
    , hits : Remote (List Hit)
    , recent : List Hit
    }


type Msg
    = Inner CommandPalette.Msg
    | Got String (Result Remote.Problem Search.Answer)
    | Retry


{-| What a picked item asks of Main.
-}
type Action
    = GoTo String
    | OpenHit Hit
    | Choose String String
    | StopViewing


init : Model
init =
    { state = CommandPalette.init "palette", hits = Remote.NotAsked, recent = [] }


open : Model -> ( Model, Cmd Msg )
open model =
    let
        ( state, cmd ) =
            CommandPalette.open "" model.state
    in
    ( { model | state = state, hits = Remote.NotAsked }, Cmd.map Inner cmd )


{-| A record that was opened from the palette or the Search page, newest first, five at most.
-}
remember : Hit -> Model -> Model
remember hit model =
    { model | recent = hit :: List.filter (\other -> other.kind /= hit.kind || other.id /= hit.id) model.recent |> List.take 5 }


sameText : String -> Model -> Bool
sameText text model =
    text == CommandPalette.query model.state


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Inner inner ->
            let
                ( state, cmd ) =
                    CommandPalette.update inner model.state

                text =
                    CommandPalette.query state
            in
            if text /= CommandPalette.query model.state then
                if String.length text < 2 then
                    ( { model | state = state, hits = Remote.NotAsked }, Cmd.map Inner cmd, [] )

                else
                    ( { model | state = state, hits = Remote.Loading }
                    , Cmd.batch [ Cmd.map Inner cmd, Search.request locale text (Got text) ]
                    , []
                    )

            else
                ( { model | state = state }, Cmd.map Inner cmd, [] )

        Got asked result ->
            if not (sameText asked model) then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok answer ->
                        ( { model | hits = Remote.Loaded answer.hits }, Cmd.none, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | hits = Remote.Failed failure }, Cmd.none, [] )

        Retry ->
            let
                text =
                    CommandPalette.query model.state
            in
            ( { model | hits = Remote.Loading }, Search.request locale text (Got text), [] )


{-| The keys written next to the commands; the same list is what `Main` listens to.
-}
shortcutKeys : { dashboard : Shortcut.Keys, tenants : Shortcut.Keys, audit : Shortcut.Keys, settings : Shortcut.Keys, revenue : Shortcut.Keys }
shortcutKeys =
    let
        g key =
            Shortcut.sequence [ Shortcut.char 'g', Shortcut.char key ]
    in
    { dashboard = g 'd', tenants = g 't', audit = g 'a', settings = g 's', revenue = g 'r' }


type alias Entry =
    { route : Route
    , label : String
    , icon : Icon.Icon
    , keys : Maybe Shortcut.Keys
    }


entries : Context -> List Entry
entries context =
    let
        locale =
            Settings.locale context.settings

        entry route icon keys =
            { route = route, label = Route.title locale route, icon = icon, keys = keys }

        allowed permission =
            Context.can context permission
    in
    (case ( context.user.kind, context.tenantId ) of
        ( "staff", _ ) ->
            List.filterMap identity
                [ whenTrue (allowed "report.read") (entry Route.Home Icon.home (Just shortcutKeys.dashboard))
                , whenTrue (allowed "tenant.read") (entry Route.Tenants Icon.building (Just shortcutKeys.tenants))
                , whenTrue (allowed "flag.read") (entry Route.Flags Icon.flag Nothing)
                , whenTrue (allowed "flag.read") (entry Route.Rollouts Icon.layers Nothing)
                , whenTrue (allowed "delivery.read") (entry Route.Deliveries Icon.send Nothing)
                , whenTrue (allowed "delivery.read") (entry Route.Events Icon.list Nothing)
                , whenTrue (allowed "invoice.read") (entry Route.Invoices Icon.fileText Nothing)
                , Just (entry Route.Plans Icon.creditCard Nothing)
                , whenTrue (allowed "audit.read") (entry Route.Impersonations Icon.eye Nothing)
                , whenTrue (allowed "audit.read") (entry Route.Audit Icon.history (Just shortcutKeys.audit))
                , whenTrue (allowed "report.read") (entry Route.ReportRevenue Icon.barChart (Just shortcutKeys.revenue))
                , whenTrue (allowed "report.read") (entry Route.ReportUsage Icon.activity Nothing)
                , whenTrue (allowed "delivery.read") (entry Route.Outbox Icon.mail Nothing)
                , whenTrue (allowed "staff.read") (entry Route.Staff Icon.users Nothing)
                , whenTrue (allowed "platform.settings") (entry Route.PlatformSettings Icon.sliders Nothing)
                ]
                ++ (case context.place of
                        Just place ->
                            List.map
                                (\( route, icon ) ->
                                    { route = route, label = ofPlace place (Route.title locale route), icon = icon, keys = Nothing }
                                )
                                (Navigation.tenantPages (Context.canInTenant context) place.id
                                    ++ (if Context.canInTenant context "security.read" then
                                            [ ( Route.TenantSso place.id, Icon.key ) ]

                                        else
                                            []
                                       )
                                )

                        Nothing ->
                            []
                   )

        ( _, Just id ) ->
            entry Route.Home Icon.home (Just shortcutKeys.dashboard)
                :: List.map
                    (\( route, icon ) ->
                        entry route
                            icon
                            (if route == Route.TenantAudit id then
                                Just shortcutKeys.audit

                             else
                                Nothing
                            )
                    )
                    (Navigation.tenantPages allowed id)
                ++ List.filterMap identity
                    [ whenTrue (allowed "security.read") (entry (Route.TenantSso id) Icon.key Nothing)
                    , Just (entry Route.Plans Icon.creditCard Nothing)
                    ]

        _ ->
            []
    )
        ++ List.filterMap identity
            [ whenTrue (not context.viewing) (entry Route.Profile Icon.user Nothing)
            , Just (entry Route.Appearance Icon.settings (Just shortcutKeys.settings))
            , Just (entry Route.Search Icon.search Nothing)
            ]


{-| A page of the organisation a staff member has open, said with its name: "Billing - Nordlys".
-}
ofPlace : Context.Place -> String -> String
ofPlace place label =
    if String.isEmpty place.name then
        label

    else
        label ++ " - " ++ place.name


whenTrue : Bool -> a -> Maybe a
whenTrue condition value =
    if condition then
        Just value

    else
        Nothing


hitItem : Context -> (Action -> msg) -> Hit -> CommandPalette.Item msg
hitItem context run hit =
    CommandPalette.item hit.label (run (OpenHit hit))
        |> CommandPalette.withDescription (Texts.hitKind (Settings.locale context.settings) hit.kind ++ ": " ++ hit.description)
        |> CommandPalette.withIcon
            (if hit.kind == "member" then
                Icon.user

             else
                Icon.building
            )
        |> CommandPalette.withId (hit.kind ++ "-" ++ String.fromInt hit.id)


overlay : Context -> (Msg -> msg) -> (Action -> msg) -> Model -> Overlay msg
overlay context toMsg run model =
    let
        locale =
            Settings.locale context.settings

        navigation =
            List.map
                (\entry ->
                    CommandPalette.item entry.label (run (GoTo (Route.href entry.route)))
                        |> CommandPalette.withIcon entry.icon
                        |> withKeys entry.keys
                )
                (entries context)

        actions =
            List.filterMap identity
                [ whenTrue (Context.can context "tenant.create" && context.user.kind == "staff")
                    (CommandPalette.item (Texts.newTenant locale) (run (GoTo (Route.href Route.TenantNew)))
                        |> CommandPalette.withIcon Icon.plus
                        |> CommandPalette.withKeywords [ "create", "add", "opprett" ]
                    )
                , case context.tenantId of
                    Just id ->
                        whenTrue (Context.can context "member.invite" && context.user.kind == "member")
                            (CommandPalette.item (Texts.inviteMembers locale) (run (GoTo (Route.href (Route.TenantInviteNew id))))
                                |> CommandPalette.withIcon Icon.userPlus
                                |> CommandPalette.withKeywords [ "invite", "add", "inviter" ]
                            )

                    Nothing ->
                        Nothing
                , whenTrue context.viewing
                    (CommandPalette.item (Texts.stopViewing locale) (run StopViewing)
                        |> CommandPalette.withIcon Icon.logOut
                    )
                , -- the server keeps no preference during a support view (see `Page.Appearance`)
                  whenTrue (not context.viewing)
                    (CommandPalette.item (Texts.switchLanguage locale)
                        (run
                            (Choose "locale"
                                (if locale == Locale.en then
                                    "nb"

                                 else
                                    "en"
                                )
                            )
                        )
                        |> CommandPalette.withIcon Icon.globe
                        |> CommandPalette.withKeywords [ "language", "norwegian", "english", "norsk", "språk" ]
                    )
                , whenTrue (not context.viewing)
                    (CommandPalette.item (Texts.toggleDark locale)
                        (run
                            (Choose "mode"
                                (if Settings.mode context.settings == Theme.Dark then
                                    "light"

                                 else
                                    "dark"
                                )
                            )
                        )
                        |> CommandPalette.withIcon Icon.moon
                        |> CommandPalette.withKeywords [ "theme", "light", "mode", "mørk", "lys" ]
                    )
                ]

        navigationSection =
            CommandPalette.section (Texts.paletteNavigation locale) navigation

        actionsSection =
            CommandPalette.section (Texts.paletteActions locale) actions

        records =
            CommandPalette.remote (Texts.paletteRecords locale) (Remote.map (List.map (hitItem context run)) model.hits)
                |> CommandPalette.onRetry (toMsg Retry)
                |> CommandPalette.withEmptyText (Texts.paletteEmpty locale)

        exactFirst =
            case Remote.toMaybe model.hits of
                Just (hit :: _) ->
                    hit.exact

                _ ->
                    False
    in
    CommandPalette.view (\inner -> toMsg (Inner inner))
        [ CommandPalette.sections
            (if exactFirst then
                [ records, navigationSection, actionsSection ]

             else
                [ navigationSection, actionsSection, records ]
            )
        , CommandPalette.recent (List.map (hitItem context run) model.recent)
        , CommandPalette.placeholder (Texts.palettePlaceholder locale)
        , CommandPalette.ariaLabel (Texts.paletteLabel locale)
        , CommandPalette.emptyText (Texts.paletteEmpty locale)
        , CommandPalette.settings context.settings
        ]
        model.state


withKeys : Maybe Shortcut.Keys -> CommandPalette.Item msg -> CommandPalette.Item msg
withKeys keys item =
    case keys of
        Just value ->
            CommandPalette.withShortcut value item

        Nothing ->
            item
