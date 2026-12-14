module Detail exposing (update)

{-| What happens on the ticket screen: the ticket and the macros arriving, the reply, the
assignment, the status and the macros. A message that is not the ticket's changes nothing.
-}

import Api
import Copy
import Dict
import Json.Encode as E
import Klar.Remote as Remote
import Klar.Theme as Theme
import Page.Ticket
import Page.TicketEdit
import Types exposing (Model, Msg(..), Reply, freshKey)
import View exposing (currentUser, locale)


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotDetail id result ->
            if id == model.detailId then
                ( { model
                    | detail = Remote.settle model.detail (Result.mapError .problem result)
                    , edit = result |> Result.map (\detail -> Page.TicketEdit.load (locale model) detail model.edit) |> Result.withDefault model.edit
                  }
                , Cmd.none
                )

            else
                ( model, Cmd.none )

        GotMacros result ->
            ( { model | macros = Remote.settle model.macros (Result.mapError .problem result) }, Cmd.none )

        ReplyInput value ->
            ( updateReply (\reply -> { reply | body = value, key = Nothing, errors = Dict.remove "body" reply.errors }) model, Cmd.none )

        ReplyInternal value ->
            ( updateReply (\reply -> { reply | internal = value, key = Nothing }) model, Cmd.none )

        SendReply ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    if model.reply.pending then
                        ( model, Cmd.none )

                    else
                        let
                            ( key, keyed ) =
                                case model.reply.key of
                                    Just existing ->
                                        ( existing, model )

                                    Nothing ->
                                        freshKey model

                            body =
                                E.object
                                    [ ( "body", E.string model.reply.body )
                                    , ( "internal", E.bool model.reply.internal )
                                    , ( "version", E.int detail.ticket.version )
                                    ]
                        in
                        ( updateReply (\reply -> { reply | pending = True, key = Just key, errors = Dict.empty }) keyed
                        , Api.write "POST" key ("/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/messages") body Api.detail (Replied detail.ticket.id)
                        )

                Nothing ->
                    ( model, Cmd.none )

        Replied id (Ok detail) ->
            if id == model.detailId then
                ( { model | detail = Remote.Loaded detail, reply = emptyReply, notice = Nothing, edit = Page.TicketEdit.load (locale model) detail model.edit }, Cmd.none )

            else
                ( model, Cmd.none )

        Replied id (Err error) ->
            if id == model.detailId then
                if error.status == 409 && error.code == "conflict" then
                    ( { model | notice = Just ( Theme.Warning, Copy.conflict (locale model) ), reply = Page.Ticket.replyAfterFailure model.reply error }
                    , Api.get ("/api/tickets/" ++ String.fromInt id) Api.detail (GotDetail id)
                    )

                else
                    ( { model | reply = Page.Ticket.replyAfterFailure model.reply error }, Cmd.none )

            else
                ( model, Cmd.none )

        AssignToMe ->
            case ( currentUser model, Remote.toMaybe model.detail ) of
                ( Just user, Just detail ) ->
                    changeTicket model detail.ticket { assignee = Just user.id, status = Page.Ticket.nextStatus detail.ticket }

                _ ->
                    ( model, Cmd.none )

        SetStatus status ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    changeTicket model detail.ticket { assignee = detail.ticket.assigneeId, status = status }

                Nothing ->
                    ( model, Cmd.none )

        ApplyMacro macroId ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( key, keyed ) =
                            freshKey model
                    in
                    ( keyed
                    , Api.write "POST" key ("/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/macros/" ++ String.fromInt macroId) E.null Api.detail (Changed detail.ticket.id)
                    )

                Nothing ->
                    ( model, Cmd.none )

        Changed id (Ok detail) ->
            if id == model.detailId then
                ( { model | detail = Remote.Loaded detail, notice = Nothing, edit = Page.TicketEdit.load (locale model) detail model.edit }, Cmd.none )

            else
                ( model, Cmd.none )

        Changed id (Err error) ->
            if error.status == 409 && error.code == "conflict" then
                ( { model | notice = Just ( Theme.Warning, Copy.conflict (locale model) ) }
                , Api.get ("/api/tickets/" ++ String.fromInt id) Api.detail (GotDetail id)
                )

            else
                ( { model | notice = Just ( Theme.Danger, error.message ) }, Cmd.none )

        _ ->
            ( model, Cmd.none )


emptyReply : Reply
emptyReply =
    Page.Ticket.emptyReply


updateReply : (Reply -> Reply) -> Model -> Model
updateReply change model =
    { model | reply = change model.reply }


changeTicket : Model -> Api.Ticket -> { assignee : Maybe Int, status : String } -> ( Model, Cmd Msg )
changeTicket model ticket change =
    let
        ( key, keyed ) =
            freshKey model

        body =
            E.object
                [ ( "subject", E.string ticket.subject )
                , ( "status", E.string change.status )
                , ( "priority", E.string ticket.priority )
                , ( "queueId", E.int ticket.queueId )
                , ( "assigneeId", Maybe.map E.int change.assignee |> Maybe.withDefault E.null )
                , ( "tags", E.list (.id >> E.int) ticket.tags )
                , ( "version", E.int ticket.version )
                ]
    in
    ( keyed, Api.write "PUT" key ("/api/tickets/" ++ String.fromInt ticket.id) body Api.detail (Changed ticket.id) )
