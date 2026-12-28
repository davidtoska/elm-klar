module Page.Merge exposing (Msg, State, init, open, overlays, update, view)

{-| Merge tickets (screen 7, S31). The ticket in the address is the source, the ticket to
merge it into is chosen with a server search (the same customer's tickets first), the two
are put side by side with `Compare`, and the merge is confirmed by typing the target's id.
Merging cannot be undone.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Context exposing (Context, Out(..))
import Copy
import Copy.Session as Copy
import Fmt
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Route exposing (Route(..))
import Url.Builder as Builder


type alias State =
    { id : Int
    , source : Remote Api.Detail
    , select : Select.State Int
    , options : Remote (List (Select.Option Int))
    , search : String
    , target : Remote Api.Detail
    , onlyDifferences : Bool
    , confirm : ConfirmDialog.State
    , keys : KlarApi.Keys
    , wanted : Maybe Int
    }


type Msg
    = GotSource Int (Result Remote.Problem Api.Detail)
    | SelectMsg (Select.Msg Int)
    | GotOptions String (Result Remote.Problem (Api.Page Api.Ticket))
    | GotTarget Int (Result Remote.Problem Api.Detail)
    | OnlyDifferences Bool
    | Ask
    | ConfirmMsg ConfirmDialog.Msg
    | Confirmed
    | Cancelled
    | Done (KlarApi.Reply Api.Detail)
    | Retry


init : KlarApi.Keys -> State
init keys =
    { id = 0
    , source = Remote.NotAsked
    , select = Select.init "merge-target"
    , options = Remote.NotAsked
    , search = ""
    , target = Remote.NotAsked
    , onlyDifferences = False
    , confirm = ConfirmDialog.init "merge-confirm"
    , keys = keys
    , wanted = Nothing
    }


open : Context -> Int -> Maybe Int -> State -> ( State, Cmd Msg )
open context id target state =
    let
        fresh =
            init state.keys
    in
    ( { fresh | id = id, source = Remote.Loading, wanted = target }
    , fetchSource (Context.locale context) id
    )


fetchSource l id =
    Api.get l ("/api/tickets/" ++ String.fromInt id) Api.detail (GotSource id)


searchFor : Context -> String -> Int -> Cmd Msg
searchFor context query _ =
    Api.get (Context.locale context)
        (Builder.absolute [ "api", "tickets" ]
            [ Builder.string "q" query, Builder.string "status" "new,open,pending", Builder.int "pageSize" 20, Builder.string "sort" "created" ]
        )
        (Api.page Api.ticket)
        (GotOptions query)


option : Api.Ticket -> Select.Option Int
option t =
    Select.option t.id ("#" ++ String.fromInt t.id ++ " " ++ t.subject)
        |> Select.withDescription (t.customer ++ " · " ++ t.status)


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context

        stay s =
            ( s, Cmd.none, Nothing )

        failed error s =
            ( s, Cmd.none, ifExpired error )
    in
    case msg of
        GotSource id result ->
            if id /= state.id then
                stay state

            else
                case result of
                    Ok detail ->
                        let
                            query =
                                detail.ticket.customer
                        in
                        ( { state | source = Remote.settle state.source (Ok detail), options = Remote.Loading, search = query, target = Maybe.map (always Remote.Loading) state.wanted |> Maybe.withDefault Remote.NotAsked }
                        , Cmd.batch
                            [ searchFor context query id
                            , state.wanted |> Maybe.map (\w -> Api.get l ("/api/tickets/" ++ String.fromInt w) Api.detail (GotTarget w)) |> Maybe.withDefault Cmd.none
                            ]
                        , Nothing
                        )

                    Err error ->
                        failed error { state | source = Remote.settle state.source (Err error) }

        SelectMsg inner ->
            let
                ( next, cmd ) =
                    Select.update inner state.select

                typed =
                    Select.query next

                changed =
                    Select.value next /= Select.value state.select

                loadTarget =
                    case Select.value next of
                        Just id ->
                            Api.get l ("/api/tickets/" ++ String.fromInt id) Api.detail (GotTarget id)

                        Nothing ->
                            Cmd.none

                searches =
                    typed /= state.search && typed /= ""

                searching =
                    if searches then
                        searchFor context typed state.id

                    else
                        Cmd.none
            in
            ( { state
                | select = next
                , search =
                    if typed /= "" then
                        typed

                    else
                        state.search
                , options =
                    if searches then
                        Remote.refresh state.options

                    else
                        state.options
                , target =
                    if changed then
                        if Select.value next == Nothing then
                            Remote.NotAsked

                        else
                            Remote.Loading

                    else
                        state.target
              }
            , Cmd.batch
                [ Cmd.map SelectMsg cmd
                , if changed then
                    loadTarget

                  else
                    Cmd.none
                , searching
                ]
            , Nothing
            )

        GotOptions query result ->
            if query /= state.search then
                stay state

            else
                case result of
                    Ok page ->
                        stay { state | options = Remote.settle state.options (Ok (List.filter (\o -> Select.optionValue o /= state.id) (List.map option page.items))) }

                    Err error ->
                        failed error { state | options = Remote.settle state.options (Err error) }

        GotTarget id result ->
            if Select.value state.select /= Just id && state.wanted /= Just id then
                stay state

            else
                case result of
                    Ok detail ->
                        stay
                            { state
                                | target = Remote.settle state.target (Ok detail)
                                , wanted = Nothing
                                , select = Select.setOption (option detail.ticket) state.select
                            }

                    Err error ->
                        failed error { state | target = Remote.settle state.target (Err error) }

        OnlyDifferences on ->
            stay { state | onlyDifferences = on }

        Ask ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open "merge-button" state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Nothing )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Nothing )

        Cancelled ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Nothing )

        Confirmed ->
            case ( Remote.toMaybe state.source, Remote.toMaybe state.target ) of
                ( Just source, Just target ) ->
                    let
                        body =
                            E.object
                                [ ( "targetId", E.int target.ticket.id )
                                , ( "confirmDifferentCustomer", E.bool (source.ticket.customerId /= target.ticket.customerId) )
                                ]

                        ( next, cmd ) =
                            Api.write l { method = "POST", url = "/api/tickets/" ++ String.fromInt state.id ++ "/merge", body = Just body } Api.detail Done state
                    in
                    ( { next | confirm = ConfirmDialog.setBusy state.confirm }, cmd, Nothing )

                _ ->
                    stay state

        Done reply ->
            case Api.settle reply state of
                ( settled, Ok detail ) ->
                    let
                        ( confirm, cmd ) =
                            ConfirmDialog.close settled.confirm
                    in
                    ( { settled | confirm = confirm }, Cmd.map ConfirmMsg cmd, Just (Go (Ticket detail.ticket.id)) )

                ( settled, Err error ) ->
                    ( { settled | confirm = ConfirmDialog.setFailed error settled.confirm }, Cmd.none, ifExpired error )

        Retry ->
            ( { state | source = Remote.Loading }, fetchSource l state.id, Nothing )


ifExpired : Remote.Problem -> Maybe Out
ifExpired error =
    if KlarApi.sessionEnded error then
        Just SessionEnded

    else
        Nothing


overlays : Context -> State -> List (Overlay Msg)
overlays context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        target =
            Remote.toMaybe state.target |> Maybe.map (.ticket >> .id) |> Maybe.withDefault 0
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (Copy.p l "Dette kan ikke angres." "This cannot be undone.")
        , ConfirmDialog.consequences (consequences l state.id target)
        , ConfirmDialog.typeToConfirm (String.fromInt target)
        , ConfirmDialog.confirmLabel (Copy.p l "Slå sammen" "Merge")
        , ConfirmDialog.cancelLabel (Copy.p l "Avbryt" "Cancel")
        , ConfirmDialog.onConfirm Confirmed
        , ConfirmDialog.onCancel Cancelled
        , ConfirmDialog.settings settings
        ]
        state.confirm
        (Copy.p l ("Slå sammen #" ++ String.fromInt state.id ++ " med #" ++ String.fromInt target ++ "?") ("Merge #" ++ String.fromInt state.id ++ " into #" ++ String.fromInt target ++ "?"))
    ]


consequences : Locale -> Int -> Int -> List String
consequences l source target =
    [ Copy.p l ("Meldingene i #" ++ String.fromInt source ++ " flyttes til #" ++ String.fromInt target ++ ", sortert etter tid.") ("The messages of #" ++ String.fromInt source ++ " move to #" ++ String.fromInt target ++ ", ordered by time.")
    , Copy.p l ("#" ++ String.fromInt source ++ " lukkes og kan ikke endres mer.") ("#" ++ String.fromInt source ++ " is closed and cannot be changed again.")
    , Copy.p l "Merker og følgere slås sammen. SLA på målsaken endres ikke." "Tags and followers are united. The target's SLA is not changed."
    ]


type alias Row =
    { ticket : Api.Ticket, messages : Int }


row : Api.Detail -> Row
row detail =
    { ticket = detail.ticket, messages = detail.earlier + List.length detail.messages }


view : Context -> State -> Html Msg
view context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4, Layout.id "merge-page" ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l ("Slå sammen #" ++ String.fromInt state.id) ("Merge #" ++ String.fromInt state.id))
            , PageHeader.backLink { href = Route.href (Ticket state.id), label = Copy.back l }
            ]
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "merge-region", RemoteView.loadingLabel (Copy.loadingTicket l), RemoteView.settings settings ]
                state.source
                (content context state)
            )
        ]


content : Context -> State -> Api.Detail -> List (Html Msg)
content context state source =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        picker =
            Select.view SelectMsg
                [ Select.label (Copy.p l "Slå sammen med" "Merge into")
                , Select.serverSearch
                , Select.remote state.options
                , Select.searchPlaceholder (Copy.p l "Søk etter sak, kunde eller #nummer" "Search by subject, customer or #number")
                , Select.placeholder (Copy.p l "Velg en sak" "Choose a ticket")
                , Select.settings settings
                ]
                state.select
    in
    [ Alert.view [ Alert.tone Theme.Warning, Alert.id "merge-warning", Alert.settings settings ]
        (Copy.p l "En sammenslåing kan ikke angres." "A merge cannot be undone.")
    , Layout.stack [ Layout.gap 2, Layout.maxWidth 560 ] [ picker ]
    , case state.target of
        Remote.NotAsked ->
            Text.caption (Copy.p l "Velg sakene som skal sammenlignes." "Choose a ticket to compare with.")

        _ ->
            RemoteView.view
                [ RemoteView.id "merge-compare", RemoteView.loadingLabel (Copy.loadingTicket l), RemoteView.settings settings ]
                state.target
                (\target -> compare context state source target)
                |> Layout.stack [ Layout.gap 4 ]
    ]


compare : Context -> State -> Api.Detail -> Api.Detail -> List (Html Msg)
compare context state source target =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        differentCustomer =
            source.ticket.customerId /= target.ticket.customerId

        text label get =
            Compare.text label (.ticket >> get)

        rows =
            [ row source, row target ]
    in
    [ Compare.view
        [ Compare.onlyDifferences state.onlyDifferences
        , Compare.onOnlyDifferences OnlyDifferences
        , Compare.id "merge-compare-table"
        , Compare.settings settings
        ]
        { ariaLabel = Copy.p l "Sammenligning av sakene" "Comparison of the two tickets"
        , ids = Ids.int
        , id = .ticket >> .id
        , header = \r -> Html.text ("#" ++ String.fromInt r.ticket.id)
        , fields =
            [ text (Copy.p l "Emne" "Subject") .subject
            , text (Copy.p l "Kunde" "Customer") .customer
            , text (Copy.p l "Status" "Status") (.status >> Copy.statusName l)
            , text (Copy.p l "Prioritet" "Priority") (.priority >> Copy.priorityName l)
            , text (Copy.p l "Kø" "Queue") .queue
            , Compare.maybe (Copy.p l "Ansvarlig" "Assignee") (.ticket >> .assignee)
            , text (Copy.p l "Merker" "Tags") (\t -> List.map .name t.tags |> String.join ", ")
            , Compare.text (Copy.p l "Meldinger" "Messages") (.messages >> String.fromInt)
            , text (Copy.p l "Opprettet" "Created") (.createdAt >> Fmt.dateTime settings)
            , text (Copy.p l "SLA" "SLA") (.sla >> Copy.slaName l)
            ]
        }
        rows
    , if differentCustomer then
        Alert.view [ Alert.tone Theme.Danger, Alert.id "merge-different-customer", Alert.settings settings ]
            (Copy.p l "Sakene tilhører ulike kunder. Slå dem bare sammen hvis du er sikker." "The tickets belong to different customers. Merge them only if you are sure.")

      else
        Html.text ""
    , Alert.view [ Alert.tone Theme.Info, Alert.id "merge-consequences", Alert.settings settings ]
        (String.join " " (consequences l source.ticket.id target.ticket.id))
    , Layout.row [ Layout.gap 2 ]
        [ Button.view [ Button.primary, Button.id "merge-button", Button.onClick Ask, Button.settings settings ] (Copy.p l "Slå sammen ..." "Merge ...") ]
    ]
