module Page.Audit exposing (Msg, Out(..), State, init, open, update, view)

{-| The audit log (team lead): who did what and when. Server paging, search and sorting
through `ServerList`; the log is not kept in the address.
-}

import Api
import Api.Session as Api
import Copy
import Fmt
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Time


type Out
    = Stay
    | Expired


type alias Entry =
    { id : Int
    , at : Time.Posix
    , actor : String
    , action : String
    , entity : String
    , entityId : Int
    , detail : String
    }


type alias State =
    { list : ServerList.State Int Entry
    }


type Msg
    = ListMsg (ServerList.Msg Entry)
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Entry))


init : State
init =
    { list = (ServerList.init "audit" []).state }


entry : Decoder Entry
entry =
    D.map7 Entry
        (D.field "id" D.int)
        (D.field "at" Api.moment)
        (D.field "user" D.string)
        (D.field "action" D.string)
        (D.field "entity" D.string)
        (D.field "entityId" D.int)
        (D.field "summary" D.string)


open : Locale -> State -> ( State, Cmd Msg, Out )
open l state =
    follow l (ServerList.refresh state.list) state


follow : Locale -> ServerList.Step Int Entry -> State -> ( State, Cmd Msg, Out )
follow l plan state =
    ( { state | list = plan.state }
    , Cmd.batch (Cmd.map ListMsg plan.cmd :: List.map (fetch l) plan.requests)
    , Stay
    )


fetch : Locale -> ServerList.Request -> Cmd Msg
fetch l request =
    Api.get l
        (Api.listUrl "audit" [] [] [] request)
        (D.map2 ServerList.Answer (D.field "items" (D.list entry)) (D.map Just (D.field "total" D.int)))
        (GotList request)


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
    case msg of
        ListMsg inner ->
            follow l (ServerList.update inner state.list) state

        GotList request (Ok answer) ->
            follow l (ServerList.update (ServerList.got request (Ok answer)) state.list) state

        GotList request (Err error) ->
            if Remote.kind error.problem == Remote.unauthorized then
                ( state, Cmd.none, Expired )

            else
                follow l (ServerList.update (ServerList.got request (Err error.problem)) state.list) state


view : Settings -> Api.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings
    in
    if user.role == "agent" then
        Layout.stack [ Layout.gap 16 ]
            [ PageHeader.view [ PageHeader.title (Copy.p l "Revisjonslogg" "Audit log") ]
            , Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.p l "Bare teamledere kan lese revisjonsloggen." "Only team leads can read the audit log.")
            ]

    else
        Layout.stack [ Layout.gap 16 ]
            [ PageHeader.view
                [ PageHeader.title (Copy.p l "Revisjonslogg" "Audit log")
                , PageHeader.subtitle (Copy.p l "Hvem gjorde hva, og når. Nyeste først." "Who did what, and when. Newest first.")
                , PageHeader.badges
                    (ServerList.total state.list
                        |> Maybe.map (\total -> [ Badge.status Theme.Neutral (String.fromInt total) ])
                        |> Maybe.withDefault []
                    )
                ]
            , ServerList.viewTable ListMsg
                [ Table.columns (columns settings)
                , Table.rowId Ids.int .id
                , Table.rowLabel (\e -> e.action ++ " " ++ e.entity ++ " " ++ String.fromInt e.entityId)
                , Table.searchable
                , Table.searchPlaceholder (Copy.p l "Søk i loggen" "Search the log")
                , Table.ariaLabel (Copy.p l "Revisjonslogg" "Audit log")
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.settings settings
                , Table.emptyState [ EmptyState.title (Copy.p l "Ingen oppføringer passer" "No entries match"), EmptyState.settings settings ]
                ]
                state.list
            ]


columns : Settings -> List (Table.Column Entry msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.text (id "at") (Copy.p l "Tid" "Time") (.at >> Fmt.dateTime settings) [ Table.width 170 ]
    , Table.text (id "actor") (Copy.p l "Hvem" "Actor") .actor [ Table.width 170 ]
    , Table.text (id "action") (Copy.p l "Handling" "Action") .action [ Table.width 170 ]
    , Table.text (id "entity") (Copy.p l "Objekt" "Entity") (\e -> e.entity ++ " #" ++ String.fromInt e.entityId) [ Table.width 150 ]
    , Table.text (id "detail") (Copy.p l "Detaljer" "Detail") .detail [ Table.minWidth 240, Table.unsortable ]
    ]
