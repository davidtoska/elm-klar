module Page.Audit exposing (Model, Msg, init, update, view)

{-| The audit log (HR): every write of the application, with server paging, sorting,
search over the summary and actor, and filters for the entity and the action.
Rows of employees, departments and leave link to the record.
-}

import Api exposing (Failure, Page)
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
import Shared exposing (Context)
import Url.Builder


type alias Entry =
    { id : Int
    , at : String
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
        (D.field "at" D.string)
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
    [ "create", "update", "delete", "cancel", "approve", "reject", "submit", "signin", "signout" ]


init : ( Model, Cmd Msg )
init =
    fetch { table = Table.init "audit" |> Table.setPageSize 25, entries = Remote.Loading, generation = 0 }


fetch : Model -> ( Model, Cmd Msg )
fetch model =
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
    , Api.get path pageDecoder (GotEntries generation)
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update _ msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            if Table.query table /= Table.query model.table then
                let
                    ( next, request ) =
                        fetch { model | table = table }
                in
                ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ], False )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, False )

        GotEntries generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                ( { model | entries = Shared.settle model.entries result }, Cmd.none, Shared.expired result )

        Refresh ->
            let
                ( next, cmd ) =
                    fetch model
            in
            ( next, cmd, False )


entityLabel : Context -> String -> String
entityLabel ctx entity =
    case entity of
        "employee" ->
            Shared.pick ctx "Ansatt" "Employee"

        "department" ->
            Shared.pick ctx "Avdeling" "Department"

        "leave" ->
            Shared.pick ctx "Fravær" "Leave"

        "review" ->
            Shared.pick ctx "Vurdering" "Review"

        "onboarding" ->
            Shared.pick ctx "Onboarding" "Onboarding"

        "preferences" ->
            Shared.pick ctx "Innstillinger" "Preferences"

        "user" ->
            Shared.pick ctx "Bruker" "User"

        other ->
            other


actionLabel : Context -> String -> String
actionLabel ctx action =
    case action of
        "create" ->
            Shared.pick ctx "Opprettet" "Created"

        "update" ->
            Shared.pick ctx "Endret" "Updated"

        "delete" ->
            Shared.pick ctx "Slettet" "Deleted"

        "cancel" ->
            Shared.pick ctx "Trukket" "Cancelled"

        "approve" ->
            Shared.pick ctx "Godkjent" "Approved"

        "reject" ->
            Shared.pick ctx "Avslått" "Rejected"

        "submit" ->
            Shared.pick ctx "Sendt inn" "Submitted"

        "signin" ->
            Shared.pick ctx "Innlogging" "Sign-in"

        "signout" ->
            Shared.pick ctx "Utlogging" "Sign-out"

        other ->
            other


whenText : Context -> String -> String
whenText ctx iso =
    Date.posixFromIso iso
        |> Maybe.map (Settings.dateTime ctx.settings)
        |> Maybe.withDefault iso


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
            [ PageHeader.title (Shared.pick ctx "Revisjonslogg" "Audit log")
            , PageHeader.subtitle (Remote.toMaybe model.entries |> Maybe.map (.total >> String.fromInt) |> Maybe.withDefault "")
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (Shared.pick ctx "Last på nytt" "Reload") ]
            ]
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .summary
            , Table.remote (Remote.map .items model.entries)
            , Table.server { total = Remote.toMaybe model.entries |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "at") (Shared.pick ctx "Tidspunkt" "When") (.at >> whenText ctx) [ Table.minWidth 170 ]
                , Table.text (Table.columnId "actor") (Shared.pick ctx "Utført av" "Actor") .actor [ Table.minWidth 140 ]
                , Table.text (Table.columnId "action") (Shared.pick ctx "Handling" "Action") (.action >> actionLabel ctx) [ Table.filterSelect, Table.filterOptions (options actionLabel actions) ]
                , Table.text (Table.columnId "entity") (Shared.pick ctx "Type" "Entity") (.entity >> entityLabel ctx) [ Table.filterSelect, Table.filterOptions (options entityLabel entities) ]
                , Table.text (Table.columnId "summary")
                    (Shared.pick ctx "Sammendrag" "Summary")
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
            , Table.searchPlaceholder (Shared.pick ctx "Søk i sammendrag og utfører" "Search summary and actor")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.columnChooser
            , Table.settings ctx.settings
            , Table.onRetry Refresh
            , Table.onRefresh Refresh
            , Table.ariaLabel (Shared.pick ctx "Revisjonslogg" "Audit log")
            , Table.emptyState
                [ EmptyState.title (Shared.pick ctx "Ingen oppføringer" "No entries")
                , EmptyState.description (Shared.pick ctx "Ingen treff for dette søket." "Nothing matches this search.")
                ]
            ]
            model.table
        ]
