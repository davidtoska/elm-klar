module Page.Security exposing (Model, Msg, enter, init, overlays, update, view)

{-| Security (screen 41, E2): the organisation's policy in sections that are saved separately
(password, second factor, sessions, allowed addresses), the impact line the server computes,
the domains with the TXT record to publish, and the live sessions of the members.
-}

import Api
import Api.Json as Json
import Ask
import Conflict
import Context exposing (Context, Out(..))
import Copy
import Copy.Security as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.CodeBlock as CodeBlock
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.TagInput as TagInput
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Security.Policy as Policy exposing (Draft, Policy)
import Route
import Time
import Transport
import Ui


type alias Domain =
    { id : Int
    , name : String
    , status : String
    , host : String
    , value : String
    }


type alias Live =
    { id : String
    , userName : String
    , ip : String
    , lastSeenAt : Time.Posix
    , current : Bool
    }


type alias Impact =
    { members : Int
    , without : Int
    , selfWithout : Bool
    }


type alias Model =
    { tenantId : Int
    , policy : Remote Policy
    , impact : Maybe Impact
    , domains : List Domain
    , sessions : List Live
    , minLength : String
    , graceDays : String
    , sessionHours : String
    , idleMinutes : String
    , requireMfa : Bool
    , ips : TagInput.State
    , newDomain : String
    , removing : Ask.State Domain
    , errors : Dict String String
    , conflict : Conflict.State Policy
    , busy : Bool
    , next : { domains : Maybe String, sessions : Maybe String }
    , keys : KlarApi.Keys
    }


type Msg
    = GotPolicy Int (Result Remote.Problem Policy)
    | GotImpact (Result Remote.Problem Impact)
    | GotDomains (Result Remote.Problem (List Domain))
    | GotSessions (Result Remote.Problem (List Live))
    | Retry
    | MinLength String
    | GraceDays String
    | SessionHours String
    | IdleMinutes String
    | RequireMfa Bool
    | IpsMsg TagInput.Msg
    | NewDomain String
    | Save String
    | Saved String (KlarApi.Reply Policy)
    | ConflictMsg Conflict.Msg
    | AddDomain
    | Verify Int
    | AskRemove Domain
    | RemoveMsg Ask.Msg
    | Revoke String
    | Acted (KlarApi.Reply ())


init : Model
init =
    { tenantId = 0
    , policy = Remote.NotAsked
    , impact = Nothing
    , domains = []
    , sessions = []
    , minLength = ""
    , graceDays = ""
    , sessionHours = ""
    , idleMinutes = ""
    , requireMfa = False
    , ips = TagInput.init "security-ips"
    , newDomain = ""
    , removing = Ask.init "security-domain-dialog"
    , errors = Dict.empty
    , conflict = Conflict.init "security-conflict"
    , busy = False
    , next = { domains = Nothing, sessions = Nothing }
    , keys = KlarApi.keys ""
    }


base : Int -> String -> String
base tenantId tail =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/" ++ tail


impactDecoder : Decoder Impact
impactDecoder =
    Decode.map3 Impact
        (Decode.field "members" Decode.int)
        (Decode.field "withoutMfa" Decode.int)
        (Decode.field "selfWithout" Decode.bool)


domainDecoder : Decoder Domain
domainDecoder =
    Decode.map5 Domain
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "status" Decode.string)
        (Decode.at [ "record", "host" ] Decode.string)
        (Decode.at [ "record", "value" ] Decode.string)


liveDecoder : Decoder Live
liveDecoder =
    Decode.map5 Live
        (Decode.field "id" Decode.string)
        (Decode.field "userName" Decode.string)
        (Decode.field "ip" Decode.string)
        (Decode.field "lastSeenAt" Json.momentOr)
        (Decode.field "current" Decode.bool)


get : Context -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get context path decoder =
    Transport.send (Settings.locale context.settings) (KlarApi.get path decoder)


fetchAll : Context -> Int -> Cmd Msg
fetchAll context id =
    Cmd.batch
        [ get context (base id "security") Policy.decoder (GotPolicy id)
        , get context (base id "security/impact") impactDecoder GotImpact
        , get context (base id "domains") (Decode.field "items" (Decode.list domainDecoder)) GotDomains
        , get context (base id "sessions") (Decode.field "items" (Decode.list liveDecoder)) GotSessions
        ]


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    let
        next =
            case ( model.tenantId == id, Remote.toMaybe model.policy ) of
                ( True, Just policy ) ->
                    fill (Settings.locale context.settings) policy { model | conflict = Conflict.close model.conflict, errors = Dict.empty }

                ( True, Nothing ) ->
                    model

                ( False, _ ) ->
                    { init | tenantId = id, keys = KlarApi.keys "" }
    in
    ( { next | policy = Remote.refresh next.policy }, fetchAll context id, [] )


draftOf : Model -> Draft
draftOf model =
    Draft model.minLength model.requireMfa model.graceDays model.sessionHours model.idleMinutes (TagInput.values model.ips)


fill : Locale -> Policy -> Model -> Model
fill locale policy model =
    writeDraft ((Policy.subject locale).draftOf policy) { model | policy = Remote.Loaded policy }


writeDraft : Draft -> Model -> Model
writeDraft draft model =
    { model
        | minLength = draft.minLength
        , graceDays = draft.graceDays
        , sessionHours = draft.sessionHours
        , idleMinutes = draft.idleMinutes
        , requireMfa = draft.requireMfa
        , ips = TagInput.setValues draft.ips model.ips
    }


failed : Locale -> Remote.Problem -> List Out
failed locale failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger (Api.message locale failure) ]


write : Context -> Model -> String -> String -> Maybe Encode.Value -> Decoder a -> (KlarApi.Reply a -> Msg) -> ( Model, Cmd Msg )
write context model method tail body decoder toMsg =
    Context.write context { method = method, url = base model.tenantId tail, body = body } decoder model.keys
        |> sending context model toMsg


sending : Context -> Model -> (KlarApi.Reply a -> Msg) -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply a) ) -> ( Model, Cmd Msg )
sending context model toMsg ( keys, request ) =
    ( { model | busy = True, keys = keys, errors = Dict.empty }, Transport.send (Settings.locale context.settings) request toMsg )


sectionBody : Model -> Int -> String -> Encode.Value
sectionBody model version section =
    let
        number text =
            Encode.int (Maybe.withDefault -1 (String.toInt (String.trim text)))

        fields =
            case section of
                "password" ->
                    [ ( "minPasswordLength", number model.minLength ) ]

                "mfa" ->
                    [ ( "requireMfa", Encode.bool model.requireMfa ), ( "mfaGraceDays", number model.graceDays ) ]

                "sessions" ->
                    [ ( "sessionHours", number model.sessionHours ), ( "idleMinutes", number model.idleMinutes ) ]

                _ ->
                    [ ( "allowedIps", Encode.list Encode.string (TagInput.values model.ips) ) ]
    in
    Encode.object (( "section", Encode.string section ) :: ( "version", Encode.int version ) :: fields)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        refresh m =
            ( m, fetchAll context m.tenantId, [] )
    in
    case msg of
        GotPolicy id (Ok policy) ->
            case ( id == model.tenantId, Remote.toMaybe model.policy ) of
                ( True, Just before ) ->
                    if draftOf model == (Policy.subject locale).draftOf before then
                        ( fill locale policy model, Cmd.none, [] )

                    else
                        -- what is written stays, with the version it was written against
                        ( { model | policy = Remote.Loaded before }, Cmd.none, [] )

                ( True, Nothing ) ->
                    ( fill locale policy model, Cmd.none, [] )

                ( False, _ ) ->
                    ( model, Cmd.none, [] )

        GotPolicy _ (Err failure) ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | policy = Remote.settle model.policy (Err failure) }, Cmd.none, [] )

        GotImpact (Ok impact) ->
            ( { model | impact = Just impact }, Cmd.none, [] )

        GotImpact (Err _) ->
            ( model, Cmd.none, [] )

        GotDomains (Ok list) ->
            moveFocus model.next.domains { model | domains = list, next = { domains = Nothing, sessions = model.next.sessions } }

        GotDomains (Err _) ->
            ( model, Cmd.none, [] )

        GotSessions (Ok list) ->
            moveFocus model.next.sessions { model | sessions = list, next = { domains = model.next.domains, sessions = Nothing } }

        GotSessions (Err _) ->
            ( model, Cmd.none, [] )

        Retry ->
            ( { model | policy = Remote.refresh model.policy }, fetchAll context model.tenantId, [] )

        MinLength text ->
            ( { model | minLength = text }, Cmd.none, [] )

        GraceDays text ->
            ( { model | graceDays = text }, Cmd.none, [] )

        SessionHours text ->
            ( { model | sessionHours = text }, Cmd.none, [] )

        IdleMinutes text ->
            ( { model | idleMinutes = text }, Cmd.none, [] )

        RequireMfa on ->
            ( { model | requireMfa = on }, Cmd.none, [] )

        IpsMsg inner ->
            let
                ( ips, cmd ) =
                    TagInput.update inner model.ips
            in
            ( { model | ips = ips }, Cmd.map IpsMsg cmd, [] )

        NewDomain text ->
            ( { model | newDomain = text }, Cmd.none, [] )

        Save section ->
            case model.policy of
                Remote.Loaded policy ->
                    let
                        ( next, cmd ) =
                            write context model "PUT" "security" (Just (sectionBody model policy.version section)) Policy.decoder (Saved section)
                    in
                    ( next, cmd, [] )

                _ ->
                    ( model, Cmd.none, [] )

        ConflictMsg inner ->
            case Conflict.update (Policy.subject locale) (draftOf model) inner model.conflict of
                ( conflict, cmd, Just ( latest, draft ) ) ->
                    ( writeDraft draft { model | conflict = conflict, policy = Remote.Loaded latest }, Cmd.map ConflictMsg cmd, [ FocusOn ("security-save-" ++ Policy.firstToSave locale latest draft) ] )

                ( conflict, cmd, Nothing ) ->
                    ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [] )

        Saved section reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                answered =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok policy ->
                    let
                        settled =
                            writeDraft (Policy.keepOthers locale section (Remote.toMaybe model.policy |> Maybe.withDefault policy) policy (draftOf model))
                                { answered | conflict = Conflict.close model.conflict, policy = Remote.Loaded policy }
                    in
                    ( settled
                    , Cmd.batch [ get context (base model.tenantId "security/impact") impactDecoder GotImpact ]
                    , [ Notify Theme.Success (Texts.saved locale), CheckSession ]
                    )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( answered, Cmd.none, [ SessionEnded ] )

                    else
                        case ( Remote.toMaybe model.policy, Api.changedMeanwhile Policy.decoder failure ) of
                            ( Just before, Just latest ) ->
                                ( { answered | conflict = Conflict.open before latest (Api.message locale failure) answered.conflict }, Cmd.none, [ FocusOn "security-conflict" ] )

                            _ ->
                                ( { answered | errors = KlarApi.fields failure }, Cmd.none, refused locale failure )

        AddDomain ->
            let
                ( next, cmd ) =
                    write context model "POST" "domains" (Just (Encode.object [ ( "name", Encode.string model.newDomain ) ])) (Decode.succeed ()) Acted
            in
            ( next, cmd, [] )

        Verify id ->
            let
                ( next, cmd ) =
                    -- the record is looked up each time it is asked for
                    Context.writeAnew context { method = "POST", url = base model.tenantId ("domains/" ++ String.fromInt id ++ "/verify"), body = Just (Encode.object []) } (Decode.succeed ()) model.keys
                        |> sending context model Acted
            in
            ( next, cmd, [] )

        AskRemove domain ->
            Ask.open ("domain-remove-" ++ String.fromInt domain.id) domain model.removing
                |> (\( removing, cmd ) -> ( { model | removing = removing }, Cmd.map RemoveMsg cmd, [] ))

        RemoveMsg inner ->
            case Ask.update inner model.removing of
                ( removing, cmd, Just domain ) ->
                    let
                        ( next, sent ) =
                            -- fresh keys: a domain that is taken away may be added again, by the same name
                            write context { model | keys = KlarApi.keys "", removing = removing, next = { domains = Just "security-new-domain", sessions = Nothing } } "DELETE" ("domains/" ++ String.fromInt domain.id) Nothing (Decode.succeed ()) Acted
                    in
                    ( next, Cmd.batch [ Cmd.map RemoveMsg cmd, sent ], [] )

                ( removing, cmd, Nothing ) ->
                    ( { model | removing = removing }, Cmd.map RemoveMsg cmd, [] )

        Revoke id ->
            let
                ( next, cmd ) =
                    write context { model | next = { domains = Nothing, sessions = Just (sessionAfter id model.sessions) } } "DELETE" ("sessions/" ++ id) Nothing (Decode.succeed ()) Acted
            in
            ( next, cmd, [] )

        Acted reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok () ->
                    refresh { settled | newDomain = "" }

                Err failure ->
                    let
                        errors =
                            KlarApi.fields failure
                    in
                    ( { settled | errors = errors, next = init.next }
                    , Cmd.none
                    , if Dict.isEmpty errors then
                        failed locale failure

                      else
                        refused locale failure
                    )


refused : Locale -> Remote.Problem -> List Out
refused locale =
    Context.refused locale
        [ ( "minPasswordLength", "security-min-length" )
        , ( "mfaGraceDays", "security-grace" )
        , ( "sessionHours", "security-hours" )
        , ( "idleMinutes", "security-idle" )
        , ( "allowedIps", "security-ips" )
        , ( "name", "security-new-domain" )
        ]


{-| The rows are drawn again without the one that was removed, and its button went with the focus: on to this element.
-}
moveFocus : Maybe String -> Model -> ( Model, Cmd Msg, List Out )
moveFocus target model =
    ( model, Cmd.none, Maybe.map (FocusOn >> List.singleton) target |> Maybe.withDefault [] )


{-| Where the focus goes when a session is ended: the button of the one after it, else of the one before, else the card.
-}
sessionAfter : String -> List Live -> String
sessionAfter id sessions =
    let
        others =
            List.filter (\s -> not s.current) sessions |> List.map .id

        after list =
            case list of
                first :: second :: rest ->
                    if first == id then
                        Just second

                    else
                        after (second :: rest)

                _ ->
                    Nothing
    in
    case ( after others, after (List.reverse others) ) of
        ( Just next, _ ) ->
            endId next

        ( Nothing, Just previous ) ->
            endId previous

        ( Nothing, Nothing ) ->
            "security-sessions-card"


endId : String -> String
endId id =
    "session-end-" ++ id


numberField : Context -> String -> String -> String -> Bool -> (String -> Msg) -> Model -> Html Msg
numberField context id label value enabled toMsg model =
    TextInput.view
        [ TextInput.id id
        , TextInput.label label
        , TextInput.value value
        , TextInput.inputMode "numeric"
        , TextInput.onInput toMsg
        , TextInput.errorMaybe (Dict.get (fieldKey id) model.errors)
        , TextInput.disabled (not enabled)
        , TextInput.settings context.settings
        ]


fieldKey : String -> String
fieldKey id =
    case id of
        "security-min-length" ->
            "minPasswordLength"

        "security-grace" ->
            "mfaGraceDays"

        "security-hours" ->
            "sessionHours"

        _ ->
            "idleMinutes"


saveButton : Context -> Model -> Bool -> String -> Html Msg
saveButton context model enabled section =
    Button.view
        [ Button.primary
        , Button.id ("security-save-" ++ section)
        , Button.loading model.busy
        , Button.disabled (not enabled)
        , Button.onClick (Save section)
        , Button.settings context.settings
        ]
        (Texts.save (Settings.locale context.settings))


sections : Context -> Model -> Bool -> List (Html Msg)
sections context model enabled =
    let
        locale =
            Settings.locale context.settings

        impactLine =
            case model.impact of
                Just impact ->
                    [ Layout.stack [ Layout.id "security-impact" ] [ Text.paragraph (Texts.impact locale impact.without impact.members) ] ]

                Nothing ->
                    []

        selfLine =
            if enabled && model.requireMfa && (Maybe.map .selfWithout model.impact |> Maybe.withDefault False) then
                [ Alert.view [ Alert.tone Theme.Warning, Alert.id "security-self", Alert.settings context.settings ]
                    (Texts.appliesToYou locale (String.toInt (String.trim model.graceDays) |> Maybe.withDefault 0))
                ]

            else
                []
    in
    [ Card.view [ Card.title (Texts.passwordTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ numberField context "security-min-length" (Texts.minLength locale) model.minLength enabled MinLength model
            , Layout.row [] [ saveButton context model enabled "password" ]
            ]
        ]
    , Card.view [ Card.title (Texts.mfaTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            (Switch.view
                [ Switch.id "security-require-mfa"
                , Switch.label (Texts.requireMfa locale)
                , Switch.checked model.requireMfa
                , Switch.onCheck RequireMfa
                , Switch.disabled (not enabled)
                , Switch.settings context.settings
                ]
                :: numberField context "security-grace" (Texts.gracedays locale) model.graceDays enabled GraceDays model
                :: impactLine
                ++ selfLine
                ++ [ Layout.row [] [ saveButton context model enabled "mfa" ] ]
            )
        ]
    , Card.view [ Card.title (Texts.sessionsRuleTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ numberField context "security-hours" (Texts.sessionHours locale) model.sessionHours enabled SessionHours model
            , numberField context "security-idle" (Texts.idleMinutes locale) model.idleMinutes enabled IdleMinutes model
            , Layout.row [] [ saveButton context model enabled "sessions" ]
            ]
        ]
    , Card.view [ Card.title (Texts.ipsTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ TagInput.view IpsMsg
                [ TagInput.label (Texts.allowedIps locale)
                , TagInput.hint (Texts.allowedIpsHint locale)
                , TagInput.errorMaybe (Dict.get "allowedIps" model.errors)
                , TagInput.disabled (not enabled)
                , TagInput.settings context.settings
                ]
                model.ips
            , Layout.row [] [ saveButton context model enabled "ips" ]
            ]
        ]
    ]


domainRow : Context -> Model -> Bool -> Domain -> Html Msg
domainRow context model manage d =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 2, Layout.id ("domain-" ++ String.fromInt d.id) ]
        ([ Layout.row [ Layout.gap 2, Layout.wrap ]
            [ Text.strong d.name
            , Text.caption (Texts.domainStatus locale d.status)
            ]
         ]
            ++ (if d.status == "verified" then
                    []

                else
                    [ Text.caption (Texts.txtHint locale)
                    , CodeBlock.view [ CodeBlock.settings context.settings ]
                        { id = "domain-record-" ++ String.fromInt d.id, label = Texts.colRecord locale, source = d.host ++ "  TXT  " ++ d.value }
                    ]
               )
            ++ (if manage then
                    [ Layout.row [ Layout.gap 2 ]
                        [ Button.view [ Button.secondary, Button.id ("domain-verify-" ++ String.fromInt d.id), Button.loading model.busy, Button.onClick (Verify d.id), Button.settings context.settings ] (Texts.verify locale)
                        , Button.view [ Button.secondary, Button.id ("domain-remove-" ++ String.fromInt d.id), Button.onClick (AskRemove d), Button.settings context.settings ] (Texts.remove locale)
                        ]
                    ]

                else
                    []
               )
        )


content : Context -> Model -> Policy -> List (Html Msg)
content context model _ =
    let
        locale =
            Settings.locale context.settings

        enabled =
            Context.canInTenant context "security.manage"

        manage =
            Context.canInTenant context "domain.manage"
    in
    (if enabled then
        []

     else
        [ Layout.stack [ Layout.id "security-readonly" ] [ Text.caption (Copy.readOnlyPage locale) ] ]
    )
        ++ Conflict.view context.settings ConflictMsg (Policy.subject locale) (draftOf model) model.conflict
        ++ sections context model enabled
        ++ [ Card.view [ Card.title (Texts.domainsTitle locale) ]
                [ Layout.stack [ Layout.gap 3, Layout.id "security-domains" ]
                    -- the domains in a stack of their own: the form under them keeps its place, and the focus, when one is added
                    (Layout.stack [ Layout.gap 3 ]
                        (if List.isEmpty model.domains then
                            [ Text.caption (Texts.noDomains locale) ]

                         else
                            List.map (domainRow context model manage) model.domains
                        )
                        :: (if manage then
                                [ Layout.row [ Layout.gap 2 ]
                                    [ TextInput.view
                                        [ TextInput.id "security-new-domain"
                                        , TextInput.label (Texts.domainName locale)
                                        , TextInput.value model.newDomain
                                        , TextInput.onInput NewDomain
                                        , TextInput.errorMaybe (Dict.get "name" model.errors)
                                        , TextInput.settings context.settings
                                        ]
                                    , Button.view [ Button.primary, Button.id "security-add-domain", Button.loading model.busy, Button.onClick AddDomain, Button.settings context.settings ] (Texts.addDomain locale)
                                    ]
                                ]

                            else
                                []
                           )
                    )
                ]
           , Card.view [ Card.title (Texts.sessionsTitle locale), Card.id "security-sessions-card" ]
                [ Layout.stack [ Layout.gap 2, Layout.id "security-sessions" ]
                    (if List.isEmpty model.sessions then
                        [ Text.caption (Texts.noSessions locale) ]

                     else
                        List.map
                            (\s ->
                                Layout.row [ Layout.gap 2, Layout.wrap ]
                                    ([ Text.strong s.userName, Text.caption s.ip, Text.caption (Settings.dateTime context.settings s.lastSeenAt) ]
                                        ++ (if s.current then
                                                [ Badge.view [ Badge.tone Theme.Info, Badge.settings context.settings ] (Texts.thisSession locale) ]

                                            else if Context.canInTenant context "session.revoke" then
                                                [ Button.view [ Button.secondary, Button.id (endId s.id), Button.onClick (Revoke s.id), Button.settings context.settings ] (Texts.revoke locale) ]

                                            else
                                                []
                                           )
                                    )
                            )
                            model.sessions
                    )
                ]
           ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    Ask.overlay context.settings RemoveMsg (\domain -> Texts.removeQuestion (Settings.locale context.settings) { name = domain.name, verified = domain.status == "verified" }) model.removing


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Texts.navSecurity locale, subtitle = "", actions = [ Button.view [ Button.secondary, Button.id "security-sso", Button.href (Link.internal (Route.href (Route.TenantSso model.tenantId))), Button.settings context.settings ] (Route.title locale (Route.TenantSso model.tenantId)) ] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.policy (content context model))
    }
