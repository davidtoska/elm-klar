module Conflict exposing (Msg, Part, State, Subject, close, init, isOpen, nothingNew, open, part, update, view)

{-| Someone else saved the same record while a person had it in a form. A page keeps one `State`; when the
server answers 409 `conflict` it opens it with the record the form was filled from and the record as it is now, and
shows the `ConflictResolver` over the form. When the person has chosen, `update` gives back the newer
record (the next save carries its version) and the draft with the choices, and the page writes both into its form.

A `Subject` says how a record is read as the form's own draft, and the parts of it people compare. The
draft is compared by the text people see, and taken over whole: no text is ever read back.

-}

import Html exposing (Html)
import Klar.Alert as Alert
import Klar.ConflictResolver as ConflictResolver
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Settings exposing (Settings)
import Klar.Theme as Theme


type State record
    = State { id : String, resolver : ConflictResolver.State, met : Maybe { base : record, theirs : record, message : String } }


type Msg
    = Resolver ConflictResolver.Msg
    | Applied


{-| One field: its key, its label, its text, and how it is copied from one draft (the first) into another.
-}
type alias Part draft =
    { key : String
    , label : String
    , text : draft -> String
    , copy : draft -> draft -> draft
    }


type alias Subject record draft =
    { draftOf : record -> draft
    , parts : List (Part draft)
    }


part : String -> String -> (draft -> String) -> (draft -> draft -> draft) -> Part draft
part =
    Part


{-| The string is the id of the panel, where the focus goes when it opens.
-}
init : String -> State record
init id =
    State { id = id, resolver = ConflictResolver.init id, met = Nothing }


isOpen : State record -> Bool
isOpen (State state) =
    state.met /= Nothing


{-| The record the form was filled from, the record as it is now, and what the server said.
-}
open : record -> record -> String -> State record -> State record
open base theirs message (State state) =
    State { state | met = Just { base = base, theirs = theirs, message = message }, resolver = ConflictResolver.reset state.resolver }


close : State record -> State record
close (State state) =
    State { state | met = Nothing, resolver = ConflictResolver.reset state.resolver }


{-| The other change was to something the form does not show (a webhook endpoint that was switched off): there is nothing to
choose, and the save can go again with the newer version.
-}
nothingNew : Subject record draft -> record -> record -> Bool
nothingNew subject base theirs =
    List.all (\p -> p.text (subject.draftOf base) == p.text (subject.draftOf theirs)) subject.parts


versions : Subject record draft -> draft -> { a | base : record, theirs : record } -> Part draft -> { base : Maybe String, yours : Maybe String, theirs : Maybe String }
versions subject yours met p =
    { base = Just (p.text (subject.draftOf met.base))
    , yours = Just (p.text yours)
    , theirs = Just (p.text (subject.draftOf met.theirs))
    }


{-| The draft is the form as it stands. The third value comes once, when the choices are applied.
-}
update : Subject record draft -> draft -> Msg -> State record -> ( State record, Cmd Msg, Maybe ( record, draft ) )
update subject yours msg (State state) =
    case ( msg, state.met ) of
        ( Resolver inner, _ ) ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner state.resolver
            in
            ( State { state | resolver = resolver }, Cmd.map Resolver cmd, Nothing )

        ( Applied, Just met ) ->
            let
                take p merged =
                    if ConflictResolver.resolvedValue Ids.string identity p.key (versions subject yours met p) state.resolver == Just (Just (p.text yours)) then
                        p.copy yours merged

                    else
                        merged
            in
            ( close (State state), Cmd.none, Just ( met.theirs, List.foldl take (subject.draftOf met.theirs) subject.parts ) )

        ( Applied, Nothing ) ->
            ( State state, Cmd.none, Nothing )


{-| Nothing while there is no conflict.
-}
view : Settings -> (Msg -> msg) -> Subject record draft -> draft -> State record -> List (Html msg)
view settings toMsg subject yours (State state) =
    case state.met of
        Nothing ->
            []

        Just met ->
            [ Alert.view [ Alert.tone Theme.Warning, Alert.id (state.id ++ "-message"), Alert.settings settings ] met.message
            , ConflictResolver.view (Resolver >> toMsg)
                [ ConflictResolver.onApply (\_ -> toMsg Applied), ConflictResolver.settings settings ]
                { label = met.message
                , ids = Ids.string
                , fields = Remote.Loaded (List.map (\p -> ConflictResolver.field p.key p.label (versions subject yours met p)) subject.parts)
                }
                state.resolver
            ]
