module Page.Security exposing (Model, Msg, enter, init, update, view)

{-| Security (screen 41, E2): the organisation's policy in sections that are saved separately
(password, second factor, sessions, allowed addresses), the impact line the server computes,
the domains with the TXT record to publish, and the live sessions of the members.
-}

import Api
import Api.Json as Json
import Context exposing (Context, Out(..))
import Copy.Security as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Card as Card
import Klar.CodeBlock as CodeBlock
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.TagInput as TagInput
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import Time
import Ui


type alias Policy =
    { minLength : Int
    , requireMfa : Bool
    , graceDays : Int
    , sessionHours : Int
    , idleMinutes : Int
    , ips : List String
    , version : Int
    }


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
    }


type alias Impact =
    { members : Int
    , without : Int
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
    , errors : Dict String String
    , busy : Bool
    , keys : Api.Keys
    }


type Msg
    = GotPolicy Int (Result Api.Failure Policy)
    | GotImpact (Result Api.Failure Impact)
    | GotDomains (Result Api.Failure (List Domain))
    | GotSessions (Result Api.Failure (List Live))
    | Retry
    | MinLength String
    | GraceDays String
    | SessionHours String
    | IdleMinutes String
    | RequireMfa Bool
    | IpsMsg TagInput.Msg
    | NewDomain String
    | Save String
    | Saved (Result Api.Failure Policy)
    | AddDomain
    | Verify Int
    | Remove Int
    | Revoke String
    | Acted (Result Api.Failure ())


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
    , errors = Dict.empty
    , busy = False
    , keys = Api.initKeys "security"
    }


base : Int -> String -> String
base tenantId tail =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/" ++ tail


policyDecoder : Decoder Policy
policyDecoder =
    Decode.map7 Policy
        (Decode.field "minPasswordLength" Decode.int)
        (Decode.field "requireMfa" Decode.bool)
        (Decode.field "mfaGraceDays" Decode.int)
        (Decode.field "sessionHours" Decode.int)
        (Decode.field "idleMinutes" Decode.int)
        (Decode.field "allowedIps" (Decode.list Decode.string))
        (Decode.field "version" Decode.int)


impactDecoder : Decoder Impact
impactDecoder =
    Decode.map2 Impact
        (Decode.field "members" Decode.int)
        (Decode.field "withoutMfa" Decode.int)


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
    Decode.map4 Live
        (Decode.field "id" Decode.string)
        (Decode.field "userName" Decode.string)
        (Decode.field "ip" Decode.string)
        (Decode.field "lastSeenAt" Json.momentOr)


get : Context -> String -> Decoder a -> (Result Api.Failure a -> msg) -> Cmd msg
get context path decoder toMsg =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path
        , key = ""
        , body = Nothing
        , decoder = decoder
        , toMsg = toMsg
        }


fetchAll : Context -> Int -> Cmd Msg
fetchAll context id =
    Cmd.batch
        [ get context (base id "security") policyDecoder (GotPolicy id)
        , get context (base id "security/impact") impactDecoder GotImpact
        , get context (base id "domains") (Decode.field "items" (Decode.list domainDecoder)) GotDomains
        , get context (base id "sessions") (Decode.field "items" (Decode.list liveDecoder)) GotSessions
        ]


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    let
        next =
            if model.tenantId == id then
                model

            else
                { init | tenantId = id, keys = Api.initKeys (context.keySeed ++ "-security-" ++ String.fromInt id) }
    in
    ( { next | policy = Remote.refresh next.policy }, fetchAll context id, [] )


fill : Policy -> Model -> Model
fill policy model =
    { model
        | policy = Remote.Loaded policy
        , minLength = String.fromInt policy.minLength
        , graceDays = String.fromInt policy.graceDays
        , sessionHours = String.fromInt policy.sessionHours
        , idleMinutes = String.fromInt policy.idleMinutes
        , requireMfa = policy.requireMfa
        , ips = TagInput.setValues policy.ips model.ips
    }


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


write : Context -> Model -> String -> String -> Maybe Encode.Value -> Decoder a -> (Result Api.Failure a -> Msg) -> ( Model, Cmd Msg )
write context model method tail body decoder toMsg =
    let
        ( key, keys ) =
            Api.takeKey model.keys
    in
    ( { model | busy = True, keys = keys, errors = Dict.empty }
    , Api.request
        { locale = Settings.locale context.settings
        , method = method
        , path = base model.tenantId tail
        , key = key
        , body = body
        , decoder = decoder
        , toMsg = toMsg
        }
    )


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

        settle result m =
            { m | busy = False, keys = Api.settleKey result m.keys }

        refresh m =
            ( m, fetchAll context m.tenantId, [] )
    in
    case msg of
        GotPolicy id (Ok policy) ->
            if id == model.tenantId then
                ( fill policy model, Cmd.none, [] )

            else
                ( model, Cmd.none, [] )

        GotPolicy _ (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | policy = Remote.settle model.policy (Err (Api.toProblem failure)) }, Cmd.none, [] )

        GotImpact (Ok impact) ->
            ( { model | impact = Just impact }, Cmd.none, [] )

        GotImpact (Err _) ->
            ( model, Cmd.none, [] )

        GotDomains (Ok list) ->
            ( { model | domains = list }, Cmd.none, [] )

        GotDomains (Err _) ->
            ( model, Cmd.none, [] )

        GotSessions (Ok list) ->
            ( { model | sessions = list }, Cmd.none, [] )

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
                            write context model "PUT" "security" (Just (sectionBody model policy.version section)) policyDecoder Saved
                    in
                    ( next, cmd, [] )

                _ ->
                    ( model, Cmd.none, [] )

        Saved result ->
            case result of
                Ok policy ->
                    let
                        settled =
                            fill policy (settle result model)
                    in
                    ( settled
                    , Cmd.batch [ get context (base model.tenantId "security/impact") impactDecoder GotImpact ]
                    , [ Notify Theme.Success (Texts.saved locale) ]
                    )

                Err failure ->
                    let
                        settled =
                            settle result model
                    in
                    if failure.status == 401 then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else if failure.status == 409 then
                        ( settled, fetchAll context model.tenantId, [ Notify Theme.Danger failure.message ] )

                    else
                        ( { settled | errors = failure.fields }, Cmd.none, [ Notify Theme.Danger failure.message ] )

        AddDomain ->
            let
                ( next, cmd ) =
                    write context model "POST" "domains" (Just (Encode.object [ ( "name", Encode.string model.newDomain ) ])) (Decode.succeed ()) Acted
            in
            ( next, cmd, [] )

        Verify id ->
            let
                ( next, cmd ) =
                    write context model "POST" ("domains/" ++ String.fromInt id ++ "/verify") (Just (Encode.object [])) (Decode.succeed ()) Acted
            in
            ( next, cmd, [] )

        Remove id ->
            let
                ( next, cmd ) =
                    write context model "DELETE" ("domains/" ++ String.fromInt id) Nothing (Decode.succeed ()) Acted
            in
            ( next, cmd, [] )

        Revoke id ->
            let
                ( next, cmd ) =
                    write context model "DELETE" ("sessions/" ++ id) Nothing (Decode.succeed ()) Acted
            in
            ( next, cmd, [] )

        Acted result ->
            case result of
                Ok () ->
                    let
                        ( next, cmd, out ) =
                            refresh (settle result { model | newDomain = "" })
                    in
                    ( next, cmd, out )

                Err failure ->
                    let
                        settled =
                            settle result model
                    in
                    ( { settled | errors = failure.fields }, Cmd.none, failed failure )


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
                        , Button.view [ Button.secondary, Button.id ("domain-remove-" ++ String.fromInt d.id), Button.onClick (Remove d.id), Button.settings context.settings ] (Texts.remove locale)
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
    sections context model enabled
        ++ [ Card.view [ Card.title (Texts.domainsTitle locale) ]
                [ Layout.stack [ Layout.gap 3, Layout.id "security-domains" ]
                    ((if List.isEmpty model.domains then
                        [ Text.caption (Texts.noDomains locale) ]

                      else
                        List.map (domainRow context model manage) model.domains
                     )
                        ++ (if manage then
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
           , Card.view [ Card.title (Texts.sessionsTitle locale) ]
                [ Layout.stack [ Layout.gap 2, Layout.id "security-sessions" ]
                    (if List.isEmpty model.sessions then
                        [ Text.caption (Texts.noSessions locale) ]

                     else
                        List.map
                            (\s ->
                                Layout.row [ Layout.gap 2, Layout.wrap ]
                                    ([ Text.strong s.userName, Text.caption s.ip, Text.caption (Settings.dateTime context.settings s.lastSeenAt) ]
                                        ++ (if Context.canInTenant context "session.revoke" then
                                                [ Button.view [ Button.secondary, Button.onClick (Revoke s.id), Button.settings context.settings ] (Texts.revoke locale) ]

                                            else
                                                []
                                           )
                                    )
                            )
                            model.sessions
                    )
                ]
           ]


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
