module Options exposing (channels, priorities, queues, statuses, tags, topics, users)

{-| The choices of the ticket forms, as `Select` options in the user's language.
-}

import Api.Session as Api
import Api.Tickets as Api
import Copy
import Copy.NewTicket
import Copy.Topic
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select


channels : Locale -> List (Select.Option String)
channels l =
    List.map (\value -> Select.option value (Copy.NewTicket.channelName l value)) [ "email", "web", "chat", "phone" ]


priorities : Locale -> List (Select.Option String)
priorities l =
    List.map (\value -> Select.option value (Copy.priorityName l value)) [ "urgent", "high", "normal", "low" ]


statuses : Locale -> List (Select.Option String)
statuses l =
    List.map (\value -> Select.option value (Copy.statusName l value)) [ "new", "open", "pending", "solved", "closed" ]


queues : Remote (List Api.QueueInfo) -> Remote (List (Select.Option Int))
queues =
    Remote.map (List.map (\q -> Select.option q.id q.name))


users : Remote (List Api.User) -> Remote (List (Select.Option Int))
users =
    Remote.map (List.map (\u -> Select.option u.id u.name |> Select.withDescription u.email))


{-| The contact reasons that may be chosen, each described by its product area, and the one that
is chosen already.
-}
topics : Locale -> Maybe Int -> Remote (List Api.Topic) -> Remote (List (Select.Option Int))
topics l chosen =
    Remote.map
        (\all ->
            all
                |> List.filter (\t -> t.parentId /= Nothing && (t.offered || Just t.id == chosen))
                |> List.map
                    (\t ->
                        let
                            areaName =
                                all
                                    |> List.filter (\a -> Just a.id == t.parentId)
                                    |> List.head
                                    |> Maybe.map (Copy.Topic.name l)
                                    |> Maybe.withDefault ""
                        in
                        Select.option t.id (Copy.Topic.name l t) |> Select.withDescription areaName
                    )
        )


tags : Remote (List Api.Tag) -> Remote (List (Select.Option Int))
tags =
    Remote.map (List.map (\t -> Select.option t.id t.name))
