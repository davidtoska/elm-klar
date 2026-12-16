module Page.Tickets.Bulk exposing
    ( Action
    , Done
    , Kind(..)
    , Preview
    , Skip
    , UndoStep
    , confirmView
    , doneDecoder
    , menuView
    , previewDecoder
    , resultView
    , undoBody
    , undoSteps
    )

{-| Bulk actions of the ticket list: what the menu offers, the answers of the server's
preview and apply, the typed-count confirmation, the result dialog and the steps that
undo a change (the server answers what each ticket had before).
-}

import Api.Tickets as Tickets
import Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route


{-| What the action does, so that the page knows whether and how to undo it.
-}
type Kind
    = Assign
    | SetStatus
    | SetPriority
    | AddTag Int
    | ApplyMacro


{-| One bulk action: what the menu offered, and the fields the server needs for it.
-}
type alias Action =
    { label : String
    , kind : Kind
    , fields : List ( String, E.Value )
    }


type alias Preview =
    { wouldChange : Int, wouldSendReplies : Int, skipped : List Skip }


type alias Skip =
    { id : Int, reason : String }


type alias Previous =
    { id : Int, assigneeId : Maybe Int, status : String, priority : String }


type alias Done =
    { label : String
    , kind : Kind
    , changed : List Int
    , skipped : List Skip
    , previous : List Previous
    }


{-| One request that puts some tickets back: the ids and the fields of the action.
-}
type alias UndoStep =
    { ids : List Int
    , fields : List ( String, E.Value )
    }


skipDecoder : D.Decoder Skip
skipDecoder =
    D.map2 Skip (D.field "id" D.int) (D.field "reason" D.string)


previewDecoder : D.Decoder Preview
previewDecoder =
    D.map3 Preview
        (D.field "wouldChange" D.int)
        (D.field "wouldSendReplies" D.int)
        (D.field "skipped" (D.list skipDecoder))


previousDecoder : D.Decoder Previous
previousDecoder =
    D.map4 Previous
        (D.field "id" D.int)
        (D.field "assigneeId" (D.nullable D.int))
        (D.field "status" D.string)
        (D.field "priority" D.string)


doneDecoder : Action -> D.Decoder Done
doneDecoder action =
    D.map3 (Done action.label action.kind)
        (D.field "changed" (D.list D.int))
        (D.field "skipped" (D.list skipDecoder))
        (D.oneOf [ D.field "previous" (D.list previousDecoder), D.succeed [] ])


{-| The body of an undo request.
-}
undoBody : UndoStep -> E.Value
undoBody step =
    E.object (( "ids", E.list E.int step.ids ) :: step.fields ++ [ ( "preview", E.bool False ) ])


{-| The requests that put the changed tickets back. A status change is undone for the
tickets that were open; a ticket that was new cannot go back to new, and a macro's reply
cannot be taken back, so those have no step.
-}
undoSteps : Done -> List UndoStep
undoSteps done =
    let
        grouped key =
            List.foldr
                (\p groups ->
                    case key p of
                        Just k ->
                            Dict.update k (\old -> Just (p.id :: Maybe.withDefault [] old)) groups

                        Nothing ->
                            groups
                )
                Dict.empty
                done.previous
                |> Dict.toList

        step fields ( _, ids ) =
            { ids = ids, fields = fields }
    in
    case done.kind of
        Assign ->
            grouped (\p -> Just (Maybe.withDefault "" (Maybe.map String.fromInt p.assigneeId)))
                |> List.map
                    (\( k, ids ) ->
                        step
                            [ ( "action", E.string "assign" )
                            , ( "assigneeId"
                              , String.toInt k |> Maybe.map E.int |> Maybe.withDefault E.null
                              )
                            ]
                            ( k, ids )
                    )

        SetPriority ->
            grouped (\p -> Just p.priority)
                |> List.map (\( k, ids ) -> step [ ( "action", E.string "priority" ), ( "priority", E.string k ) ] ( k, ids ))

        SetStatus ->
            grouped
                (\p ->
                    if p.status == "open" then
                        Just "open"

                    else
                        Nothing
                )
                |> List.map (\( k, ids ) -> step [ ( "action", E.string "status" ), ( "status", E.string k ) ] ( k, ids ))

        AddTag tagId ->
            if List.isEmpty done.changed then
                []

            else
                [ { ids = done.changed, fields = [ ( "action", E.string "removeTag" ), ( "tagId", E.int tagId ) ] } ]

        ApplyMacro ->
            []


{-| The bulk menu: assign, status, priority, add a tag, apply a macro.
-}
menuView :
    { settings : Settings
    , userId : Int
    , tags : List Tickets.Tag
    , macros : List Tickets.Macro
    , toMsg : Menu.Msg -> msg
    , pick : Action -> msg
    }
    -> Menu.State
    -> Html msg
menuView config state =
    let
        l =
            Settings.locale config.settings

        pick label kind fields_ =
            Menu.item label (config.pick { label = label, kind = kind, fields = fields_ })

        statusItem status =
            pick (Copy.p l "Sett status: " "Set status: " ++ Copy.statusName l status) SetStatus [ ( "action", E.string "status" ), ( "status", E.string status ) ]

        priorityItem priority =
            pick (Copy.p l "Sett prioritet: " "Set priority: " ++ Copy.priorityName l priority) SetPriority [ ( "action", E.string "priority" ), ( "priority", E.string priority ) ]
    in
    Menu.view config.toMsg
        [ Menu.label (Copy.p l "Massehandling" "Bulk action")
        , Menu.items
            ([ Menu.heading (Copy.p l "Tildel" "Assign")
             , pick (Copy.p l "Tildel meg" "Assign to me") Assign [ ( "action", E.string "assign" ), ( "assigneeId", E.int config.userId ) ]
             , pick (Copy.p l "Fjern ansvarlig" "Unassign") Assign [ ( "action", E.string "assign" ), ( "assigneeId", E.null ) ]
             , pick (Copy.p l "Tildel rundt" "Assign round robin") Assign [ ( "action", E.string "roundRobin" ) ]
             , Menu.heading (Copy.p l "Status" "Status")
             ]
                ++ List.map statusItem [ "open", "pending", "solved" ]
                ++ (Menu.heading (Copy.p l "Prioritet" "Priority") :: List.map priorityItem [ "urgent", "high", "normal", "low" ])
                ++ (Menu.heading (Copy.p l "Legg til merke" "Add tag")
                        :: List.map (\g -> pick g.name (AddTag g.id) [ ( "action", E.string "addTag" ), ( "tagId", E.int g.id ) ]) config.tags
                   )
                ++ (Menu.heading (Copy.p l "Bruk makro (sender svar)" "Apply macro (sends a reply)")
                        :: List.map (\m -> pick m.name ApplyMacro [ ( "action", E.string "macro" ), ( "macroId", E.int m.id ) ]) config.macros
                   )
            )
        , Menu.settings config.settings
        ]
        state


{-| The confirmation of a bulk action that sends replies or changes more than 100
tickets: the person types the count.
-}
confirmView :
    { settings : Settings, toMsg : ConfirmDialog.Msg -> msg, onConfirm : msg, onCancel : msg }
    -> ConfirmDialog.State
    -> ( Action, Preview )
    -> Overlay msg
confirmView config state ( action, preview ) =
    let
        l =
            Settings.locale config.settings
    in
    ConfirmDialog.view config.toMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message (action.label ++ ": " ++ String.fromInt preview.wouldChange ++ " " ++ Copy.p l "saker" "tickets" ++ ".")
        , ConfirmDialog.consequences
            (List.filterMap identity
                [ Just (String.fromInt preview.wouldChange ++ " " ++ Copy.p l "saker endres" "tickets change")
                , if preview.wouldSendReplies > 0 then
                    Just (String.fromInt preview.wouldSendReplies ++ " " ++ Copy.p l "kunder får et svar" "customers get a reply")

                  else
                    Nothing
                , if List.isEmpty preview.skipped then
                    Nothing

                  else
                    Just (String.fromInt (List.length preview.skipped) ++ " " ++ Copy.p l "hoppes over" "are skipped")
                ]
            )
        , ConfirmDialog.confirmLabel (Copy.p l "Utfør" "Apply")
        , ConfirmDialog.typeToConfirm (String.fromInt preview.wouldChange)
        , ConfirmDialog.onConfirm config.onConfirm
        , ConfirmDialog.onCancel config.onCancel
        , ConfirmDialog.settings config.settings
        ]
        state
        (Copy.p l "Utføre massehandlingen?" "Apply the bulk action?")


{-| The result of a bulk action: how many changed and which tickets were left alone, each
with the reason and a link.
-}
resultView :
    { settings : Settings, toMsg : Modal.Msg -> msg, onClose : msg }
    -> Modal.State
    -> Maybe Done
    -> Overlay msg
resultView config state maybeDone =
    let
        l =
            Settings.locale config.settings

        body =
            case maybeDone of
                Just done ->
                    [ Layout.stack [ Layout.gap 12 ]
                        [ Html.p [ Attr.id "bulk-result-summary" ]
                            [ Html.text
                                (Copy.p l
                                    (String.fromInt (List.length done.changed) ++ " endret, " ++ String.fromInt (List.length done.skipped) ++ " hoppet over.")
                                    (String.fromInt (List.length done.changed) ++ " changed, " ++ String.fromInt (List.length done.skipped) ++ " skipped.")
                                )
                            ]
                        , if List.isEmpty done.skipped then
                            Html.text ""

                          else
                            Html.ul [ Attr.id "bulk-skipped" ]
                                (List.map
                                    (\s ->
                                        Html.li []
                                            [ Html.a [ Attr.href (Route.href (Route.Ticket s.id)) ] [ Html.text ("#" ++ String.fromInt s.id) ]
                                            , Html.text (": " ++ s.reason)
                                            ]
                                    )
                                    done.skipped
                                )
                        ]
                    ]

                Nothing ->
                    []
    in
    Modal.view config.toMsg
        [ Modal.small
        , Modal.onRequestClose config.onClose
        , Modal.footer
            [ Button.view [ Button.primary, Button.id "bulk-result-close", Button.onClick config.onClose, Button.settings config.settings ] (Copy.p l "Lukk" "Close") ]
        , Modal.settings config.settings
        ]
        state
        (case maybeDone of
            Just done ->
                done.label

            Nothing ->
                Copy.p l "Resultat" "Result"
        )
        body
