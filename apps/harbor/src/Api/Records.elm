module Api.Records exposing (Action, Change, Credit, Detail, Event, Field, Outcome, Page, Record, Section, Workspace, actionDecoder, detailDecoder, eventDecoder, outcomeDecoder, pageDecoder, personOf, recordDecoder, stringData, workspaceDecoder)

{-| Today's generic record, action and detail types with their decoders.
-}

import Api exposing (Actor)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Record =
    { id : String, kind : String, title : String, status : String, revision : Int, parent : String, customer : String, updated : String, data : Dict String D.Value }


type alias Field =
    { key : String, label : String, hint : String, value : String, required : Bool, multiline : Bool, options : List { value : String, label : String }, type_ : String, currency : String, lookupKind : String }


type alias Action =
    { id : String, label : String, description : String, fields : List Field }


type alias Page =
    { rows : List Record, total : Int, snapshot : String, create : Maybe Action }


type alias Workspace =
    { actor : Actor, counts : Dict String Int, snapshot : String }


type alias Section =
    { title : String, columns : List String, rows : List (List String) }


type alias Detail =
    { record : Record
    , actions : List Action
    , related : List Record
    , history : List Event
    , facts : List { label : String, value : String }
    , sections : List Section
    , credit : Maybe Credit
    }


{-| The customer block of `view` (H10): exposure against the credit limit, in NOK minor units.
-}
type alias Credit =
    { exposure : Int, creditLimit : Int, overLimit : Bool, openOrders : Int, overdueInvoices : Int, accountManager : String }


type alias Outcome =
    { record : String, kind : String, revision : Int, message : String, command : String }


recordDecoder : Decoder Record
recordDecoder =
    D.map8 (\id kind title status revision parent customer updated -> Record id kind title status revision parent customer updated Dict.empty)
        (D.field "id" D.string)
        (D.field "kind" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.field "revision" D.int)
        (D.field "parent" D.string)
        (D.field "customer" D.string)
        (D.field "updated" D.string)
        |> D.andThen (\r -> D.map (\data -> { r | data = data }) (D.field "data" (D.dict D.value)))


{-| A row of a list answer (items): the projection columns, no document.
-}
rowDecoder : Decoder Record
rowDecoder =
    D.map8 (\id kind title status revision parent customer updated -> Record id kind title status revision parent customer updated Dict.empty)
        (D.field "id" D.string)
        (D.field "kind" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.field "revision" D.int)
        (D.field "parent" D.string)
        (D.field "customer" D.string)
        (D.field "updated" D.string)


fieldDecoder : Decoder Field
fieldDecoder =
    D.map7 Field
        (D.field "key" D.string)
        (D.field "label" D.string)
        (D.field "hint" D.string)
        (D.field "value" D.string)
        (D.field "required" D.bool)
        (D.field "multiline" D.bool)
        (D.field "options" (D.list (D.map2 (\value label -> { value = value, label = label }) (D.field "value" D.string) (D.field "label" D.string))))
        |> D.andThen
            (\make ->
                D.map3 make
                    (D.oneOf [ D.field "type" D.string, D.succeed "text" ])
                    (D.oneOf [ D.field "currency" D.string, D.succeed "" ])
                    (D.oneOf [ D.field "lookupKind" D.string, D.succeed "" ])
            )


actionDecoder : Decoder Action
actionDecoder =
    D.map4 Action (D.field "id" D.string) (D.field "label" D.string) (D.field "description" D.string) (D.field "fields" (D.list fieldDecoder))


pageDecoder : Decoder Page
pageDecoder =
    D.map4 Page (D.field "items" (D.list rowDecoder)) (D.field "total" D.int) (D.field "snapshot" D.string) (D.field "create" (D.nullable actionDecoder))


workspaceDecoder : Decoder Workspace
workspaceDecoder =
    D.map3 Workspace (D.field "actor" Api.actorDecoder) (D.field "counts" (D.dict D.int)) (D.field "snapshot" D.string)


detailDecoder : Decoder Detail
detailDecoder =
    D.map7 Detail
        (D.field "record" recordDecoder)
        (D.field "actions" (D.list actionDecoder))
        (D.field "related" (D.list recordDecoder))
        (D.field "history" (D.list eventDecoder))
        (D.field "facts" (D.list (D.map2 (\label value -> { label = label, value = value }) (D.field "label" D.string) (D.field "value" D.string))))
        (D.field "sections" (D.list (D.map3 Section (D.field "title" D.string) (D.field "columns" (D.list D.string)) (D.field "rows" (D.list (D.list D.string))))))
        (D.maybe (D.field "view" creditDecoder))


{-| One audit row of a record's history, with the field changes of its `detail` (H4).
-}
type alias Event =
    { actor : String, actorName : String, action : String, at : String, summary : String, revision : Int, command : String, changes : List Change }


type alias Change =
    { field : String, from : Maybe String, to : Maybe String }


{-| The name of the person; an event from before names were kept has the login id alone.
-}
personOf : Event -> String
personOf event =
    if event.actorName == "" then
        event.actor

    else
        event.actorName


eventDecoder : Decoder Event
eventDecoder =
    let
        optional name decoder fallback =
            D.oneOf [ D.field name decoder, D.succeed fallback ]

        shown =
            D.oneOf [ D.map Just D.string, D.null Nothing, D.map (E.encode 0 >> Just) D.value ]

        change =
            D.map3 Change (D.field "field" D.string) (optional "from" shown Nothing) (optional "to" shown Nothing)
    in
    D.map8 Event
        (D.field "actor" D.string)
        (optional "actorName" D.string "")
        (D.oneOf [ D.field "actionLabel" D.string, D.field "action" D.string ])
        (D.field "at" D.string)
        (D.field "summary" D.string)
        (D.field "revision" D.int)
        (D.field "command" D.string)
        (optional "detail" (optional "changes" (D.list change) []) [])


creditDecoder : Decoder Credit
creditDecoder =
    D.map6 Credit (D.field "exposure" D.int) (D.field "creditLimit" D.int) (D.field "overLimit" D.bool) (D.field "openOrders" D.int) (D.field "overdueInvoices" D.int) (D.field "accountManagerName" D.string)


outcomeDecoder : Decoder Outcome
outcomeDecoder =
    D.map5 Outcome (D.field "record" D.string) (D.field "kind" D.string) (D.field "revision" D.int) (D.field "message" D.string) (D.field "command" D.string)


stringData : String -> Record -> String
stringData key record =
    Dict.get key record.data |> Maybe.andThen (D.decodeValue D.string >> Result.toMaybe) |> Maybe.withDefault ""
