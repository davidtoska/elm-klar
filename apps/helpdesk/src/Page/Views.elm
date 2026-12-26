module Page.Views exposing (Msg, Out(..), State, init, open, update, view)

{-| Saved views: stored ticket-list filters, personal and shared. A view is the query
string of the ticket list; applying one opens the list with that query. A new view takes
the query of the list as the user left it (`current`), which can be edited.
-}

import Api
import Api.Session as Api
import Api.Tickets as Tickets
import Copy
import Copy.Session
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Tickets.Fields as Fields
import Page.Tickets.Saved as Saved
import Route
import Url.Builder as Builder


type Option
    = Queues (List Tickets.QueueInfo)
    | Topics (List Tickets.Topic)
    | Users (List Api.User)
    | Tags (List Tickets.Tag)


type Out
    = Stay
    | Expired
    | PinsChanged


type alias View =
    { key : String, mine : Bool, name : String, query : String, shared : Bool, json : String, pinned : Bool, version : Int }


type alias State =
    { views : Remote (List View)
    , options : Fields.Options
    , name : String
    , query : String
    , shared : Bool
    , errors : Dict String String
    , message : Maybe String
    , pending : Bool
    , pinning : Maybe String
    , pinProblem : Maybe ( String, String )
    , confirming : Maybe String
    , notice : Maybe ( Theme.Tone, String )
    , key : Maybe String
    , writes : Int
    }


type Msg
    = Focused
    | GotNames (Result Api.Failure Option)
    | Got (Result Api.Failure (List View))
    | Retry
    | Name String
    | Query String
    | Shared Bool
    | Create
    | Created (Result Api.Failure ())
    | AskDelete String
    | CancelDelete
    | Delete String
    | Deleted (Result Api.Failure ())
    | Pin View Bool
    | Pinned (Result Api.Failure ())
    | DismissNotice


init : State
init =
    { views = Remote.NotAsked
    , options = { queues = [], topics = [], users = [], tags = [] }
    , name = ""
    , query = ""
    , shared = False
    , errors = Dict.empty
    , message = Nothing
    , pending = False
    , pinning = Nothing
    , pinProblem = Nothing
    , confirming = Nothing
    , notice = Nothing
    , key = Nothing
    , writes = 0
    }


decoder : D.Decoder (List View)
decoder =
    D.field "items"
        (D.list
            (D.map8 View
                (D.field "key" D.string)
                (D.field "mine" D.bool)
                (D.field "name" D.string)
                (D.field "params" D.string)
                (D.field "shared" D.bool)
                (D.field "json" D.string)
                (D.field "pinned" D.bool)
                (D.field "version" D.int)
            )
        )


{-| `current` is the query of the ticket list, the starting point of a new view.
-}
open : Settings -> String -> State -> ( State, Cmd Msg, Out )
open settings current state =
    let
        names path answer tag =
            Api.get (Settings.locale settings) path answer (Result.map tag >> GotNames)
    in
    ( { state
        | views = Remote.refresh state.views
        , query =
            if String.isEmpty state.query then
                withoutPaging current

            else
                state.query
        , notice = Nothing
        , pinProblem = Nothing
        , confirming = Nothing
      }
    , Cmd.batch
        [ load settings
        , names "/api/queues" Tickets.queue Queues
        , names "/api/topics" Tickets.topics Topics
        , names "/api/users" Api.users Users
        , names "/api/tags" Tickets.tags Tags
        ]
    , Stay
    )


{-| The filter of the list, without the page and its size.
-}
withoutPaging : String -> String
withoutPaging query =
    String.split "&" query
        |> List.filter (\part -> not (String.startsWith "page=" part || String.startsWith "size=" part))
        |> String.join "&"


load : Settings -> Cmd Msg
load settings =
    Api.get (Settings.locale settings) "/api/views" decoder Got


update : Settings -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update settings seed msg state =
    let
        l =
            Settings.locale settings

        unauthorized error =
            error.status == 401
    in
    case msg of
        Focused ->
            ( state, Cmd.none, Stay )

        GotNames (Ok found) ->
            let
                options =
                    state.options
            in
            ( { state
                | options =
                    case found of
                        Queues list ->
                            { options | queues = list }

                        Topics list ->
                            { options | topics = list }

                        Users list ->
                            { options | users = list }

                        Tags list ->
                            { options | tags = list }
              }
            , Cmd.none
            , Stay
            )

        GotNames (Err error) ->
            -- The cards then show the filter with its ids; the list itself reports its error.
            ( state
            , Cmd.none
            , if unauthorized error then
                Expired

              else
                Stay
            )

        Got (Ok views) ->
            ( { state | views = Remote.settle state.views (Ok views) }, Cmd.none, Stay )

        Got (Err error) ->
            if unauthorized error then
                ( state, Cmd.none, Expired )

            else
                ( { state | views = Remote.settle state.views (Err error.problem) }, Cmd.none, Stay )

        Retry ->
            ( { state | views = Remote.refresh state.views }, load settings, Stay )

        Name value ->
            ( { state | name = value, errors = Dict.remove "name" state.errors, key = Nothing }, Cmd.none, Stay )

        Query value ->
            ( { state | query = value, errors = Dict.remove "params" state.errors, key = Nothing }, Cmd.none, Stay )

        Shared value ->
            ( { state | shared = value, errors = Dict.remove "shared" state.errors, key = Nothing }, Cmd.none, Stay )

        Create ->
            if state.pending then
                ( state, Cmd.none, Stay )

            else
                let
                    writes =
                        if state.key == Nothing then
                            state.writes + 1

                        else
                            state.writes

                    key =
                        state.key |> Maybe.withDefault (seed ++ "-v" ++ String.fromInt writes)

                    body =
                        E.object [ ( "name", E.string state.name ), ( "params", E.string state.query ), ( "json", E.string "" ), ( "shared", E.bool state.shared ) ]
                in
                ( { state | pending = True, key = Just key, writes = writes, errors = Dict.empty, message = Nothing }
                , Api.write (Settings.locale settings) "POST" key "/api/views" body Api.empty Created
                , Stay
                )

        Created (Ok ()) ->
            ( { state
                | pending = False
                , key = Nothing
                , name = ""
                , shared = False
                , views = Remote.refresh state.views
                , notice = Just ( Theme.Success, Copy.p l "Visningen er lagret." "The view is saved." )
              }
            , load settings
            , Stay
            )

        Created (Err error) ->
            if unauthorized error then
                ( state, Cmd.none, Expired )

            else
                ( { state | pending = False, errors = error.fields, message = Just error.message }, Cmd.none, Stay )

        AskDelete id ->
            ( { state | confirming = Just id }, Cmd.none, Stay )

        CancelDelete ->
            ( { state | confirming = Nothing }
            , state.confirming |> Maybe.map (\id -> Klar.focus ("view-delete-" ++ id) Focused) |> Maybe.withDefault Cmd.none
            , Stay
            )

        Delete id ->
            let
                key =
                    seed ++ "-v" ++ String.fromInt (state.writes + 1)
            in
            ( { state | writes = state.writes + 1, pending = True }
            , Api.write (Settings.locale settings) "DELETE" key ("/api/views/" ++ id) E.null Api.empty Deleted
            , Stay
            )

        Deleted (Ok ()) ->
            ( { state | pending = False, confirming = Nothing, views = Remote.refresh state.views, notice = Just ( Theme.Success, Copy.p l "Visningen er slettet." "The view is deleted." ) }
            , Cmd.batch [ load settings, Klar.focus "views-region" Focused ]
            , PinsChanged
            )

        Deleted (Err error) ->
            if unauthorized error then
                ( state, Cmd.none, Expired )

            else
                ( { state | pending = False, confirming = Nothing, notice = Just ( Theme.Danger, error.message ) }, Cmd.none, Stay )

        Pin row pinned ->
            let
                key =
                    seed ++ "-v" ++ String.fromInt (state.writes + 1)

                body =
                    E.object
                        [ ( "name", E.string row.name )
                        , ( "params", E.string row.query )
                        , ( "json", E.string row.json )
                        , ( "shared", E.bool row.shared )
                        , ( "pinned", E.bool pinned )
                        , ( "version", E.int row.version )
                        ]
            in
            if state.pinning /= Nothing then
                ( state, Cmd.none, Stay )

            else
                ( { state | writes = state.writes + 1, pinning = Just row.key, pinProblem = Nothing, notice = Nothing }
                , Api.write l "PUT" key ("/api/views/" ++ row.key) body Api.empty Pinned
                , Stay
                )

        Pinned (Ok ()) ->
            ( { state | pinning = Nothing, views = Remote.refresh state.views }, load settings, PinsChanged )

        Pinned (Err error) ->
            if unauthorized error then
                ( { state | pinning = Nothing }, Cmd.none, Expired )

            else
                ( { state
                    | pinning = Nothing
                    , views = Remote.refresh state.views
                    , pinProblem = Maybe.map (\key -> ( key, Dict.get "pinned" error.fields |> orElse (Dict.get "params" error.fields) |> Maybe.withDefault error.message )) state.pinning
                  }
                , load settings
                , Stay
                )

        DismissNotice ->
            ( { state | notice = Nothing }, Cmd.none, Stay )


orElse : Maybe a -> Maybe a -> Maybe a
orElse other first =
    if first == Nothing then
        other

    else
        first


view : Settings -> Api.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings

        may permission =
            List.member permission user.permissions
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Lagrede visninger" "Saved views")
            , PageHeader.subtitle (Copy.p l "Filtre for sakslisten. Personlige, eller delt av en teamleder." "Filters for the ticket list. Personal, or shared by a team lead.")
            ]
        , state.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss DismissNotice, Alert.settings settings ] text)
            |> Maybe.withDefault (Html.text "")
        , if not (may "view.save") then
            Text.muted (Copy.p l "Rollen din kan åpne lagrede visninger, men ikke lage dem. " "Your role can open saved views, but not make them. " ++ Copy.Session.needsPermission l "view.save")

          else
            Card.view [ Card.title (Copy.p l "Ny visning" "New view"), Card.headingLevel 2, Card.id "view-new" ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ state.message |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.p l "Visningen ble ikke lagret" "The view was not saved"), Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
                    , TextInput.view
                        [ TextInput.id "view-name"
                        , TextInput.label (Copy.p l "Navn" "Name")
                        , TextInput.value state.name
                        , TextInput.onInput Name
                        , TextInput.onEnter Create
                        , TextInput.required
                        , TextInput.errorMaybe (Dict.get "name" state.errors)
                        , TextInput.settings settings
                        ]
                    , TextInput.view
                        [ TextInput.id "view-query"
                        , TextInput.label (Copy.p l "Filter (adressen til saksvisningen)" "Filter (the ticket list's query)")
                        , TextInput.hint (Copy.p l "For eksempel status=open&assignee=me" "For example status=open&assignee=me")
                        , TextInput.value state.query
                        , TextInput.onInput Query
                        , TextInput.verbatim
                        , TextInput.errorMaybe (Dict.get "params" state.errors)
                        , TextInput.settings settings
                        ]
                    , if not (may "view.share") then
                        Html.text ""

                      else
                        Checkbox.view [ Checkbox.id "view-shared", Checkbox.label (Copy.p l "Del med alle" "Share with everyone"), Checkbox.checked state.shared, Checkbox.onCheck Shared ]
                    , Dict.get "shared" state.errors |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
                    , Layout.row [ Layout.gap 2 ]
                        [ Button.view [ Button.primary, Button.id "view-save", Button.icon Icon.plus, Button.onClick Create, Button.loading state.pending, Button.settings settings ] (Copy.p l "Lagre visning" "Save view") ]
                    ]
                ]
        , Layout.stack [ Layout.gap 3, Layout.id "views-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "views-region", RemoteView.loadingLabel (Copy.p l "Laster visninger" "Loading views"), RemoteView.settings settings ]
                state.views
                (\views ->
                    if List.isEmpty views then
                        [ EmptyState.view [ EmptyState.title (Copy.p l "Ingen lagrede visninger" "No saved views"), EmptyState.settings settings ] ]

                    else
                        List.map (card settings user state) views
                )
            )
        ]


card : Settings -> Api.User -> State -> View -> Html Msg
card settings user state view_ =
    let
        l =
            Settings.locale settings

        id =
            view_.key

        rule =
            Fields.ruleOfParams (Fields.fields l state.options) view_.query

        shown =
            Saved.systemName l view_.key view_.name

        mayDelete =
            view_.mine && List.member "view.save" user.permissions
    in
    Card.view
        ([ Card.title shown, Card.headingLevel 2 ]
            ++ (if view_.shared then
                    [ Card.actions [ Badge.status Theme.Info (Copy.p l "Delt" "Shared") ] ]

                else
                    []
               )
        )
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.caption
                (if String.isEmpty view_.query then
                    Copy.p l "Alle saker" "All tickets"

                 else
                    Rule.describe l (Fields.fieldsOf l state.options rule) rule
                )
            , if view_.mine && List.member "view.save" user.permissions then
                Switch.view
                    [ Switch.id ("view-pin-" ++ id)
                    , Switch.label (Copy.p l "Fest i innboksen" "Pin to inbox")
                    , Switch.hint (Copy.p l "En egen fane i innboksen og en linje i menyen. Høyst 5." "A tab of its own in the inbox and an entry in the menu. At most 5.")
                    , Switch.checked view_.pinned
                    , Switch.onCheck (Pin view_)
                    , Switch.errorMaybe
                        (state.pinProblem
                            |> Maybe.andThen
                                (\( key, text ) ->
                                    if key == id then
                                        Just text

                                    else
                                        Nothing
                                )
                        )
                    , Switch.loading (state.pinning == Just id)
                    , Switch.settings settings
                    ]

              else
                Html.text ""
            , Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignBaseline ]
                (Html.a [ Attr.href (Route.href (Route.Tickets (String.dropLeft 1 (Builder.toQuery [ Builder.string "view" shown ])))), Attr.id ("view-open-" ++ id) ] [ Html.text (Copy.p l "Åpne i saksliste" "Open in the ticket list") ]
                    :: (if not mayDelete then
                            []

                        else if state.confirming == Just view_.key then
                            [ Button.view [ Button.danger, Button.small, Button.id ("view-confirm-" ++ id), Button.onClick (Delete view_.key), Button.loading state.pending, Button.settings settings ] (Copy.p l "Bekreft sletting" "Confirm delete")
                            , Button.view [ Button.secondary, Button.small, Button.id ("view-keep-" ++ id), Button.onClick CancelDelete, Button.settings settings ] (Copy.p l "Behold" "Keep")
                            ]

                        else
                            [ Button.view [ Button.secondary, Button.small, Button.id ("view-delete-" ++ id), Button.icon Icon.trash, Button.onClick (AskDelete view_.key), Button.settings settings ] (Copy.p l "Slett" "Delete") ]
                       )
                )
            ]
        ]
