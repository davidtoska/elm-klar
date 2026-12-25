module Page.Webhooks.Draft exposing (Draft, nodes, ofEndpoint, subject)

{-| What the endpoint form holds, the tree of event types it chooses from, and how two versions of an endpoint are
compared when someone else saved it first.
-}

import Api.Webhooks exposing (Endpoint, EventType)
import Conflict
import Copy.EventTypes as EventTypes
import Copy.Webhooks as Texts
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Tree as Tree


type alias Draft =
    { url : String
    , description : String
    , eventTypes : List String
    , behaviour : String
    }


ofEndpoint : Endpoint -> Draft
ofEndpoint endpoint =
    { url = endpoint.url
    , description = endpoint.description
    , eventTypes = endpoint.eventTypes
    , behaviour = endpoint.simBehaviour
    }


subject : Locale -> Conflict.Subject Endpoint Draft
subject locale =
    { draftOf = ofEndpoint
    , parts =
        [ Conflict.part "url" (Texts.urlLabel locale) .url (\from into -> { into | url = from.url })
        , Conflict.part "description" (Texts.descLabel locale) .description (\from into -> { into | description = from.description })
        , Conflict.part "eventTypes" (Texts.typesLabel locale) (.eventTypes >> eventsText locale) (\from into -> { into | eventTypes = from.eventTypes })
        , Conflict.part "simBehaviour" (Texts.behaviourLabel locale) (.behaviour >> Texts.behaviourName locale) (\from into -> { into | behaviour = from.behaviour })
        ]
    }


{-| The tree and the server keep the types in different orders, which is no difference.
-}
eventsText : Locale -> List String -> String
eventsText locale types =
    if types == [ "*" ] then
        Texts.allTypesLabel locale

    else
        String.join ", " (List.sort types)


nodes : Locale -> List EventType -> List (Tree.Node String)
nodes locale types =
    let
        groups =
            List.foldl
                (\t acc ->
                    if List.member t.group acc then
                        acc

                    else
                        acc ++ [ t.group ]
                )
                []
                types
    in
    List.map
        (\g ->
            Tree.branch Ids.string
                ("group:" ++ g)
                (EventTypes.groupName locale g)
                (List.filter (\t -> t.group == g) types
                    |> List.map (\t -> Tree.leaf Ids.string t.key t.key |> Tree.withDescription (EventTypes.description locale t))
                )
        )
        groups
