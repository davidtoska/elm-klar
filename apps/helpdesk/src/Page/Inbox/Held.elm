module Page.Inbox.Held exposing (after, merge, notice, step, without)

{-| The ticket that is open in the inbox while the list changes around it. What another person
does never takes it away: it keeps its row and its reply box, with a notice of why it is no
longer in the list, until the reader chooses another ticket. A change the reader made moves
on to the ticket `after` it.
-}

import Api.Inbox as Inbox
import Api.Tickets as Api
import Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Page.Inbox.Row as Row


{-| The list the server answered, with the `open` ticket put back where it was when the answer no
longer has it; the id in the second place says so. `further`: the answer is the next page of the
list, not all of it.
-}
merge : { open : Maybe Int, held : Maybe Int, further : Bool } -> List Inbox.Item -> List Inbox.Item -> ( List Inbox.Item, Maybe Int )
merge { open, held, further } old new =
    let
        has items id =
            List.any (\i -> i.ticket.id == id) items
    in
    if further then
        ( old ++ List.filter (\i -> not (has old i.ticket.id)) new
        , held
            |> Maybe.andThen
                (\id ->
                    if has new id then
                        Nothing

                    else
                        held
                )
        )

    else
        case List.filter (\( _, item ) -> Just item.ticket.id == open) (List.indexedMap Tuple.pair old) of
            ( place, item ) :: _ ->
                if has new item.ticket.id then
                    ( new, Nothing )

                else
                    ( List.take place new ++ item :: List.drop place new, open )

            [] ->
                ( new, Nothing )


{-| The ticket so many rows further down (or up) than this one, and the first when none is open.
-}
step : Int -> Maybe Int -> List Inbox.Item -> Maybe Int
step delta from items =
    let
        ids =
            List.map (.ticket >> .id) items
    in
    List.indexedMap Tuple.pair ids
        |> List.filter (\( _, id ) -> Just id == from)
        |> List.head
        |> Maybe.map (\( i, _ ) -> List.drop (clamp 0 (List.length ids - 1) (i + delta)) ids)
        |> Maybe.withDefault ids
        |> List.head


without : Int -> List Inbox.Item -> List Inbox.Item
without id =
    List.filter (\i -> i.ticket.id /= id)


{-| The ticket to go on with when this one leaves the list: the next, or the one before the last.
-}
after : Int -> List Inbox.Item -> Maybe Int
after id items =
    case items of
        first :: second :: rest ->
            if first.ticket.id == id then
                Just second.ticket.id

            else if second.ticket.id == id then
                List.head rest |> Maybe.withDefault first |> .ticket |> .id |> Just

            else
                after id (second :: rest)

        _ ->
            Nothing


{-| Why the open ticket is not one of the view any more; `held` when the server's list says that
it is not. A merged ticket says so itself, where its reply box was.
-}
notice : Settings -> { view : String, me : Int, held : Bool } -> Api.Detail -> Html msg
notice settings now detail =
    let
        l =
            Settings.locale settings
    in
    case reason l now detail of
        Just why ->
            Alert.view
                [ Alert.tone Theme.Warning, Alert.polite, Alert.id "inbox-held", Alert.title why, Alert.settings settings ]
                (Copy.p l "Saken blir stående her til du velger en annen." "The ticket stays open here until you choose another one.")

        Nothing ->
            Html.text ""


reason : Locale -> { view : String, me : Int, held : Bool } -> Api.Detail -> Maybe String
reason l { view, me, held } detail =
    let
        ticket =
            detail.ticket

        left =
            not (Row.staysIn view me detail)
    in
    if ticket.mergedInto /= Nothing then
        Nothing

    else if left && List.member ticket.status [ "solved", "closed" ] then
        Just (Copy.p l "Status på saken er nå: " "The status of this ticket is now: " ++ Copy.statusName l ticket.status)

    else
        case ( left && ticket.assigneeId /= Just me, ticket.assignee ) of
            ( True, Just who ) ->
                Just (Copy.p l (who ++ " har saken nå") (who ++ " has this ticket now"))

            _ ->
                if held then
                    Just (Copy.p l "Saken er ikke i denne listen lenger" "This ticket is no longer in this list")

                else
                    Nothing
