module Api.Workflow exposing
    ( Editor
    , Flow
    , Status
    , Template
    , editorDecoder
    , encodeFlow
    , flowDecoder
    , keyFreeDecoder
    , templatesDecoder
    )

{-| A project's whole workflow as the wizard and the workflow editor (screen 18) read and write
it: statuses with category, WIP limit, default resolution and the initial mark, and the named
transitions.
-}

import Api exposing (Transition)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Status =
    { key : String
    , name : String
    , category : String
    , wipLimit : Maybe Int
    , resolution : String
    , initial : Bool
    }


type alias Flow =
    { mode : String
    , statuses : List Status
    , transitions : List Transition
    }


type alias Template =
    { key : String, name : String, description : String, flow : Flow }


type alias Editor =
    { flow : Flow
    , projectId : Int
    , key : String
    , template : String
    , version : Int
    , counts : Dict String Int
    }


statusDecoder : Decoder Status
statusDecoder =
    D.map6 Status
        (D.field "key" D.string)
        (D.field "name" D.string)
        (D.field "category" D.string)
        (D.field "wipLimit" (D.nullable D.int))
        (D.field "resolution" D.string)
        (D.field "initial" D.bool)


flowDecoder : Decoder Flow
flowDecoder =
    D.map3 Flow
        (D.field "mode" D.string)
        (D.field "statuses" (D.list statusDecoder))
        (D.field "transitions" (D.list (D.map3 Transition (D.field "from" D.string) (D.field "to" D.string) (D.field "name" D.string))))


templatesDecoder : Decoder (List Template)
templatesDecoder =
    D.field "items"
        (D.list
            (D.map4 Template (D.field "key" D.string) (D.field "name" D.string) (D.field "description" D.string) flowDecoder)
        )


editorDecoder : Decoder Editor
editorDecoder =
    D.map6 Editor
        flowDecoder
        (D.field "projectId" D.int)
        (D.field "key" D.string)
        (D.field "template" D.string)
        (D.field "version" D.int)
        (D.field "counts" (D.dict D.int))


keyFreeDecoder : Decoder Bool
keyFreeDecoder =
    D.field "free" D.bool


encodeFlow : Flow -> List ( String, E.Value )
encodeFlow flow =
    [ ( "mode", E.string flow.mode )
    , ( "statuses"
      , E.list
            (\s ->
                E.object
                    [ ( "key", E.string s.key )
                    , ( "name", E.string s.name )
                    , ( "category", E.string s.category )
                    , ( "wipLimit", Maybe.map E.int s.wipLimit |> Maybe.withDefault E.null )
                    , ( "resolution", E.string s.resolution )
                    , ( "initial", E.bool s.initial )
                    ]
            )
            flow.statuses
      )
    , ( "transitions", E.list (\t -> E.object [ ( "from", E.string t.from ), ( "to", E.string t.to ), ( "name", E.string t.name ) ]) flow.transitions )
    ]
