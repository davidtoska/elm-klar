module Page.Audit exposing (Model, Msg, init, update, view)

{-| The audit log (HR): every write of the application, with server paging, sorting,
search over the summary and actor, and filters for the entity and the action.
Rows of employees, departments and leave link to the record.
-}

import Api exposing (Failure, Page)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Route
import Time
import Ui
import Url.Builder


type alias Entry =
    { id : Int
    , at : Time.Posix
    , actor : String
    , action : String
    , entity : String
    , entityId : Int
    , summary : String
    }


entryDecoder : Decoder Entry
entryDecoder =
    D.map7 Entry
        (D.field "id" D.int)
        (D.field "at" Api.moment)
        (D.field "actor" D.string)
        (D.field "action" D.string)
        (D.field "entity" D.string)
        (D.field "entityId" D.int)
        (D.field "summary" D.string)


pageDecoder : Decoder (Page Entry)
pageDecoder =
    D.map4 Page (D.field "items" (D.list entryDecoder)) (D.field "total" D.int) (D.field "page" D.int) (D.field "pageSize" D.int)


type alias Model =
    { table : Table.State Int
    , entries : Remote (Page Entry)
    , generation : Int
    }


type Msg
    = TableMsg Table.Msg
    | GotEntries Int (Result Failure (Page Entry))
    | Refresh


entities : List String
entities =
    [ "employee", "department", "leave", "review", "onboarding", "preferences", "user" ]


actions : List String
actions =
    [ "create", "update", "delete", "cancel", "approve", "reject", "submit", "auth.login", "auth.logout", "signin", "signout" ]


init : Context -> ( Model, Cmd Msg )
init ctx =
    fetch ctx { table = Table.init "audit" |> Table.setPageSize 25, entries = Remote.Loading, generation = 0 }


fetch : Context -> Model -> ( Model, Cmd Msg )
fetch ctx model =
    let
        query =
            Table.query model.table

        filterValue name =
            query.filters
                |> List.filter (\( column, _ ) -> Table.columnName column == name)
                |> List.head
                |> Maybe.andThen
                    (\( _, filter ) ->
                        case filter of
                            Table.OneOf (first :: _) ->
                                Just first

                            _ ->
                                Nothing
                    )

        optional name value =
            value |> Maybe.map (\v -> [ Url.Builder.string name v ]) |> Maybe.withDefault []

        ( sortKey, direction ) =
            case query.sort of
                ( column, dir ) :: _ ->
                    ( Table.columnName column
                    , if dir == Table.Ascending then
                        "asc"

                      else
                        "desc"
                    )

                [] ->
                    ( "id", "desc" )

        path =
            Url.Builder.absolute [ "api", "audit" ]
                ([ Url.Builder.int "page" query.page
                 , Url.Builder.int "pageSize" query.pageSize
                 , Url.Builder.string "sort" sortKey
                 , Url.Builder.string "dir" direction
                 ]
                    ++ (if String.trim query.search == "" then
                            []

                        else
                            [ Url.Builder.string "q" (String.trim query.search) ]
                       )
                    ++ optional "entity" (filterValue "entity")
                    ++ optional "action" (filterValue "action")
                )

        generation =
            model.generation + 1
    in
    ( { model | entries = Remote.refresh model.entries, generation = generation }
    , Api.get (Ui.lang ctx) path pageDecoder (GotEntries generation)
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            if Table.query table /= Table.query model.table then
                let
                    ( next, request ) =
                        fetch ctx { model | table = table }
                in
                ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ], False )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, False )

        GotEntries generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                ( { model | entries = Ui.settle model.entries result }, Cmd.none, Ui.expired result )

        Refresh ->
            let
                ( next, cmd ) =
                    fetch ctx model
            in
            ( next, cmd, False )


entityLabel : Context -> String -> String
entityLabel ctx entity =
    case entity of
        "employee" ->
            Ui.pick ctx "Ansatt" "Employee"

        "department" ->
            Ui.pick ctx "Avdeling" "Department"

        "leave" ->
            Ui.pick ctx "Fravær" "Leave"

        "review" ->
            Ui.pick ctx "Vurdering" "Review"

        "onboarding" ->
            Ui.pick ctx "Onboarding" "Onboarding"

        "preferences" ->
            Ui.pick ctx "Innstillinger" "Preferences"

        "user" ->
            Ui.pick ctx "Bruker" "User"

        other ->
            other


actionLabel : Context -> String -> String
actionLabel ctx action =
    case action of
        "create" ->
            Ui.pick ctx "Opprettet" "Created"

        "update" ->
            Ui.pick ctx "Endret" "Updated"

        "delete" ->
            Ui.pick ctx "Slettet" "Deleted"

        "cancel" ->
            Ui.pick ctx "Trukket" "Cancelled"

        "approve" ->
            Ui.pick ctx "Godkjent" "Approved"

        "reject" ->
            Ui.pick ctx "Avslått" "Rejected"

        "submit" ->
            Ui.pick ctx "Sendt inn" "Submitted"

        "auth.login" ->
            Ui.pick ctx "Innlogging" "Sign-in"

        "auth.logout" ->
            Ui.pick ctx "Utlogging" "Sign-out"

        "signin" ->
            Ui.pick ctx "Innlogging" "Sign-in"

        "signout" ->
            Ui.pick ctx "Utlogging" "Sign-out"

        other ->
            other


whenText : Context -> Time.Posix -> String
whenText ctx at =
    Settings.dateTime ctx.settings at


{-| Where a record can be opened: the employee page, the department page, or nowhere.
-}
recordRoute : Entry -> Maybe Route.Route
recordRoute entry =
    case entry.entity of
        "employee" ->
            Just (Route.Employee entry.entityId)

        "department" ->
            Just (Route.Department entry.entityId)

        _ ->
            Nothing


view : Context -> Model -> Html Msg
view ctx model =
    let
        options label values =
            List.map (\v -> { value = v, label = label ctx v }) values
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Revisjonslogg" "Audit log")
            , PageHeader.subtitle (Remote.toMaybe model.entries |> Maybe.map (.total >> String.fromInt) |> Maybe.withDefault "")
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (Ui.pick ctx "Last på nytt" "Reload") ]
            ]
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .summary
            , Table.remote (Remote.map .items model.entries)
            , Table.server { total = Remote.toMaybe model.entries |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "at") (Ui.pick ctx "Tidspunkt" "When") (.at >> whenText ctx) [ Table.minWidth 170 ]
                , Table.text (Table.columnId "actor") (Ui.pick ctx "Utført av" "Actor") .actor [ Table.minWidth 140 ]
                , Table.text (Table.columnId "action") (Ui.pick ctx "Handling" "Action") (.action >> actionLabel ctx) [ Table.filterSelect, Table.filterOptions (options actionLabel actions) ]
                , Table.text (Table.columnId "entity") (Ui.pick ctx "Type" "Entity") (.entity >> entityLabel ctx) [ Table.filterSelect, Table.filterOptions (options entityLabel entities) ]
                , Table.text (Table.columnId "summary")
                    (Ui.pick ctx "Sammendrag" "Summary")
                    .summary
                    [ Table.unsortable
                    , Table.wrap
                    , Table.minWidth 300
                    , Table.cell
                        (\e ->
                            case recordRoute e of
                                Just route ->
                                    Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath route)) e.summary

                                Nothing ->
                                    Html.text e.summary
                        )
                    ]
                ]
            , Table.searchable
            , Table.searchPlaceholder (Ui.pick ctx "Søk i sammendrag og utfører" "Search summary and actor")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.columnChooser
            , Table.settings ctx.settings
            , Table.onRetry Refresh
            , Table.onRefresh Refresh
            , Table.ariaLabel (Ui.pick ctx "Revisjonslogg" "Audit log")
            , Table.emptyState
                [ EmptyState.title (Ui.pick ctx "Ingen oppføringer" "No entries")
                , EmptyState.description (Ui.pick ctx "Ingen treff for dette søket." "Nothing matches this search.")
                ]
            ]
            model.table
        ]
