module Options exposing (assignees, channels, followers, mayTake, priorities, queues, statuses, tags, topicNodes, topics, users)

{-| The choices of the ticket forms, as `Select` options in the user's language.
-}

import Api.Session as Api
import Api.Tickets as Api
import Copy
import Copy.NewTicket
import Copy.Topic
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Picking as Picking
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


{-| Who can follow a ticket: the active colleagues, and the ones who follow it already.
-}
followers : List Int -> Remote (List Api.User) -> Remote (List (Select.Option Int))
followers already all =
    Remote.map (List.filter (\u -> u.active || List.member u.id already)) all |> users


{-| Who can be given a ticket in this queue (in any queue when none is chosen yet): the people
who work in it, or, for someone who may not assign to others, only that person.
-}
assignees : { me : Int, others : Bool } -> Maybe Int -> Remote (List Api.User) -> Remote (List (Select.Option Int))
assignees who queue all =
    Remote.map (List.filter (\u -> (who.others || u.id == who.me) && mayTake queue u)) all |> users


{-| Whether a person can have a ticket in the queue.
-}
mayTake : Maybe Int -> Api.User -> Bool
mayTake queue person =
    case queue of
        Just id ->
            List.member id person.workQueues

        Nothing ->
            not (List.isEmpty person.workQueues)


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


{-| The same reasons as a tree for the ticket page's cascader: the areas and what is below them.
-}
topicNodes : Locale -> Maybe Int -> List Api.Topic -> List (Picking.Node Int)
topicNodes l chosen all =
    let
        reasons area =
            List.filter (\t -> t.parentId == Just area.id && (t.offered || Just t.id == chosen)) all

        branch area =
            Picking.branch Ids.int area.id (Copy.Topic.name l area) (List.map (\t -> Picking.leaf Ids.int t.id (Copy.Topic.name l t)) (reasons area))
    in
    all
        |> List.filter (\t -> t.parentId == Nothing && not (List.isEmpty (reasons t)))
        |> List.map branch


tags : Remote (List Api.Tag) -> Remote (List (Select.Option Int))
tags =
    Remote.map (List.map (\t -> Select.option t.id t.name))
