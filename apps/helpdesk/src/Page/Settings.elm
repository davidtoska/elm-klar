module Page.Settings exposing (Msg, Out(..), State, init, open, update, view)

{-| The settings screen: tabs Profile (name, signature, availability, saved with
`PUT /api/me`), Password and Appearance (language, colour mode, density, single-key shortcuts). The
appearance messages are Main's, handed in.
-}

import Api
import Api.Session as Session
import Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Tabs as Tabs
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Password as Password


type Tab
    = ProfileTab
    | PasswordTab
    | AppearanceTab
    | NotificationsTab


type Out
    = Stay
    | Expired
    | Saved { name : String, signature : String, availability : String }


type alias State =
    { tabs : Tabs.State Tab
    , name : String
    , signature : String
    , availability : String
    , errors : Dict String String
    , saving : Bool
    , saved : Bool
    , keys : KlarApi.Keys
    , password : Password.State
    }


type Msg
    = TabsMsg (Tabs.Msg Tab)
    | SetName String
    | SetSignature String
    | SetAvailability String
    | Save
    | GotSaved (KlarApi.Reply ())
    | PasswordMsg Password.Msg


init : KlarApi.Keys -> State
init before =
    let
        ( keys, part ) =
            Api.parts before
    in
    { tabs = Tabs.init "settings-tabs" ProfileTab
    , name = ""
    , signature = ""
    , availability = "online"
    , errors = Dict.empty
    , saving = False
    , saved = False
    , keys = keys
    , password = Password.init (part "password")
    }


{-| Entering the page: the fields start from what the session knows about the person.
-}
open : Session.User -> State -> State
open user state =
    { state | name = user.name, signature = user.signature, availability = user.availability, errors = Dict.empty, saved = False, password = Password.reopened state.password }


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
    case msg of
        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner state.tabs
            in
            ( { state | tabs = tabs }, Cmd.map TabsMsg cmd, Stay )

        SetName text ->
            ( { state | name = text, saved = False, errors = Dict.remove "name" state.errors }, Cmd.none, Stay )

        SetSignature text ->
            ( { state | signature = text, saved = False, errors = Dict.remove "signature" state.errors }, Cmd.none, Stay )

        SetAvailability key ->
            ( { state | availability = key, saved = False, errors = Dict.remove "availability" state.errors }, Cmd.none, Stay )

        Save ->
            let
                body =
                    E.object [ ( "name", E.string (String.trim state.name) ), ( "signature", E.string state.signature ), ( "availability", E.string state.availability ) ]

                ( next, cmd ) =
                    Api.writeAnew l { method = "PUT", url = "/api/me", body = Just body } Api.empty GotSaved state
            in
            ( { next | saving = True, saved = False }, cmd, Stay )

        PasswordMsg inner ->
            let
                ( password, cmd, expired ) =
                    Password.update l Password.Own inner state.password
            in
            ( { state | password = password }
            , Cmd.map PasswordMsg cmd
            , if expired then
                Expired

              else
                Stay
            )

        GotSaved reply ->
            case Api.settle reply state of
                ( next, Ok () ) ->
                    ( { next | saving = False, saved = True, errors = Dict.empty }
                    , Cmd.none
                    , Saved { name = String.trim next.name, signature = next.signature, availability = next.availability }
                    )

                ( next, Err error ) ->
                    if KlarApi.sessionEnded error then
                        ( { next | saving = False }, Cmd.none, Expired )

                    else
                        ( { next | saving = False, errors = Dict.insert "form" (Api.message l error) (KlarApi.fields error) }, Cmd.none, Stay )


view :
    (Msg -> msg)
    -> Settings
    -> State
    -> Maybe ( Theme.Tone, String )
    -> { dismiss : msg, setLanguage : String -> msg, setMode : String -> msg, setDensity : String -> msg, setSingleKeys : Bool -> msg, singleKeys : Bool, notificationsOff : List String, setKind : String -> Bool -> msg }
    -> Html msg
view toMsg settings state notice msgs =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.settingsTitle l) ]
        , notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss msgs.dismiss, Alert.settings settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Tabs.view (TabsMsg >> toMsg)
            [ Tabs.ariaLabel (Copy.p l "Innstillingsfaner" "Settings tabs")
            , Tabs.settings settings
            , Tabs.tabs
                [ Tabs.tab ProfileTab (Copy.p l "Profil" "Profile") |> Tabs.withPanel (\_ -> profile toMsg settings state)
                , Tabs.tab PasswordTab (Copy.p l "Passord" "Password") |> Tabs.withPanel (\_ -> Password.view settings Password.Own state.password |> Html.map (PasswordMsg >> toMsg))
                , Tabs.tab AppearanceTab (Copy.p l "Utseende" "Appearance") |> Tabs.withPanel (\_ -> appearance settings msgs)
                , Tabs.tab NotificationsTab (Copy.p l "Varsler" "Notifications") |> Tabs.withPanel (\_ -> notificationTab settings msgs)
                ]
            ]
            state.tabs
        ]


profile : (Msg -> msg) -> Settings -> State -> Html msg
profile toMsg settings state =
    let
        l =
            Settings.locale settings

        problem name =
            Dict.get name state.errors
    in
    Card.view [ Card.title (Copy.p l "Din profil" "Your profile") ]
        [ Layout.stack [ Layout.gap 3 ]
            [ case problem "form" of
                Just text ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] text

                Nothing ->
                    Html.text ""
            , TextInput.view
                [ TextInput.id "profile-name"
                , TextInput.label (Copy.p l "Navn" "Name")
                , TextInput.value state.name
                , TextInput.onInput (SetName >> toMsg)
                , TextInput.maxLength 80
                , TextInput.errorMaybe (problem "name")
                , TextInput.settings settings
                ]
            , TextArea.view
                [ TextArea.id "profile-signature"
                , TextArea.label (Copy.p l "Signatur" "Signature")
                , TextArea.hint (Copy.p l "Settes inn som {{agent.signature}} i svarmaler." "Inserted as {{agent.signature}} in macros.")
                , TextArea.value state.signature
                , TextArea.onInput (SetSignature >> toMsg)
                , TextArea.maxLength 500
                , TextArea.errorMaybe (problem "signature")
                , TextArea.settings settings
                ]
            , SegmentedControl.view
                [ SegmentedControl.id "profile-availability"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.p l "Tilgjengelighet" "Availability")
                , SegmentedControl.options
                    [ SegmentedControl.option "online" (Copy.p l "Pålogget" "Online")
                    , SegmentedControl.option "away" (Copy.p l "Borte" "Away")
                    , SegmentedControl.option "offline" (Copy.p l "Avlogget" "Offline")
                    ]
                , SegmentedControl.selected state.availability
                , SegmentedControl.onChange (SetAvailability >> toMsg)
                ]
            , Layout.row [ Layout.gap 3 ]
                [ Button.view
                    [ Button.primary
                    , Button.id "profile-save"
                    , Button.loading state.saving
                    , Button.onClick (toMsg Save)
                    , Button.settings settings
                    ]
                    (Copy.p l "Lagre profil" "Save profile")
                , if state.saved then
                    Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.settings settings ] (Copy.p l "Profilen er lagret." "Profile saved.")

                  else
                    Html.text ""
                ]
            ]
        ]


appearance : Settings -> { a | setLanguage : String -> msg, setMode : String -> msg, setDensity : String -> msg, setSingleKeys : Bool -> msg, singleKeys : Bool } -> Html msg
appearance settings msgs =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view [ Card.title (Copy.language l) ]
            [ SegmentedControl.view
                [ SegmentedControl.id "setting-language"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.language l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options [ SegmentedControl.option "en" "English", SegmentedControl.option "nb" "Norsk bokmål" ]
                , SegmentedControl.selected (Locale.toCode l)
                , SegmentedControl.onChange msgs.setLanguage
                ]
            ]
        , Card.view [ Card.title (Copy.theme l) ]
            [ SegmentedControl.view
                [ SegmentedControl.id "setting-mode"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.theme l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options
                    [ SegmentedControl.option "system" (Copy.system l)
                    , SegmentedControl.option "light" (Copy.light l)
                    , SegmentedControl.option "dark" (Copy.dark l)
                    ]
                , SegmentedControl.selected (Theme.modeKey (Settings.mode settings))
                , SegmentedControl.onChange msgs.setMode
                ]
            ]
        , Card.view [ Card.title (Copy.density l) ]
            [ SegmentedControl.view
                [ SegmentedControl.id "setting-density"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.density l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options
                    [ SegmentedControl.option "compact" (Copy.compact l)
                    , SegmentedControl.option "normal" (Copy.normalDensity l)
                    , SegmentedControl.option "comfortable" (Copy.comfortable l)
                    ]
                , SegmentedControl.selected (densityKey (Settings.density settings))
                , SegmentedControl.onChange msgs.setDensity
                ]
            ]
        , Card.view [ Card.title (Copy.p l "Hurtigtaster" "Keyboard") ]
            [ Switch.view
                [ Switch.id "setting-single-keys"
                , Switch.label (Copy.p l "Enkelttaster" "Single-key shortcuts")
                , Switch.hint (Copy.p l "Slått av virker bare Ctrl-kombinasjoner og paletten. Rekkefølger som g d er også av." "When off, only Ctrl combinations and the palette work. Sequences such as g d are off too.")
                , Switch.checked msgs.singleKeys
                , Switch.onCheck msgs.setSingleKeys
                , Switch.settings settings
                ]
            ]
        ]


notificationTab : Settings -> { a | notificationsOff : List String, setKind : String -> Bool -> msg } -> Html msg
notificationTab settings msgs =
    let
        l =
            Settings.locale settings

        one ( kind, nb, en ) =
            Switch.view
                [ Switch.id ("notify-" ++ kind)
                , Switch.label (Copy.p l nb en)
                , Switch.checked (not (List.member kind msgs.notificationsOff))
                , Switch.onCheck (msgs.setKind kind)
                , Switch.settings settings
                ]
    in
    Card.view [ Card.title (Copy.p l "Hva du får varsel om" "What you are notified about") ]
        [ Layout.stack [ Layout.gap 3 ]
            (List.map one
                [ ( "assigned", "En sak er tildelt deg", "A ticket is assigned to you" )
                , ( "customerReply", "Kunden svarer på en sak du eier", "A customer replies on your ticket" )
                , ( "slaBreached", "En SLA-frist er brutt", "An SLA time is breached" )
                , ( "badRating", "Kunden gir en dårlig vurdering", "A customer gives a bad rating" )
                , ( "unassigned", "En sak går tilbake til køen", "A ticket returns to the queue" )
                , ( "automation", "En automatisering rører saken din", "An automation changes your ticket" )
                , ( "reviewRequested", "En artikkel venter på din vurdering", "An article waits for your review" )
                , ( "articlePublished", "Artikkelen din blir publisert", "Your article is published" )
                , ( "articleReturned", "Artikkelen din må endres", "Your article needs changes" )
                ]
            )
        ]


densityKey : Theme.Density -> String
densityKey density =
    case density of
        Theme.Compact ->
            "compact"

        Theme.Normal ->
            "normal"

        Theme.Comfortable ->
            "comfortable"
